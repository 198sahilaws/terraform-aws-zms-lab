#############################
# Network
#############################

output "vpc_id" {
  description = "ID of the VPC."
  value       = module.network.vpc_id
}

output "vpc_cidr" {
  description = "CIDR block of the VPC."
  value       = module.network.vpc_cidr
}

output "availability_zones" {
  description = "Availability zones the stack spans."
  value       = module.network.availability_zones
}

output "public_subnet_ids" {
  description = "Public subnet IDs."
  value       = module.network.public_subnet_ids
}

output "public_subnet_cidrs" {
  description = "Public subnet CIDR blocks."
  value       = module.network.public_subnet_cidrs
}

output "private_app_subnet_ids" {
  description = "Private EC2 subnet IDs."
  value       = module.network.private_app_subnet_ids
}

output "private_app_subnet_cidrs" {
  description = "Private EC2 subnet CIDR blocks."
  value       = module.network.private_app_subnet_cidrs
}

output "private_eks_subnet_ids" {
  description = "Private EKS subnet IDs."
  value       = module.network.private_eks_subnet_ids
}

output "private_eks_subnet_cidrs" {
  description = "Private EKS subnet CIDR blocks."
  value       = module.network.private_eks_subnet_cidrs
}

output "management_subnet_ids" {
  description = "Management subnet IDs (host the Ansible control node)."
  value       = module.network.management_subnet_ids
}

output "management_subnet_cidrs" {
  description = "Management subnet CIDR blocks."
  value       = module.network.management_subnet_cidrs
}

output "extra_subnet_ids" {
  description = "extra_subnets by name: subnet IDs, one per AZ."
  value       = module.network.extra_subnet_ids
}

output "extra_subnet_cidrs" {
  description = "extra_subnets by name: subnet CIDR blocks, one per AZ."
  value       = module.network.extra_subnet_cidrs
}

output "subnet_availability_zones" {
  description = "Map of subnet ID => availability zone (all tiers)."
  value       = module.network.subnet_azs
}

output "nat_gateway_ids" {
  description = "NAT gateway IDs."
  value       = module.network.nat_gateway_ids
}

output "nat_eip_ids" {
  description = "NAT gateway EIP allocation IDs."
  value       = module.network.nat_eip_ids
}

output "public_route_table_id" {
  description = "Public route table ID."
  value       = module.network.public_route_table_id
}

output "private_route_table_ids" {
  description = "Per-AZ private route table IDs."
  value       = module.network.private_route_table_ids
}

output "vpc_endpoint_ids" {
  description = "All VPC endpoint IDs (interface + S3 gateway)."
  value       = module.network.vpc_endpoint_ids
}

#############################
# DNS
#############################

output "private_zone_id" {
  description = "Route 53 private hosted zone ID."
  value       = module.dns.zone_id
}

output "private_record_fqdns" {
  description = "Map of hostname => FQDN for every instance A record."
  value       = module.dns.record_fqdns
}

#############################
# Bastion
#############################

output "bastion_public_ip" {
  description = "Public IP of the Linux bastion (SSH entry point). Null when disabled."
  value       = local.linux_bastion_public_ip
}

output "bastion_public_dns" {
  description = "Public DNS of the Linux bastion. Null when disabled."
  value       = local.linux_bastion_public_dns
}

output "bastion_private_ip" {
  description = "Private IP of the Linux bastion. Null when disabled."
  value       = local.linux_bastion_private_ip
}

output "windows_bastion_public_ip" {
  description = "Public IP of the Windows bastion (RDP entry point). Null when disabled."
  value       = var.enable_windows_bastion ? module.bastion_windows[0].public_ip : null
}

output "windows_bastion_private_ip" {
  description = "Private IP of the Windows bastion. Null when disabled."
  value       = var.enable_windows_bastion ? module.bastion_windows[0].private_ip : null
}

#############################
# Compute
#############################

output "amazon_linux_instance_ids" {
  description = "Map of host key => Amazon Linux instance ID."
  value       = local.amazon_instance_ids
}

output "amazon_linux_private_ips" {
  description = "Map of host key => Amazon Linux private IP."
  value       = local.amazon_private_ips
}

output "ubuntu_instance_ids" {
  description = "Map of host key => Ubuntu instance ID."
  value       = local.ubuntu_instance_ids
}

output "ubuntu_private_ips" {
  description = "Map of host key => Ubuntu private IP."
  value       = local.ubuntu_private_ips
}

# Combined view across every distro. Host keys are unique across the estate.
output "linux_private_ips" {
  description = "Map of host => private IP for every Linux WORKLOAD instance, across all four distros (Amazon Linux, Ubuntu, SLES, RHEL). Excludes the bastion and the Ansible control node — see all_host_private_ips for those."
  value = merge(
    local.amazon_private_ips,
    local.ubuntu_private_ips,
    local.enable_sles ? module.compute_sles[0].private_ips : {},
    local.enable_rhel ? module.compute_rhel[0].private_ips : {},
  )
}

output "sles_instance_ids" {
  description = "Map of host key => SLES instance ID (empty when no linux_hosts entry has distro sles)."
  value       = local.enable_sles ? module.compute_sles[0].instance_ids : {}
}

