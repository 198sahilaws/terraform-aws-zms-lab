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
  description = "Map of host key (dc, adc, rodc, client, share) => instance ID."
  value       = module.estate.windows_instance_ids
}

output "windows_private_ips" {
  description = "Map of host key (dc, adc, rodc, client, share) => private IP. dc is the forest-root DC (fixed .10) and is what domain-joined hosts use as their DNS server."
  value       = module.estate.windows_private_ips
}

output "windows_fileshare_unc" {
  description = "UNC path of the SMB share published by playbooks/windows-share.yml on the share host, assuming that play's default share_name=data. Uses the IP rather than the hostname because the Route 53 private zone is not the AD DNS."
  value       = try("\\\\${module.estate.windows_private_ips["share"]}\\data", null)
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

output "verify_control_node" {
  description = "Runs ../../scripts/verify-control-node.sh on the control node through SSM Run Command (print with: terraform output -raw verify_control_node). Step 1 prints a CommandId; give it to step 2 about a minute later. Works from bash and PowerShell."
  value = module.estate.ansible_control_instance_id == null ? null : join("\n", [
    "# 1. Send (the script travels base64-encoded inside the command; prints a CommandId):",
    "aws ssm send-command --region ${var.aws_region} --instance-ids ${module.estate.ansible_control_instance_id} --document-name AWS-RunShellScript --comment verify-control-node --parameters commands='echo ${filebase64("${path.module}/../../scripts/verify-control-node.sh")} | base64 -d | bash' --query Command.CommandId --output text",
    "# 2. Read the report (expect PASS on the last line):",
    "aws ssm get-command-invocation --region ${var.aws_region} --instance-id ${module.estate.ansible_control_instance_id} --command-id <CommandId> --query StandardOutputContent --output text",
  ])
}

output "dc_private_ip" {
  description = "Fixed private IP of the forest-root DC (.10 of its subnet). Every domain member uses it for DNS."
  value       = module.estate.dc_private_ip
}

output "domain_controller_ips" {
  description = "Fixed private IPs of dc, adc and rodc."
  value       = module.estate.domain_controller_ips
}
