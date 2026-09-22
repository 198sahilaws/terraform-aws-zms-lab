output "instance_ids" {
  description = "Map of logical name => Ubuntu instance ID."
  value       = { for k, i in aws_instance.ubuntu : k => i.id }
}

output "private_ips" {
  description = "Map of logical name => private IP."
  value       = { for k, i in aws_instance.ubuntu : k => i.private_ip }
}

output "public_ips" {
  description = "Map of logical name => public IP (empty for these private hosts)."
  value       = { for k, i in aws_instance.ubuntu : k => i.public_ip }
}

output "security_group_id" {
  description = "Security group ID shared by the Ubuntu workloads."
  value       = aws_security_group.ubuntu.id
}

output "ami_id" {
  description = "AMI resolved from the SSM public parameter."
  value       = data.aws_ssm_parameter.ami.value
}

# NOTE: the keys here are the for_each index ("ubuntu-1", "ubuntu-2", ...), which
# is unique across the OTHER compute modules but NOT across two calls to this one.
# A caller instantiating this module more than once (the ring-fenced estate does,
# once per environment) must build its own record map from instances_detail —
# merging these would silently drop every ring but the last.
output "dns_records" {
  description = "Map of hostname => private IP for DNS registration (prefixed 'ubuntu-' so keys cannot collide with the other compute modules). Not safe to merge across multiple instantiations of this module — see the note above."
  value       = { for k, i in aws_instance.ubuntu : "ubuntu-${k}" => i.private_ip }
}

output "instances_detail" {
  description = "Per-instance details (Name, ID, subnet, IPs, login user) for connection summaries."
  value = {
    for k, i in aws_instance.ubuntu : k => {
      name        = i.tags["Name"]
      tags        = i.tags
      instance_id = i.id
      subnet_id   = i.subnet_id
      az          = i.availability_zone
      private_ip  = i.private_ip
      public_ip   = i.public_ip
      distro      = i.tags["Distro"]
      role        = i.tags["Role"]
      # Ubuntu cloud images use the 'ubuntu' account.
      username = "ubuntu"
    }
  }
}
