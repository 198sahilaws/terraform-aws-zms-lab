output "instance_ids" {
  description = "Map of host key => Windows instance ID."
  value       = { for k, i in aws_instance.windows : k => i.id }
}

output "private_ips" {
  description = "Map of host key => private IP."
  value       = { for k, i in aws_instance.windows : k => i.private_ip }
}

output "public_ips" {
  description = "Map of host key => public IP (empty for these private hosts; present only if launched with a public IP)."
  value       = { for k, i in aws_instance.windows : k => i.public_ip }
}

output "security_group_id" {
  description = "Security group ID shared by the Windows workloads."
  value       = aws_security_group.windows.id
}

output "dns_records" {
  description = "Map of host key => private IP for DNS registration. modules/estate keeps host keys unique across every compute module."
  value       = { for k, i in aws_instance.windows : k => i.private_ip }
}

output "instances_detail" {
  description = "Per-instance details (Name, ID, subnet, AZ, IPs, role) for connection summaries."
  value = {
    for k, i in aws_instance.windows : k => {
      name        = i.tags["Name"]
      tags        = i.tags
      instance_id = i.id
      subnet_id   = i.subnet_id
      az          = i.availability_zone
      private_ip  = i.private_ip
      public_ip   = i.public_ip
      role        = i.tags["Role"]
    }
  }
}
