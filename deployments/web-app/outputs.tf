#############################
# web-application-deployment — outputs
#############################

output "vpc_id" {
  description = "ID of the VPC."
  value       = module.estate.vpc_id
}

output "vpc_cidr" {
  description = "CIDR block of the VPC."
  value       = module.estate.vpc_cidr
}

output "bastion_public_ip" {
  description = "Public IP of the Ubuntu bastion — the SSH entry point."
  value       = module.estate.bastion_public_ip
}

output "bastion_public_dns" {
  description = "Public DNS of the Ubuntu bastion."
  value       = module.estate.bastion_public_dns
}

output "ubuntu_instance_ids" {
  description = "Map of logical name (1=web, 2=db, 3=client, 4=middleware) => instance ID."
  value       = module.estate.ubuntu_instance_ids
}

output "ubuntu_private_ips" {
  description = "Map of logical name (1=web, 2=db, 3=client, 4=middleware) => private IP."
  value       = module.estate.ubuntu_private_ips
}

output "all_host_private_ips" {
  description = "Map of host => private IP for every instance, including the bastion and the Ansible control node."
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
  description = "Name of the generated EC2 key pair."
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
  description = "Name of the consolidated Ansible credentials secret."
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
