output "instance_ids" {
  description = "Map of logical name => SLES instance ID."
  value       = { for k, i in aws_instance.sles : k => i.id }
}

output "private_ips" {
  description = "Map of logical name => private IP."
  value       = { for k, i in aws_instance.sles : k => i.private_ip }
}

output "public_ips" {
  description = "Map of logical name => public IP (empty for these private hosts)."
  value       = { for k, i in aws_instance.sles : k => i.public_ip }
}

output "security_group_id" {
  description = "Security group ID shared by the SLES workloads."
  value       = aws_security_group.sles.id
}

output "ami_id" {
  description = "AMI actually used (either the pinned sles_ami_id or the discovered SUSE image)."
  value       = local.ami_id
}

output "dns_records" {
  description = "Map of hostname => private IP for DNS registration (hostnames prefixed with sles- to avoid collisions with the other compute modules)."
  value       = { for k, i in aws_instance.sles : "sles-${k}" => i.private_ip }
}

output "instances_detail" {
  description = "Per-instance details (Name, ID, subnet, IPs, login user) for connection summaries."
  value = {
    for k, i in aws_instance.sles : k => {
      name        = i.tags["Name"]
      instance_id = i.id
      subnet_id   = i.subnet_id
      az          = i.availability_zone
      private_ip  = i.private_ip
      public_ip   = i.public_ip
      distro      = i.tags["Distro"]
      role        = i.tags["Role"]
      # SUSE public-cloud images use ec2-user (there is no 'sles' account).
      username = "ec2-user"
    }
  }
}
