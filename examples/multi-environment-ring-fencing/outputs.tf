#############################
# multi-environment-ring-fencing — outputs
#############################
#
# Everything here is also written, in a readable form, to connection-details.txt
# beside the state file. These outputs exist so other tooling can consume the
# same facts without parsing that text.

#############################
# Getting in
#############################

output "bastion_public_ip" {
  description = "Public IP of the shared bastion. The only way into any ring over SSH."
  value       = module.estate.bastion_public_ip
}

output "bastion_ssh_command" {
  description = "Ready-to-paste SSH command for the bastion."
  value       = module.estate.bastion_public_ip == null ? "bastion disabled" : "ssh -i ${module.estate.key_pair_name}.pem ubuntu@${module.estate.bastion_public_ip}"
}

output "ansible_control_private_ip" {
  description = "Private IP of the shared Ansible control node. It converges every ring."
  value       = module.estate.ansible_control_private_ip
}

output "ansible_control_session_command" {
  description = "Session Manager command for the control node — no bastion hop, no key needed."
  value       = module.estate.ansible_control_instance_id == null ? "control node disabled" : "aws ssm start-session --target ${module.estate.ansible_control_instance_id} --region ${var.aws_region}"
}

output "connection_details_file" {
  description = "Path to the generated connection-details.txt (hosts grouped by ring, plus how to prove the fence holds)."
  value       = module.estate.connection_details_file
}

#############################
# The rings
#############################

output "environment_names" {
  description = "Ring names, in declaration order."
  value       = module.estate.environment_names
}

output "environment_cidrs" {
  description = "Map of ring => supernet. This is also the ring's trust boundary: its security group admits this range and the shared admin ranges, nothing else."
  value       = module.estate.environment_cidrs
}

output "ring_private_ips" {
  description = "Map of \"{ring}-{tier}\" => private IP, e.g. prod-web => 10.90.16.x."
  value       = module.estate.ring_private_ips
}

output "ring_instance_ids" {
  description = "Map of \"{ring}-{tier}\" => instance ID. Feed any of these to `aws ssm start-session --target`."
  value       = module.estate.ring_instance_ids
}

output "ring_security_group_ids" {
  description = "Map of ring => the security groups that ARE that ring's fence (one per distro the tiers use; one with the all-Ubuntu default)."
  value       = module.estate.ring_security_group_ids
}

output "tier_os" {
  description = "Distro and version per tier, the same in every ring."
  value       = module.estate.tier_os
}

output "tier_subnets" {
  description = "Map of \"{ring}-{tier}\" => subnet detail (id, cidr, az, environment, tier). The subnet names carry the ring name too, so the console is readable without this."
  value       = module.estate.tier_subnets
}

output "private_record_fqdns" {
  description = "Map of hostname => FQDN in the private zone. Ring hosts resolve as {ring}-{tier}, e.g. prod-middleware.ringfence.internal.local."
  value       = module.estate.private_record_fqdns
}

#############################
# Proving the fence
#############################

output "fence_test" {
  description = "Two commands that demonstrate the isolation. Run them from the control node. The first must succeed; the second must TIME OUT — a fast 'Connection refused' would mean the packet arrived and only the listener was missing, which is not a fence."
  value = length(module.estate.environment_names) < 2 ? "need at least two rings" : join("\n", [
    format(
      "SAME RING, must succeed:  nc -vz -w 5 %s 8091",
      lookup(module.estate.ring_private_ips, "${module.estate.environment_names[0]}-middleware", "n/a")
    ),
    format(
      "CROSS RING, must time out: nc -vz -w 5 %s 8091",
      lookup(module.estate.ring_private_ips, "${module.estate.environment_names[1]}-middleware", "n/a")
    ),
  ])
}

#############################
# Plumbing
#############################

output "vpc_id" {
  description = "ID of the shared VPC."
  value       = module.estate.vpc_id
}

output "key_pair_name" {
  description = "EC2 key pair name; one key for the whole estate including every ring."
  value       = module.estate.key_pair_name
}

output "private_key_path" {
  description = "Local path to the generated .pem."
  value       = module.estate.private_key_path
  sensitive   = true
}

output "ansible_secret_name" {
  description = "Consolidated Ansible credentials secret. One secret for the estate — the rings are separated by network, not by credential."
  value       = module.estate.ansible_secret_name
}

output "stack_suffix" {
  description = "Random suffix appended to every resource name in this estate."
  value       = module.estate.stack_suffix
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