output "sles_private_ips" {
  description = "Map of host key => SLES private IP (empty when no host uses that distro)."
  value       = local.enable_sles ? module.compute_sles[0].private_ips : {}
}

output "sles_ami_ids" {
  description = "Map of pool (sles15/sles16) => AMI actually used. Only deployed releases appear."
  value       = local.enable_sles ? module.compute_sles[0].ami_ids : {}
}

output "rhel_instance_ids" {
  description = "Map of host key => RHEL instance ID (empty when no linux_hosts entry has distro rhel)."
  value       = local.enable_rhel ? module.compute_rhel[0].instance_ids : {}
}

output "rhel_private_ips" {
  description = "Map of host key => RHEL private IP (empty when no host uses that distro)."
  value       = local.enable_rhel ? module.compute_rhel[0].private_ips : {}
}

output "rhel_ami_ids" {
  description = "Map of pool (rhel8/rhel9/rhel10) => AMI actually used. Only deployed versions appear."
  value       = local.enable_rhel ? module.compute_rhel[0].ami_ids : {}
}

output "windows_instance_ids" {
  description = "Map of host key => Windows instance ID."
  value       = local.windows_instance_ids
}

output "windows_private_ips" {
  description = "Map of host key => Windows private IP."
  value       = local.windows_private_ips
}

output "windows_public_ips" {
  description = "Map of host key => Windows public IP (empty: these hosts are private)."
  value       = local.windows_public_ips
}

output "dc_private_ip" {
  description = "Fixed private IP of the forest-root DC (dc_ip_host_numbers.dc in its subnet unless the host sets private_ip); null without a dc host. Every domain member uses it for DNS."
  value       = local.dc_private_ip
}

output "domain_controller_ips" {
  description = "Map of host key => fixed private IP for every domain controller (dc, adc, rodc)."
  value       = { for k, h in var.windows_hosts : k => local.windows_private_ip[k] if contains(local.dc_roles, h.role) }
}

# Consolidated view of every host's private and public IP.
output "all_host_private_ips" {
  description = "Map of host => private IP for every instance in the estate: both bastions, the Ansible control node, all four Linux distros, and Windows."
  value = merge(
    var.enable_linux_bastion ? { bastion = local.linux_bastion_private_ip } : {},
    var.enable_windows_bastion ? { winbastion = module.bastion_windows[0].private_ip } : {},
    var.enable_ansible_control ? { "ansible-control" = module.ansible_control[0].private_ip } : {},
    local.amazon_private_ips,
    local.ubuntu_private_ips,
    local.enable_sles ? module.compute_sles[0].private_ips : {},
    local.enable_rhel ? module.compute_rhel[0].private_ips : {},
    local.windows_private_ips,
  )
}

output "all_host_public_ips" {
  description = "Map of host => public IP. Only the bastions have one; private workloads are empty."
  value = merge(
    var.enable_linux_bastion ? { bastion = local.linux_bastion_public_ip } : {},
    var.enable_windows_bastion ? { winbastion = module.bastion_windows[0].public_ip } : {},
    local.amazon_public_ips,
    local.ubuntu_public_ips,
    local.windows_public_ips,
  )
}

#############################
# Key pair
#############################

output "key_pair_name" {
  description = "Name of the generated EC2 key pair."
  value       = module.keypair.key_name
}

output "private_key_path" {
  description = "Local path to the generated private key .pem (sensitive)."
  value       = module.keypair.private_key_path
  sensitive   = true
}

#############################
# Deployment / IAM
#############################

output "instance_profile_arn" {
  description = "ARN of the SSM instance profile attached to all instances (Session Manager access)."
  value       = module.deployment.instance_profile_arn
}

#############################
# Ansible control node
#############################

output "ansible_control_private_ip" {
  description = "Private IP of the Ansible control node (null when disabled)."
  value       = one(module.ansible_control[*].private_ip)
}

output "ansible_control_instance_id" {
  description = "Instance ID of the Ansible control node (null when disabled)."
  value       = one(module.ansible_control[*].instance_id)
}

output "ansible_control_security_group_id" {
  description = "Control-node SG ID (source of the SSH/WinRM push rules on managed hosts)."
  value       = one(module.ansible_control[*].security_group_id)
}

output "ansible_control_fqdn" {
  description = "Private DNS name of the control node (when DNS + control node are enabled)."
  value       = try(module.dns.record_fqdns["ansible-control"], null)
}

output "ansible_secret_arn" {
  description = "ARN of the consolidated Ansible credentials secret (null when disabled)."
  value       = one(module.secrets[*].secret_arn)
}

output "ansible_secret_name" {
  description = "Name of the consolidated Ansible credentials secret (null when disabled)."
  value       = one(module.secrets[*].secret_name)
}

#############################
# Misc
#############################

output "stack_suffix" {
  description = "The random alphanumeric suffix appended to every resource name."
  value       = random_string.suffix.result
}

output "connection_details_file" {
  description = "Path to the generated connection-details.txt (instance names, IDs, subnets, IPs, SSH/RDP)."
  value       = local_file.connection_details.filename
}

output "windows_admin_secret_arn" {
  description = "ARN of the secret holding only the Windows admin password, which the Windows instances read at first boot (null without Windows hosts or the Windows bastion)."
  value       = one(module.windows_credential[*].secret_arn)
}
