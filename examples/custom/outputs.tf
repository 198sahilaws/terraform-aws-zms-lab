#############################
# Outputs
#############################
#
# Straight passthrough of the estate module's outputs, so `terraform output`
# in this directory behaves exactly as it did when the repo root was the root
# module. Generated from modules/estate/outputs.tf - keep in step with it.

output "vpc_id" {
  description = "ID of the VPC."
  value       = module.estate.vpc_id
}

output "vpc_cidr" {
  description = "CIDR block of the VPC."
  value       = module.estate.vpc_cidr
}

output "availability_zones" {
  description = "Availability zones the stack spans."
  value       = module.estate.availability_zones
}

output "public_subnet_ids" {
  description = "Public subnet IDs."
  value       = module.estate.public_subnet_ids
}

output "public_subnet_cidrs" {
  description = "Public subnet CIDR blocks."
  value       = module.estate.public_subnet_cidrs
}

output "private_app_subnet_ids" {
  description = "Private EC2 subnet IDs."
  value       = module.estate.private_app_subnet_ids
}

output "private_app_subnet_cidrs" {
  description = "Private EC2 subnet CIDR blocks."
  value       = module.estate.private_app_subnet_cidrs
}

output "private_eks_subnet_ids" {
  description = "Private EKS subnet IDs."
  value       = module.estate.private_eks_subnet_ids
}

output "private_eks_subnet_cidrs" {
  description = "Private EKS subnet CIDR blocks."
  value       = module.estate.private_eks_subnet_cidrs
}

output "management_subnet_ids" {
  description = "Management subnet IDs (host the Ansible control node)."
  value       = module.estate.management_subnet_ids
}

output "management_subnet_cidrs" {
  description = "Management subnet CIDR blocks."
  value       = module.estate.management_subnet_cidrs
}

output "subnet_availability_zones" {
  description = "Map of subnet ID => availability zone (all tiers)."
  value       = module.estate.subnet_availability_zones
}

output "nat_gateway_ids" {
  description = "NAT gateway IDs."
  value       = module.estate.nat_gateway_ids
}

output "nat_eip_ids" {
  description = "NAT gateway EIP allocation IDs."
  value       = module.estate.nat_eip_ids
}

output "public_route_table_id" {
  description = "Public route table ID."
  value       = module.estate.public_route_table_id
}

output "private_route_table_ids" {
  description = "Per-AZ private route table IDs."
  value       = module.estate.private_route_table_ids
}

output "vpc_endpoint_ids" {
  description = "All VPC endpoint IDs (interface + S3 gateway)."
  value       = module.estate.vpc_endpoint_ids
}

output "private_zone_id" {
  description = "Route 53 private hosted zone ID."
  value       = module.estate.private_zone_id
}

output "private_record_fqdns" {
  description = "Map of hostname => FQDN for every instance A record."
  value       = module.estate.private_record_fqdns
}

output "bastion_public_ip" {
  description = "Public IP of the Linux bastion (SSH entry point). Null when disabled."
  value       = module.estate.bastion_public_ip
}

output "bastion_public_dns" {
  description = "Public DNS of the Linux bastion. Null when disabled."
  value       = module.estate.bastion_public_dns
}

output "bastion_private_ip" {
  description = "Private IP of the Linux bastion. Null when disabled."
  value       = module.estate.bastion_private_ip
}

output "windows_bastion_public_ip" {
  description = "Public IP of the Windows bastion (RDP entry point). Null when disabled."
  value       = module.estate.windows_bastion_public_ip
}

output "windows_bastion_private_ip" {
  description = "Private IP of the Windows bastion. Null when disabled."
  value       = module.estate.windows_bastion_private_ip
}

output "amazon_linux_instance_ids" {
  description = "Map of host key => Amazon Linux instance ID."
  value       = module.estate.amazon_linux_instance_ids
}

output "amazon_linux_private_ips" {
  description = "Map of host key => Amazon Linux private IP."
  value       = module.estate.amazon_linux_private_ips
}

output "ubuntu_instance_ids" {
  description = "Map of host key => Ubuntu instance ID."
  value       = module.estate.ubuntu_instance_ids
}

output "ubuntu_private_ips" {
  description = "Map of host key => Ubuntu private IP."
  value       = module.estate.ubuntu_private_ips
}

output "linux_private_ips" {
  description = "Map of host => private IP for every Linux WORKLOAD instance, across all four distros (Amazon Linux, Ubuntu, SLES, RHEL). Excludes the bastion and the Ansible control node — see all_host_private_ips for those."
  value       = module.estate.linux_private_ips
}

output "sles_instance_ids" {
  description = "Map of host key => SLES instance ID (empty when no linux_hosts entry has distro sles)."
  value       = module.estate.sles_instance_ids
}

