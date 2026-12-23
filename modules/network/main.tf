data "aws_availability_zones" "available" {
  state = "available"

  # Regular AZs only. Local Zones and Wavelength Zones the account has opted
  # into are also "available", and their names sort first (us-west-2-lax-1a
  # before us-west-2a), so slice(0, az_count) could pick one. They lack NAT
  # gateways, most instance types and several interface endpoints.
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

locals {
  # "-{suffix}" appended to the end of every resource name (empty when unset).
  sfx = var.suffix == "" ? "" : "-${var.suffix}"

  # Resolve AZs: explicit list wins, otherwise take the first az_count AZs.
  azs = length(var.availability_zones) > 0 ? var.availability_zones : slice(data.aws_availability_zones.available.names, 0, var.az_count)

  az_indexes = range(length(local.azs))

  # Derive subnet CIDRs from the VPC CIDR when not provided explicitly.
  # /16 VPC -> /24 subnets, offset by tier so the three tiers never overlap.
  public_cidrs = length(var.public_subnet_cidrs) > 0 ? var.public_subnet_cidrs : [
    for i in local.az_indexes : cidrsubnet(var.vpc_cidr, 8, i)
  ]
  private_app_cidrs = length(var.private_app_subnet_cidrs) > 0 ? var.private_app_subnet_cidrs : [
    for i in local.az_indexes : cidrsubnet(var.vpc_cidr, 8, i + 10)
  ]
  private_eks_cidrs = length(var.private_eks_subnet_cidrs) > 0 ? var.private_eks_subnet_cidrs : [
    for i in local.az_indexes : cidrsubnet(var.vpc_cidr, 8, i + 20)
  ]
  management_cidrs = length(var.management_subnet_cidrs) > 0 ? var.management_subnet_cidrs : [
    for i in local.az_indexes : cidrsubnet(var.vpc_cidr, 8, i + 30)
  ]

  # Extra private subnets (e.g. client / infra / ansible-management), one per
  # AZ, flattened to "<name>-<n>" (n = 1-based AZ position) so each has a
  # stable for_each key. Explicit cidrs must list one block per AZ; the
  # precondition on aws_vpc.this says so at plan time.
  extra_cidrs = {
    for name, s in var.extra_subnets : name => (
      s.cidrs != null ? s.cidrs : [for i in local.az_indexes : cidrsubnet(var.vpc_cidr, 8, s.offset + i)]
    )
  }
  extra_subnet_list = flatten([
    for name, cidrs in local.extra_cidrs : [
      for i, c in cidrs : { key = "${name}-${i + 1}", name = name, az = i, cidr = c } if i < length(local.azs)
    ]
  ])
  extra_subnets_bad_count = [for name, cidrs in local.extra_cidrs : name if length(cidrs) != length(local.azs)]

  # Number of NAT gateways to create.
  nat_gateway_count = var.enable_nat_gateway ? (var.single_nat_gateway ? 1 : length(local.azs)) : 0
  # --- Subnet layout guardrails (preconditions on aws_vpc.this) ---------------
  # Every subnet this module will create, by name. Checked at PLAN time for
  # subnets outside vpc_cidr and subnets that overlap each other, so a bad
  # pinned CIDR fails with the offending names instead of AWS rejecting
  # CreateSubnet halfway through an apply, after the VPC and some subnets
  # already exist. Same checks as the Azure lab's network module.
  subnet_map = merge(
    { for i, c in local.public_cidrs : "public-${i + 1}" => c },
    { for i, c in local.private_app_cidrs : "private-app-${i + 1}" => c },
    { for i, c in local.private_eks_cidrs : "private-k8s-${i + 1}" => c },
    { for i, c in local.management_cidrs : "management-${i + 1}" => c },
    { for e in local.extra_subnet_list : e.key => e.cidr },
  )
  subnet_list = [for n, c in local.subnet_map : { name = n, net = split("/", c)[0], prefix = tonumber(split("/", c)[1]) }]
  vpc_prefix  = tonumber(split("/", var.vpc_cidr)[1])

  subnets_outside_vpc = [
    for s in local.subnet_list : s.name
    if s.prefix < local.vpc_prefix || cidrhost("${s.net}/${local.vpc_prefix}", 0) != cidrhost(var.vpc_cidr, 0)
  ]
  # Two networks overlap exactly when they share the network address at the
  # shorter (wider) of their two prefixes.
  overlapping_subnets = flatten([
    for i, a in local.subnet_list : [
      for j, b in local.subnet_list : "${a.name} and ${b.name}"
      if i < j && cidrhost("${a.net}/${min(a.prefix, b.prefix)}", 0) == cidrhost("${b.net}/${min(a.prefix, b.prefix)}", 0)
    ]
  ])
}

#############################
# VPC + Internet Gateway
#############################

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(var.tags, { Name = "${var.name_prefix}-vpc${local.sfx}" })

  lifecycle {
    precondition {
      condition     = length(local.subnets_outside_vpc) == 0
      error_message = "Subnets outside vpc_cidr (${var.vpc_cidr}): ${join(", ", [for n in local.subnets_outside_vpc : "${n} ${local.subnet_map[n]}"])}."
    }
    precondition {
      condition     = length(local.overlapping_subnets) == 0
      error_message = "Overlapping subnets: ${join("; ", local.overlapping_subnets)}. Subnets: ${jsonencode(local.subnet_map)}."
    }
    precondition {
      condition     = length(local.extra_subnets_bad_count) == 0
      error_message = "extra_subnets ${join(", ", local.extra_subnets_bad_count)}: cidrs must list exactly one block per availability zone (${length(local.azs)})."
    }
  }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, { Name = "${var.name_prefix}-igw${local.sfx}" })
}

