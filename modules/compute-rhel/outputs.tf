output "instance_ids" {
  description = "Map of host key => RHEL instance ID."
  value       = { for k, i in aws_instance.rhel : k => i.id }
}

output "private_ips" {
  description = "Map of host key => private IP."
  value       = { for k, i in aws_instance.rhel : k => i.private_ip }
}

output "public_ips" {
  description = "Map of host key => public IP (empty for these private hosts)."
  value       = { for k, i in aws_instance.rhel : k => i.public_ip }
}

output "security_group_id" {
  description = "Security group ID shared by the RHEL workloads (all major versions)."
  value       = aws_security_group.rhel.id
}

output "ami_ids" {
  description = "Map of pool (rhel8/rhel9/rhel10) => AMI actually used, pinned or discovered. Only active pools appear."
  value       = local.pool_ami_ids
}

output "dns_records" {
  description = "Map of host key => private IP for DNS registration. modules/estate keeps host keys unique across every compute module."
  value       = { for k, i in aws_instance.rhel : k => i.private_ip }
}

output "instances_detail" {
  description = "Per-instance details (Name, ID, subnet, IPs, major version, login user) for connection summaries."
  value = {
    for k, i in aws_instance.rhel : k => {
      name        = i.tags["Name"]
      tags        = i.tags
      instance_id = i.id
      subnet_id   = i.subnet_id
      az          = i.availability_zone
      private_ip  = i.private_ip
      public_ip   = i.public_ip
      distro      = i.tags["Distro"]
      os_version  = i.tags["OSVersion"]
      role        = i.tags["Role"]
      # Red Hat cloud images use ec2-user.
      username = "ec2-user"
    }
  }
}

output "roles_by_key" {
  description = "Map of instance key => Role tag value, taken from the input variable rather than from the created instance, so it is known during plan and safe to build map keys from."
  value       = { for k, h in var.hosts : k => h.role }
}
