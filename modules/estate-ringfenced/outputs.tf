#############################
# Network
#############################

output "vpc_id" {
  description = "ID of the shared VPC."
  value       = module.network.vpc_id
}

output "vpc_cidr" {
  description = "CIDR block of the shared VPC."
  value       = module.network.vpc_cidr
}

output "availability_zones" {
  description = "Availability zones the estate spans."
  value       = module.network.availability_zones
}

output "public_subnet_ids" {
  description = "Shared public subnet IDs (bastion, NAT)."
  value       = module.network.public_subnet_ids
}

output "management_subnet_ids" {
  description = "Shared management subnet IDs (Ansible control node, interface endpoints)."
  value       = module.network.management_subnet_ids
}

output "shared_cidrs" {
  description = "Ranges the shared admin plane occupies — trusted by every ring."
  value       = module.network.shared_cidrs
}

#############################
# Rings
#############################

output "environment_names" {
  description = "Ring names in declaration order."
  value       = module.network.environment_names
}

output "environment_cidrs" {
  description = "Map of ring name => supernet CIDR. Also the ring's security-group trust boundary."
  value       = module.network.environment_cidrs
}

output "environment_subnet_ids" {
  description = "Map of ring name => subnet IDs in tier order."
  value       = module.network.environment_subnet_ids
}

output "environment_subnet_cidrs" {
  description = "Map of ring name => subnet CIDRs in tier order."
  value       = module.network.environment_subnet_cidrs
}

output "environment_route_table_ids" {
  description = "Map of ring name => route table ID."
  value       = module.network.environment_route_table_ids
}

output "tier_subnets" {
  description = "Map of \"{ring}-{tier}\" => subnet detail (id, cidr, az, environment, tier)."
  value       = module.network.tier_subnets
}

output "tiers" {
  description = "Tier names in the order that drives both subnet layout and host placement."
  value       = var.tiers
}

output "ring_security_group_ids" {
  description = "Map of ring name => the security groups that ARE that ring's fence: one per distro the ring runs (one, Ubuntu, by default). Each trusts only its own ring's supernet plus the shared admin ranges."
  value = {
    for env in keys(local.environments_by_name) : env => compact([
      try(module.compute_ubuntu[env].security_group_id, ""),
      try(module.compute_amazonlinux[env].security_group_id, ""),
      try(module.compute_rhel[env].security_group_id, ""),
      try(module.compute_sles[env].security_group_id, ""),
    ])
  }
}

output "tier_os" {
  description = "Distro and version per tier, the same in every ring (tier_os, Ubuntu where unset)."
  value       = { for t, o in local.tier_os_resolved : t => { distro = o.distro, os_version = o.os_version } }
}

output "ring_instance_ids" {
  description = "Map of \"{ring}-{tier}\" => instance ID."
  value       = { for k, d in local.ring_instances : k => d.instance_id }
}

output "ring_private_ips" {
  description = "Map of \"{ring}-{tier}\" => private IP, e.g. prod-web => 10.90.16.x."
  value       = { for k, d in local.ring_instances : k => d.private_ip }
}

output "ring_instances_detail" {
  description = "Map of \"{ring}-{tier}\" => full detail (name, tags, instance_id, subnet_id, az, IPs, login user, role, environment)."
  value       = local.ring_instances
}

#############################
# DNS
#############################

output "private_zone_id" {
  description = "Route 53 private hosted zone ID."
  value       = module.dns.zone_id
}

output "private_record_fqdns" {
  description = "Map of hostname => FQDN. Ring hosts are {ring}-{tier}, e.g. prod-web."
  value       = module.dns.record_fqdns
}

#############################
# Shared admin plane
#############################

output "bastion_public_ip" {
  description = "Public IP of the Ubuntu bastion (null when disabled)."
  value       = local.linux_bastion_public_ip
}

output "bastion_public_dns" {
  description = "Public DNS of the Ubuntu bastion (null when disabled)."
  value       = local.linux_bastion_public_dns
}

output "bastion_private_ip" {
  description = "Private IP of the Ubuntu bastion (null when disabled)."
  value       = local.linux_bastion_private_ip
}

output "ansible_control_private_ip" {
  description = "Private IP of the Ansible control node (null when disabled)."
  value       = one(module.ansible_control[*].private_ip)
}

output "ansible_control_instance_id" {
  description = "Instance ID of the Ansible control node (null when disabled)."
  value       = one(module.ansible_control[*].instance_id)
}

output "ansible_control_security_group_id" {
  description = "Control-node security group ID."
  value       = one(module.ansible_control[*].security_group_id)
}

output "ansible_secret_arn" {
  description = "ARN of the consolidated Ansible credentials secret (null when disabled)."
  value       = one(module.secrets[*].secret_arn)
}

output "ansible_secret_name" {
  description = "Name of the consolidated Ansible credentials secret (null when disabled)."
  value       = one(module.secrets[*].secret_name)
}

output "all_host_private_ips" {
  description = "Map of host => private IP for every instance: bastion, control node and every ring host."
  value = merge(
    var.enable_linux_bastion ? { bastion = local.linux_bastion_private_ip } : {},
    var.enable_ansible_control ? { "ansible-control" = module.ansible_control[0].private_ip } : {},
    { for k, d in local.ring_instances : k => d.private_ip },
  )
}

#############################
# Key pair / IAM / misc
#############################

output "key_pair_name" {
  description = "Name of the generated EC2 key pair (shared by every ring)."
  value       = module.keypair.key_name
}

output "private_key_path" {
  description = "Local path to the generated private key .pem (sensitive)."
  value       = module.keypair.private_key_path
  sensitive   = true
}

output "instance_profile_arn" {
  description = "ARN of the SSM instance profile attached to every instance."
  value       = module.deployment.instance_profile_arn
}

output "stack_suffix" {
  description = "The random alphanumeric suffix appended to every resource name."
  value       = random_string.suffix.result
}

output "connection_details_file" {
  description = "Path to the generated connection-details.txt, grouped by ring."
  value       = local_file.connection_details.filename
}
