#############################
# network-ringfence
#############################
#
# One VPC, split into a shared administrative block and N independent
# environment "rings", each with one subnet per application tier.
#
#   shared  /20   public (bastion, NAT)  +  management (Ansible control node)
#   prod    /20   web /24  middleware /24  db /24  client /24
#   uat     /20   web /24  middleware /24  db /24  client /24
#   dev     /20   web /24  middleware /24  db /24  client /24
#
# WHY THIS EXISTS RATHER THAN A CHANGE TO ../network
#   ../network builds a fixed four-tier layout (public / private-app /
#   private-eks / management) at fixed offsets, one subnet per AZ per tier, and
#   hands compute a single flat private_app_subnet_ids list. Three deployments
#   already depend on that shape. Adding an environment dimension to it would
#   have put a plan diff in front of every one of them, so this is a sibling.
#
# WHAT THIS MODULE DOES *NOT* DO
#   Routing inside the VPC stays flat — every ring can route to every other
#   ring. The isolation is enforced entirely by the per-ring security groups
#   that the compute modules build from environment_cidrs. That is deliberate:
#   an estate where the fence is a policy decision rather than a routing
#   accident is the one worth practising on, because it is the one where you
#   can see the fence fail.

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
  sfx = var.suffix == "" ? "" : "-${var.suffix}"

  azs        = length(var.availability_zones) > 0 ? var.availability_zones : slice(data.aws_availability_zones.available.names, 0, var.az_count)
  az_indexes = range(length(local.azs))

  # Shared administrative block: supernet slot 0. Environments start at slot 1,
  # which is why an environment's index in var.environments is its index + 1
  # here — and why appending to that list is safe but reordering is not.
  shared_supernet = cidrsubnet(var.vpc_cidr, var.supernet_newbits, 0)

  public_cidrs     = [for i in local.az_indexes : cidrsubnet(local.shared_supernet, var.tier_newbits, i)]
  management_cidrs = [cidrsubnet(local.shared_supernet, var.tier_newbits, var.management_subnet_index)]

  # Every range the shared admin plane occupies. Compute modules take this as
  # trusted_cidrs so the bastion and control node keep their way in after
  # vpc_cidr has been narrowed to a single ring.
  shared_cidrs = concat(local.public_cidrs, local.management_cidrs)

  env_supernets = {
    for i, e in var.environments : e.name => e.cidr != null ? e.cidr : cidrsubnet(var.vpc_cidr, var.supernet_newbits, i + 1)
  }

  # Flattened {env}-{tier} => placement map. Tier index picks both the address
  # slot within the ring and (when az_count > 1) the AZ, round-robin.
  env_tier_subnets = merge([
    for e in var.environments : {
      for ti, t in var.tiers : "${e.name}-${t}" => {
        env        = e.name
        tier       = t
        tier_index = ti
        az         = local.azs[ti % length(local.azs)]
        cidr       = cidrsubnet(local.env_supernets[e.name], var.tier_newbits, ti)
      }
    }
  ]...)

  nat_gateway_count = var.enable_nat_gateway ? (var.single_nat_gateway ? 1 : length(local.azs)) : 0

  # Which NAT each ring egresses through. A ring shares one route table across
  # its tiers, so with per-AZ NATs the rings are spread over them by index
  # rather than matched AZ-for-AZ; with the default single NAT it is moot.
  ring_nat_index = {
    for i, e in var.environments : e.name => var.single_nat_gateway ? 0 : i % max(local.nat_gateway_count, 1)
  }
  # --- Subnet layout guardrails (preconditions on aws_vpc.this) ---------------
  # Every subnet this module will create, by name. Checked at PLAN time for
  # subnets outside vpc_cidr and subnets that overlap each other, so a bad
  # pinned CIDR fails with the offending names instead of AWS rejecting
  # CreateSubnet halfway through an apply, after the VPC and some subnets
  # already exist. Same checks as the Azure lab's network module.
  # Here that covers a ring's pinned `cidr` landing on the shared supernet,
  # on another ring, or outside the VPC, and management_subnet_index colliding
  # with a public subnet.
  subnet_map = merge(
    { for i, c in local.public_cidrs : "public-${i + 1}" => c },
    { "management" = local.management_cidrs[0] },
    { for k, v in local.env_tier_subnets : k => v.cidr },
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
  }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, { Name = "${var.name_prefix}-igw${local.sfx}" })
}

#############################
# Shared subnets (public + management)
#############################

