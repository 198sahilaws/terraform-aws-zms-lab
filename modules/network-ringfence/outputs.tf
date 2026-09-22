output "vpc_id" {
  description = "ID of the VPC."
  value       = aws_vpc.this.id
}

output "vpc_cidr" {
  description = "CIDR block of the VPC. NOTE: this is the whole estate. Do not hand it to a compute module in this deployment — that would undo the ring fence. Use environment_cidrs instead."
  value       = aws_vpc.this.cidr_block
}

output "availability_zones" {
  description = "AZs the network spans."
  value       = local.azs
}

output "internet_gateway_id" {
  description = "ID of the Internet Gateway."
  value       = aws_internet_gateway.this.id
}

#############################
# Shared administrative plane
#############################

output "public_subnet_ids" {
  description = "IDs of the shared public subnets (bastion and NAT gateways)."
  value       = aws_subnet.public[*].id
}

output "public_subnet_cidrs" {
  description = "CIDR blocks of the shared public subnets."
  value       = local.public_cidrs
}

output "management_subnet_ids" {
  description = "IDs of the shared management subnet (Ansible control node and the interface endpoints)."
  value       = aws_subnet.management[*].id
}

output "management_subnet_cidrs" {
  description = "CIDR blocks of the shared management subnet."
  value       = local.management_cidrs
}

output "shared_cidrs" {
  description = "Every range the shared administrative plane occupies (public + management). Pass this as trusted_cidrs to each ring's compute module so the bastion and control node stay reachable after vpc_cidr has been narrowed to one ring."
  value       = local.shared_cidrs
}

output "shared_supernet_cidr" {
  description = "The supernet the shared public and management subnets are carved from."
  value       = local.shared_supernet
}

#############################
# Environment rings
#############################

output "environment_cidrs" {
  description = "Map of environment name => its supernet CIDR. This is the ring fence: pass a ring's value as vpc_cidr to that ring's compute module and its hosts stop accepting traffic from the other rings."
  value       = local.env_supernets
}

output "environment_subnet_ids" {
  description = "Map of environment name => subnet IDs IN TIER ORDER (the order of var.tiers). The ordering is the contract that makes subnet_ids[idx % count] in the compute module place role N into tier N's subnet, so do not sort or filter this on the way through."
  value = {
    for e in var.environments : e.name => [
      for t in var.tiers : aws_subnet.ring["${e.name}-${t}"].id
    ]
  }
}

output "environment_subnet_cidrs" {
  description = "Map of environment name => subnet CIDRs in tier order."
  value = {
    for e in var.environments : e.name => [
      for t in var.tiers : aws_subnet.ring["${e.name}-${t}"].cidr_block
    ]
  }
}

output "tier_subnets" {
  description = "Map of \"{environment}-{tier}\" => subnet detail (id, cidr, az, environment, tier). The flat view, for outputs and connection summaries."
  value = {
    for k, v in local.env_tier_subnets : k => {
      id          = aws_subnet.ring[k].id
      cidr        = aws_subnet.ring[k].cidr_block
      az          = aws_subnet.ring[k].availability_zone
      environment = v.env
      tier        = v.tier
    }
  }
}

output "environment_names" {
  description = "Environment names in declaration order."
  value       = [for e in var.environments : e.name]
}

output "tiers" {
  description = "Tier names in declaration order — the order environment_subnet_ids follows."
  value       = var.tiers
}

#############################
# Routing and endpoints
#############################

output "nat_gateway_ids" {
  description = "IDs of the NAT gateways."
  value       = aws_nat_gateway.this[*].id
}

output "nat_eip_public_ips" {
  description = "Public IPs of the NAT gateways."
  value       = aws_eip.nat[*].public_ip
}

output "public_route_table_id" {
  description = "ID of the shared public route table."
  value       = aws_route_table.public.id
}

output "management_route_table_id" {
  description = "ID of the shared management route table."
  value       = aws_route_table.management.id
}

output "environment_route_table_ids" {
  description = "Map of environment name => its route table ID. One per ring, so a ring's egress can be cut or redirected on its own."
  value       = { for k, rt in aws_route_table.ring : k => rt.id }
}

output "endpoint_security_group_id" {
  description = "Security group ID protecting the interface VPC endpoints."
  value       = aws_security_group.endpoints.id
}

output "interface_endpoint_ids" {
  description = "Map of service name => interface VPC endpoint ID."
  value       = { for k, v in aws_vpc_endpoint.interface : k => v.id }
}

output "s3_endpoint_id" {
  description = "ID of the S3 gateway VPC endpoint (null when disabled)."
  value       = try(aws_vpc_endpoint.s3[0].id, null)
}
