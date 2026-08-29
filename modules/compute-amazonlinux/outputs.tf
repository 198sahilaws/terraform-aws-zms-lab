output "instance_ids" {
  description = "Map of logical name => Amazon Linux instance ID."
  value       = { for k, i in aws_instance.amazonlinux : k => i.id }
}

output "private_ips" {
  description = "Map of logical name => private IP."
  value       = { for k, i in aws_instance.amazonlinux : k => i.private_ip }
}

output "public_ips" {
  description = "Map of logical name => public IP (empty for these private hosts)."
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
  description = "Map of hostname => private IP for DNS registration (prefixed 'amazon-' so keys cannot collide with the other compute modules)."
  value       = { for k, i in aws_instance.amazonlinux : "amazon-${k}" => i.private_ip }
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