#############################
# Subnets
#############################

resource "aws_subnet" "public" {
  count = length(local.azs)

  vpc_id                  = aws_vpc.this.id
  cidr_block              = local.public_cidrs[count.index]
  availability_zone       = local.azs[count.index]
  map_public_ip_on_launch = var.map_public_ip_on_launch

  tags = merge(var.tags, {
    Name                     = "${var.name_prefix}-public-${local.azs[count.index]}${local.sfx}"
    Tier                     = "public"
    "kubernetes.io/role/elb" = "1"
  })
}

resource "aws_subnet" "private_app" {
  count = length(local.azs)

  vpc_id                  = aws_vpc.this.id
  cidr_block              = local.private_app_cidrs[count.index]
  availability_zone       = local.azs[count.index]
  map_public_ip_on_launch = false

  tags = merge(var.tags, {
    Name = "${var.name_prefix}-private-app-${local.azs[count.index]}${local.sfx}"
    Tier = "private-app"
  })
}

resource "aws_subnet" "private_eks" {
  count = length(local.azs)

  vpc_id                  = aws_vpc.this.id
  cidr_block              = local.private_eks_cidrs[count.index]
  availability_zone       = local.azs[count.index]
  map_public_ip_on_launch = false

  tags = merge(var.tags, var.eks_subnet_tags, {
    # Tier value matches the Azure lab's subnet tier ("private-k8s"). The
    # resource address and the private_eks_* inputs keep their old names so
    # existing state and tfvars are untouched; only tag values changed.
    Name = "${var.name_prefix}-private-k8s-${local.azs[count.index]}${local.sfx}"
    Tier = "private-k8s"
  })
}

# Single management subnet (hosts the Ansible control node) in the first AZ.
resource "aws_subnet" "management" {
  count = 1

  vpc_id                  = aws_vpc.this.id
  cidr_block              = local.management_cidrs[0]
  availability_zone       = local.azs[0]
  map_public_ip_on_launch = false

  tags = merge(var.tags, {
    Name = "${var.name_prefix}-management-${local.azs[0]}${local.sfx}"
    Tier = "management"
  })
}

# Extra private subnets (extra_subnets): one per AZ, like private-app, and
# routed the same way. Tier carries the name, as the Azure lab's subnet does.
resource "aws_subnet" "extra" {
  for_each = { for e in local.extra_subnet_list : e.key => e }

  vpc_id                  = aws_vpc.this.id
  cidr_block              = each.value.cidr
  availability_zone       = local.azs[each.value.az]
  map_public_ip_on_launch = false

  tags = merge(var.tags, {
    Name = "${var.name_prefix}-${each.value.name}-${local.azs[each.value.az]}${local.sfx}"
    Tier = each.value.name
  })
}

#############################
# NAT Gateways (one per AZ for HA, or a single shared one)
#############################

resource "aws_eip" "nat" {
  count  = local.nat_gateway_count
  domain = "vpc"

  tags = merge(var.tags, { Name = "${var.name_prefix}-nat-eip-${count.index}${local.sfx}" })

  depends_on = [aws_internet_gateway.this]
}

