#############################
# adds-deployment — outputs
#############################

output "vpc_id" {
  description = "ID of the VPC."
  value       = module.estate.vpc_id
}

output "vpc_cidr" {
  description = "CIDR block of the VPC."
  value       = module.estate.vpc_cidr
}

output "windows_bastion_public_ip" {
  description = "Public IP of the Windows bastion — the RDP entry point for the whole estate."
  value       = module.estate.windows_bastion_public_ip
}

output "windows_instance_ids" {
  description = "Map of logical name (1=dc, 2=adc, 3=rodc, 4=client) => instance ID."
  value       = module.estate.windows_instance_ids
}

output "windows_private_ips" {
  description = "Map of logical name (1=dc, 2=adc, 3=rodc, 4=client) => private IP. Instance 1 is the forest-root DC and is what domain-joined hosts use as their DNS server."
  value       = module.estate.windows_private_ips
}

output "all_host_private_ips" {
  description = "Map of host => private IP for every instance, including the Windows bastion and the Ansible control node."
  value       = module.estate.all_host_private_ips
}

output "private_zone_id" {
  description = "Route 53 private hosted zone ID."
  value       = module.estate.private_zone_id
}

output "private_record_fqdns" {
  description = "Map of hostname => FQDN for every instance A record."
  value       = module.estate.private_record_fqdns
}

output "key_pair_name" {
  description = "Name of the generated EC2 key pair (used for the Ansible control node)."
  value       = module.estate.key_pair_name
}

output "private_key_path" {
  description = "Local path to the generated private key .pem."
  value       = module.estate.private_key_path
  sensitive   = true
}

output "ansible_control_private_ip" {
  description = "Private IP of the Ansible control node."
  value       = module.estate.ansible_control_private_ip
}

output "ansible_control_instance_id" {
  description = "Instance ID of the Ansible control node (use with `aws ssm start-session`)."
  value       = module.estate.ansible_control_instance_id
}

output "ansible_secret_name" {
  description = "Name of the consolidated Ansible credentials secret (SSH key, WinRM account, DSRM and domain-join passwords)."
  value       = module.estate.ansible_secret_name
}

output "stack_suffix" {
  description = "The random alphanumeric suffix appended to every resource name."
  value       = module.estate.stack_suffix
}

output "connection_details_file" {
  description = "Path to the generated connection-details.txt."
  value       = module.estate.connection_details_file
}
