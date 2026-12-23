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

output "subnet_cidrs" {
  description = "Every subnet by name (one CIDR per AZ), including client, infra (empty) and ansible-management (control node)."
  value = merge({
    "public"      = module.estate.public_subnet_cidrs
    "private-app" = module.estate.private_app_subnet_cidrs
    "private-k8s" = module.estate.private_eks_subnet_cidrs
    "management"  = module.estate.management_subnet_cidrs
  }, module.estate.extra_subnet_cidrs)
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
  description = "Map of host key (web, db, client, middleware) => instance ID."
  value       = module.estate.ubuntu_instance_ids
}

output "ubuntu_private_ips" {
  description = "Map of host key (web, db, client, middleware) => private IP."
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

output "verify_control_node" {
  description = "Runs ../../scripts/verify-control-node.sh on the control node through SSM Run Command (print with: terraform output -raw verify_control_node). Step 1 prints a CommandId; give it to step 2 about a minute later. Works from bash and PowerShell."
  value = module.estate.ansible_control_instance_id == null ? null : join("\n", [
    "# 1. Send (the script travels base64-encoded inside the command; prints a CommandId):",
    "aws ssm send-command --region ${var.aws_region} --instance-ids ${module.estate.ansible_control_instance_id} --document-name AWS-RunShellScript --comment verify-control-node --parameters commands='echo ${filebase64("${path.module}/../../scripts/verify-control-node.sh")} | base64 -d | bash' --query Command.CommandId --output text",
    "# 2. Read the report (expect PASS on the last line):",
    "aws ssm get-command-invocation --region ${var.aws_region} --instance-id ${module.estate.ansible_control_instance_id} --command-id <CommandId> --query StandardOutputContent --output text",
  ])
}
