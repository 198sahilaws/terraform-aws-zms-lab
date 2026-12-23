#############################
# web-app-adds-deployment — outputs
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
  description = "Every subnet by name (one CIDR per AZ), including client, infra (domain controllers) and ansible-management (control node)."
  value = merge({
    "public"      = module.estate.public_subnet_cidrs
    "private-app" = module.estate.private_app_subnet_cidrs
    "private-k8s" = module.estate.private_eks_subnet_cidrs
    "management"  = module.estate.management_subnet_cidrs
  }, module.estate.extra_subnet_cidrs)
}

output "bastion_public_ip" {
  description = "Public IP of the Ubuntu (SSH) bastion; null unless bastion_type is linux or both."
  value       = module.estate.bastion_public_ip
}

output "windows_bastion_public_ip" {
  description = "Public IP of the Windows (RDP) bastion; null unless bastion_type is windows or both."
  value       = module.estate.windows_bastion_public_ip
}

output "linux_os" {
  description = "Distro and version per Linux tier, as resolved from linux_distro, linux_os_version and tier_os (version null: the AMI SSM parameter decides)."
  value       = local.tier_os
}

output "linux_private_ips" {
  description = "Map of tier (web, middleware, db, client) => private IP, whatever distro each runs."
  value       = module.estate.linux_private_ips
}

output "linux_instance_ids" {
  description = "Map of tier (web, middleware, db, client) => instance ID, whatever distro each runs."
  value = merge(
    module.estate.amazon_linux_instance_ids,
    module.estate.ubuntu_instance_ids,
    module.estate.rhel_instance_ids,
    module.estate.sles_instance_ids,
  )
}

output "all_host_private_ips" {
  description = "Map of host => private IP for every instance, including the bastion(s) and the Ansible control node."
  value       = module.estate.all_host_private_ips
}

output "private_zone_id" {
  description = "Route 53 private hosted zone ID (null when private_dns_zone_name is \"\")."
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
  description = "Private IP of the Ansible control node (ansible-management subnet)."
  value       = module.estate.ansible_control_private_ip
}

output "ansible_control_instance_id" {
  description = "Instance ID of the Ansible control node (reach it with: aws ssm start-session --target <id>)."
  value       = module.estate.ansible_control_instance_id
}

output "ansible_secret_name" {
  description = "Name of the consolidated Ansible credentials secret in Secrets Manager."
  value       = module.estate.ansible_secret_name
}

output "windows_admin_secret_arn" {
  description = "Secrets Manager secret holding the Windows admin password (read by the DCs at first boot)."
  value       = module.estate.windows_admin_secret_arn
}

output "stack_suffix" {
  description = "Random suffix appended to every resource name in this deployment."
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

# ---------------------------------------------------------------------------
# What this deployment adds to web-app
# ---------------------------------------------------------------------------

output "ad_domain" {
  description = "The forest Ansible builds (ADDomain / ADNetBIOS tags on both DCs)."
  value = {
    dns_name     = var.ad_domain_name
    netbios_name = local.ad_netbios_name
  }
}

output "domain_controllers" {
  description = "dc (forest root) and rodc: instance ID and fixed private IP (.10 / .12 of the infra subnet in their AZ). Point a host's DNS at the dc to join the domain."
  value = {
    for k in keys(local.windows_hosts) : k => {
      instance_id = module.estate.windows_instance_ids[k]
      private_ip  = module.estate.windows_private_ips[k]
      read_only   = k == "rodc"
    }
  }
}

output "verify_ad" {
  description = "Lists the domain controllers as AD sees them, through SSM Run Command on the dc (expect two, the rodc with IsReadOnly True). Run after Ansible has promoted both, about 30-45 minutes after apply. Print with: terraform output -raw verify_ad"
  value = join("\n", [
    "# 1. Send (prints a CommandId):",
    "aws ssm send-command --region ${var.aws_region} --instance-ids ${module.estate.windows_instance_ids["dc"]} --document-name AWS-RunPowerShellScript --comment verify-ad --parameters commands='Get-ADDomainController -Filter * | Format-Table Name,IPv4Address,IsReadOnly,Site -AutoSize | Out-String -Width 200' --query Command.CommandId --output text",
    "# 2. Read the result:",
    "aws ssm get-command-invocation --region ${var.aws_region} --instance-id ${module.estate.windows_instance_ids["dc"]} --command-id <CommandId> --query StandardOutputContent --output text",
  ])
}

# ---------------------------------------------------------------------------
# Quick reference, as in the Azure lab. Every value is defined once in
# local.quick_reference and exposed two ways:
#   terraform output quick_reference         all of them, nothing else
#   terraform output -raw web_private_ip     one value, for scripts
# ---------------------------------------------------------------------------

locals {
  quick_reference = {
    control_node_private_ip = module.estate.ansible_control_private_ip

    # The four tier keys always exist (local.tiers fixes them, whatever distro
    # each runs), so direct indexing cannot fail.
    web_private_ip        = module.estate.linux_private_ips["web"]
    middleware_private_ip = module.estate.linux_private_ips["middleware"]
    db_private_ip         = module.estate.linux_private_ips["db"]
    client_private_ip     = module.estate.linux_private_ips["client"]

    # Whichever bastion bastion_type builds: the Linux one for linux or both,
    # the Windows one for windows. try() turns "none" into null.
    bastion_private_ip = try(coalesce(module.estate.bastion_private_ip, module.estate.windows_bastion_private_ip), null)
    bastion_public_ip  = try(coalesce(module.estate.bastion_public_ip, module.estate.windows_bastion_public_ip), null)

    region                = var.aws_region
    bastion_allowed_cidrs = var.bastion_allowed_cidrs
    vpc_id                = module.estate.vpc_id
    client_subnet_ids     = module.estate.extra_subnet_ids["client"]
    ansible_secret_name   = module.estate.ansible_secret_name
    ad_netbios_name       = local.ad_netbios_name

    # The estate marks the key's path sensitive; its file name is not a
    # secret. abspath() returns forward slashes on Windows too, so basename()
    # works on every OS.
    private_key_file_name = nonsensitive(basename(module.estate.private_key_path))
  }
}

output "quick_reference" {
  description = "The lab quick-reference values in one object (Terraform prints the keys alphabetically)."
  value       = local.quick_reference
}

output "control_node_private_ip" {
  description = "Private IP of the Ansible control node (ansible-management subnet)."
  value       = local.quick_reference.control_node_private_ip
}

output "web_private_ip" {
  description = "Private IP of the web tier (gunicorn :8090)."
  value       = local.quick_reference.web_private_ip
}

output "middleware_private_ip" {
  description = "Private IP of the middleware tier (gunicorn :8091)."
  value       = local.quick_reference.middleware_private_ip
}

output "db_private_ip" {
  description = "Private IP of the db tier (MySQL / MariaDB :3306)."
  value       = local.quick_reference.db_private_ip
}

output "client_private_ip" {
  description = "Private IP of the client (client subnet)."
  value       = local.quick_reference.client_private_ip
}

output "bastion_private_ip" {
  description = "Private IP of the bastion bastion_type builds (the Linux one when both)."
  value       = local.quick_reference.bastion_private_ip
}
