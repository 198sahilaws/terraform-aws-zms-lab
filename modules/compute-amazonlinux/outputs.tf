output "instance_ids" {
  description = "Map of host key => Amazon Linux instance ID."
  value       = { for k, i in aws_instance.amazonlinux : k => i.id }
}

output "private_ips" {
  description = "Map of host key => private IP."
  value       = { for k, i in aws_instance.amazonlinux : k => i.private_ip }
}

output "public_ips" {
  description = "Map of host key => public IP (empty for these private hosts)."
  value       = { for k, i in aws_instance.amazonlinux : k => i.public_ip }
}

output "security_group_id" {
  description = "Security group ID shared by the Amazon Linux workloads."
  value       = aws_security_group.amazonlinux.id
}

output "ami_id" {
  description = "AMI resolved from the SSM public parameter."
  value       = data.aws_ssm_parameter.ami.value
}

output "dns_records" {
  description = "Map of host key => private IP for DNS registration. modules/estate keeps host keys unique across every compute module."
  value       = { for k, i in aws_instance.amazonlinux : k => i.private_ip }
}

output "instances_detail" {
  description = "Per-instance details (Name, ID, subnet, IPs, login user) for connection summaries."
  value = {
    for k, i in aws_instance.amazonlinux : k => {
      name        = i.tags["Name"]
      tags        = i.tags
      instance_id = i.id
      subnet_id   = i.subnet_id
      az          = i.availability_zone
      private_ip  = i.private_ip
      public_ip   = i.public_ip
      distro      = i.tags["Distro"]
      role        = i.tags["Role"]
      # Amazon Linux images use ec2-user; there is no 'ubuntu' account.
      username = "ec2-user"
    }
  }
}

output "roles_by_key" {
  description = "Map of instance key => Role tag value, taken from the input variable rather than from the created instance, so it is known during plan and safe to build map keys from."
  value       = { for k, h in var.hosts : k => h.role }
}