resource "aws_nat_gateway" "this" {
  count = local.nat_gateway_count

  allocation_id = aws_eip.nat[count.index].id
  subnet_id     = aws_subnet.public[count.index].id

  tags = merge(var.tags, { Name = "${var.name_prefix}-nat-${count.index}${local.sfx}" })

  depends_on = [aws_internet_gateway.this]
}

#############################
# Route tables
#############################

# Single public route table -> IGW, shared by both public subnets.
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, { Name = "${var.name_prefix}-rt-public${local.sfx}" })
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  count          = length(aws_subnet.public)
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# One private route table per AZ so each AZ uses its AZ-local NAT gateway.
resource "aws_route_table" "private" {
  count  = length(local.azs)
  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, { Name = "${var.name_prefix}-rt-private-${local.azs[count.index]}${local.sfx}" })
}

resource "aws_route" "private_nat" {
  count = var.enable_nat_gateway ? length(local.azs) : 0

  route_table_id         = aws_route_table.private[count.index].id
  destination_cidr_block = "0.0.0.0/0"
  # With a single shared NAT gateway every AZ routes through index 0.
  nat_gateway_id = var.single_nat_gateway ? aws_nat_gateway.this[0].id : aws_nat_gateway.this[count.index].id
}

resource "aws_route_table_association" "private_app" {
  count          = length(aws_subnet.private_app)
  subnet_id      = aws_subnet.private_app[count.index].id
  route_table_id = aws_route_table.private[count.index].id
}

resource "aws_route_table_association" "private_eks" {
  count          = length(aws_subnet.private_eks)
  subnet_id      = aws_subnet.private_eks[count.index].id
  route_table_id = aws_route_table.private[count.index].id
}

resource "aws_route_table_association" "management" {
  count          = length(aws_subnet.management)
  subnet_id      = aws_subnet.management[count.index].id
  route_table_id = aws_route_table.private[count.index].id
}

resource "aws_route_table_association" "extra" {
  for_each       = { for e in local.extra_subnet_list : e.key => e }
  subnet_id      = aws_subnet.extra[each.key].id
  route_table_id = aws_route_table.private[each.value.az].id
}

#############################
# VPC Endpoints (keep SSM/EC2/S3 traffic off the public internet)
#############################

# Security group allowing HTTPS from within the VPC to the interface endpoints.
resource "aws_security_group" "endpoints" {
  name        = "${var.name_prefix}-vpce-sg${local.sfx}"
  description = "Allow HTTPS from the VPC to interface VPC endpoints"
  vpc_id      = aws_vpc.this.id

  ingress {
    description = "HTTPS from within the VPC"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    description = "Allow all egress"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.tags, { Name = "${var.name_prefix}-vpce-sg${local.sfx}" })
}

# Ordering gate for the interface endpoints. Each endpoint puts a network
# interface in every private-app subnet and AWS picks its address. Where the
# estate's domain controllers sit in private-app (examples/adds), their fixed
# addresses are protected by subnet CIDR reservations that the estate creates
# alongside this module; without this gate the two run in parallel, and an
# endpoint interface can take .10-.12 first, making the DC launch fail with
# "address already in use". Reservations exclude auto-assignment only once they
# exist, so the endpoints wait for them. Adding a dependency does not replace
# endpoints that already exist.
resource "terraform_data" "interface_endpoint_gate" {
  input = var.interface_endpoint_prerequisites
}

resource "aws_vpc_endpoint" "interface" {
  for_each = toset(var.interface_endpoints)

  depends_on = [terraform_data.interface_endpoint_gate]

  vpc_id              = aws_vpc.this.id
  service_name        = "com.amazonaws.${var.aws_region}.${each.value}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = aws_subnet.private_app[*].id
  security_group_ids  = [aws_security_group.endpoints.id]
  private_dns_enabled = true

  tags = merge(var.tags, { Name = "${var.name_prefix}-vpce-${each.value}${local.sfx}" })
}

resource "aws_vpc_endpoint" "s3" {
  count = var.enable_s3_gateway_endpoint ? 1 : 0

  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = concat([aws_route_table.public.id], aws_route_table.private[*].id)

  tags = merge(var.tags, { Name = "${var.name_prefix}-vpce-s3${local.sfx}" })
}