output "sles_private_ips" {
  description = "Map of host key => SLES private IP (empty when no host uses that distro)."
  value       = module.estate.sles_private_ips
}

output "sles_ami_ids" {
  description = "Map of pool (sles15/sles16) => AMI actually used. Only deployed releases appear."
  value       = module.estate.sles_ami_ids
}

output "rhel_instance_ids" {
  description = "Map of host key => RHEL instance ID (empty when no linux_hosts entry has distro rhel)."
  value       = module.estate.rhel_instance_ids
}

output "rhel_private_ips" {
  description = "Map of host key => RHEL private IP (empty when no host uses that distro)."
  value       = module.estate.rhel_private_ips
}

output "rhel_ami_ids" {
  description = "Map of pool (rhel8/rhel9/rhel10) => AMI actually used. Only deployed versions appear."
  value       = module.estate.rhel_ami_ids
}

output "windows_instance_ids" {
  description = "Map of host key => Windows instance ID."
  value       = module.estate.windows_instance_ids
}

output "windows_private_ips" {
  description = "Map of host key => Windows private IP."
  value       = module.estate.windows_private_ips
}

output "windows_public_ips" {
  description = "Map of host key => Windows public IP (empty: these hosts are private)."
  value       = module.estate.windows_public_ips
}

output "all_host_private_ips" {
  description = "Map of host => private IP for every instance in the estate: both bastions, the Ansible control node, all four Linux distros, and Windows."
  value       = module.estate.all_host_private_ips
}

output "all_host_public_ips" {
  description = "Map of host => public IP. Only the bastions have one; private workloads are empty."
  value       = module.estate.all_host_public_ips
}

output "key_pair_name" {
  description = "Name of the generated EC2 key pair."
  value       = module.estate.key_pair_name
}

output "private_key_path" {
  description = "Local path to the generated private key .pem (sensitive)."
  value       = module.estate.private_key_path
  sensitive   = true
}

output "instance_profile_arn" {
  description = "ARN of the SSM instance profile attached to all instances (Session Manager access)."
  value       = module.estate.instance_profile_arn
}

output "ansible_control_private_ip" {
  description = "Private IP of the Ansible control node (null when disabled)."
  value       = module.estate.ansible_control_private_ip
}

output "ansible_control_instance_id" {
  description = "Instance ID of the Ansible control node (null when disabled)."
  value       = module.estate.ansible_control_instance_id
}

output "ansible_control_security_group_id" {
  description = "Control-node SG ID (source of the SSH/WinRM push rules on managed hosts)."
  value       = module.estate.ansible_control_security_group_id
}

output "ansible_control_fqdn" {
  description = "Private DNS name of the control node (when DNS + control node are enabled)."
  value       = module.estate.ansible_control_fqdn
}

output "ansible_secret_arn" {
  description = "ARN of the consolidated Ansible credentials secret (null when disabled)."
  value       = module.estate.ansible_secret_arn
}

output "ansible_secret_name" {
  description = "Name of the consolidated Ansible credentials secret (null when disabled)."
  value       = module.estate.ansible_secret_name
}

output "stack_suffix" {
  description = "The random alphanumeric suffix appended to every resource name."
  value       = module.estate.stack_suffix
}

output "connection_details_file" {
  description = "Path to the generated connection-details.txt (instance names, IDs, subnets, IPs, SSH/RDP)."
  value       = module.estate.connection_details_file
}

output "dc_private_ip" {
  description = "Fixed private IP of the forest-root DC (dc_ip_host_numbers.dc in its subnet unless the host sets private_ip); null without a dc host."
  value       = module.estate.dc_private_ip
}

output "domain_controller_ips" {
  description = "Map of host key => fixed private IP for every domain controller (dc, adc, rodc)."
  value       = module.estate.domain_controller_ips
}

output "verify_control_node" {
  description = "Runs ../../scripts/verify-control-node.sh on the control node through SSM Run Command (print with: terraform output -raw verify_control_node). Step 1 prints a CommandId; give it to step 2 about a minute later. Works from bash and PowerShell."
  value = module.estate.ansible_control_instance_id == null ? null : join("\n", [
    "# 1. Send (the script travels base64-encoded inside the command; prints a CommandId):",
    "aws ssm send-command --region ${var.aws_region} --instance-ids ${module.estate.ansible_control_instance_id} --document-name AWS-RunShellScript --comment verify-control-node --parameters commands='echo ${filebase64("${path.module}/../../scripts/verify-control-node.sh")} | base64 -d | bash' --query Command.CommandId --output text",
    "# 2. Read the report (expect PASS on the last line):",
    "aws ssm get-command-invocation --region ${var.aws_region} --instance-id ${module.estate.ansible_control_instance_id} --command-id <CommandId> --query StandardOutputContent --output text",
  ])
}