resource "aws_subnet" "public" {
  count = length(local.azs)

  vpc_id                  = aws_vpc.this.id
  cidr_block              = local.public_cidrs[count.index]
  availability_zone       = local.azs[count.index]
  map_public_ip_on_launch = var.map_public_ip_on_launch

  tags = merge(var.tags, {
    Name   = "${var.name_prefix}-shared-public-${local.azs[count.index]}${local.sfx}"
    Tier   = "public"
    AppEnv = "shared"
  })
}

resource "aws_subnet" "management" {
  count = 1

  vpc_id                  = aws_vpc.this.id
  cidr_block              = local.management_cidrs[0]
  availability_zone       = local.azs[0]
  map_public_ip_on_launch = false

  tags = merge(var.tags, {
    Name   = "${var.name_prefix}-shared-management-${local.azs[0]}${local.sfx}"
    Tier   = "management"
    AppEnv = "shared"
  })
}

#############################
# Per-environment tier subnets
#############################

# The environment name is in the subnet Name tag AND in the AppEnv tag, so both
# the console list and a tag-based query can separate the rings without anyone
# having to remember which /24 belongs to whom.
resource "aws_subnet" "ring" {
  for_each = local.env_tier_subnets

  vpc_id                  = aws_vpc.this.id
  cidr_block              = each.value.cidr
  availability_zone       = each.value.az
  map_public_ip_on_launch = false

  tags = merge(var.tags, {
    Name   = "${var.name_prefix}-${each.value.env}-${each.value.tier}-${each.value.az}${local.sfx}"
    Tier   = each.value.tier
    AppEnv = each.value.env
  })
}

#############################
# NAT gateways (shared by every ring)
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

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, { Name = "${var.name_prefix}-rt-shared-public${local.sfx}" })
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

resource "aws_route_table" "management" {
  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, { Name = "${var.name_prefix}-rt-shared-management${local.sfx}" })
}

resource "aws_route" "management_nat" {
  count = var.enable_nat_gateway ? 1 : 0

  route_table_id         = aws_route_table.management.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this[0].id
}

resource "aws_route_table_association" "management" {
  count          = length(aws_subnet.management)
  subnet_id      = aws_subnet.management[count.index].id
  route_table_id = aws_route_table.management.id
}

# One route table per ring rather than one shared private table. Functionally
# identical today — they all point at the same NAT — but it means a ring's
# egress can be cut, or pointed at an inspection appliance, by editing one
# table instead of picking subnets out of a shared one.
resource "aws_route_table" "ring" {
  for_each = { for e in var.environments : e.name => e }

  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, {
    Name   = "${var.name_prefix}-rt-${each.key}${local.sfx}"
    AppEnv = each.key
  })
}

resource "aws_route" "ring_nat" {
  for_each = var.enable_nat_gateway ? { for e in var.environments : e.name => e } : {}

  route_table_id         = aws_route_table.ring[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this[local.ring_nat_index[each.key]].id
}

resource "aws_route_table_association" "ring" {
  for_each = local.env_tier_subnets

  subnet_id      = aws_subnet.ring[each.key].id
  route_table_id = aws_route_table.ring[each.value.env].id
}

#############################
# VPC endpoints (shared)
#############################

# Reachable from every ring on 443. That is intentional: SSM Session Manager is
# the break-glass path into a host whose ring you have just fenced off, and an
# estate where the fence also locks the operator out is a lab you cannot debug.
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

# Placed in the management subnet, not in a ring: an endpoint ENI has to live
# somewhere, and putting it inside one ring would make that ring's deletion a
# problem for the other two. Single-AZ as a result, which is acceptable here.
resource "aws_vpc_endpoint" "interface" {
  for_each = toset(var.interface_endpoints)

  vpc_id              = aws_vpc.this.id
  service_name        = "com.amazonaws.${var.aws_region}.${each.value}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = aws_subnet.management[*].id
  security_group_ids  = [aws_security_group.endpoints.id]
  private_dns_enabled = true

  tags = merge(var.tags, { Name = "${var.name_prefix}-vpce-${each.value}${local.sfx}" })
}

resource "aws_vpc_endpoint" "s3" {
  count = var.enable_s3_gateway_endpoint ? 1 : 0

  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"

  route_table_ids = concat(
    [aws_route_table.public.id],
    [aws_route_table.management.id],
    [for k in keys(aws_route_table.ring) : aws_route_table.ring[k].id],
  )

  tags = merge(var.tags, { Name = "${var.name_prefix}-vpce-s3${local.sfx}" })
}
