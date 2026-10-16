locals {
  sfx      = var.suffix == "" ? "" : "-${var.suffix}"
  az_count = length(var.subnet_ids)

  # One instance per role entry, round-robining across AZ subnets: server i lands
  # in subnet_ids[i % az_count]. The lowercase role value becomes the Role tag and
  # therefore the role_<value> Ansible inventory group.
  instances = {
    for idx, role in var.amazon_linux_server_roles : tostring(idx + 1) => {
      subnet_index = idx % local.az_count
      role         = role
    }
  }
}

# Amazon Linux publishes its AMI through an AWS SSM public parameter, so the ID
# resolves correctly in any region with no owner/name lookup and no pinning.
# This is why this module has no *_ami_id / *_ami_owners variables, unlike
# compute-sles and compute-rhel.
data "aws_ssm_parameter" "ami" {
  name = var.ami_ssm_parameter
}

# Amazon Linux workloads: all inbound from the VPC, all outbound. Mirrors the
# other compute modules — non-VPC inbound is dropped by the default deny, and
# the bastions keep their own admin-CIDR-locked SGs.
resource "aws_security_group" "amazonlinux" {
  name        = "${var.name_prefix}-amazonlinux-sg${local.sfx}"
  description = "Amazon Linux workloads: all inbound from the VPC, all outbound"
  vpc_id      = var.vpc_id

  ingress {
    description = "All inbound from within the VPC"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    description = "All outbound to anywhere"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.tags, { Name = "${var.name_prefix}-amazonlinux-sg${local.sfx}" })
}

resource "aws_instance" "amazonlinux" {
  for_each = local.instances

  ami                    = data.aws_ssm_parameter.ami.value
  instance_type          = var.instance_type
  subnet_id              = var.subnet_ids[each.value.subnet_index]
  key_name               = var.key_name
  vpc_security_group_ids = [aws_security_group.amazonlinux.id]
  iam_instance_profile   = var.iam_instance_profile

  # Enforce IMDSv2.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_size = var.root_volume_size
    volume_type = "gp3"
    encrypted   = true
    kms_key_id  = var.kms_key_id
    tags        = merge(var.tags, { Name = "${var.name_prefix}-amazonlinux-${each.key}-root${local.sfx}" })
  }

  # The SSM agent ships preinstalled on Amazon Linux as a plain systemd unit
  # (no snap wrapper, unlike Ubuntu), so enabling it is a single command.
  user_data = <<-EOT
    #cloud-config
    runcmd:
      - systemctl enable --now amazon-ssm-agent || true
  EOT

  # cloud-init only executes user-data on FIRST boot. Without this flag, editing
  # the block above updates the user_data attribute in place and the running
  # host never re-runs it — the apply looks clean and changes nothing on the box.
  # Replacement is safe: these are stateless lab workloads that Ansible rebuilds.
  user_data_replace_on_change = true

  # OS=linux puts these hosts in os_linux (SSH + become settings).
  # Distro=amazon selects inventory/group_vars/distro_amazon.yml (login user
  # ec2-user, dnf package handling). Role drives which playbooks target the host.
  tags = merge(var.tags, {
    Name   = "${var.name_prefix}-amazonlinux-${each.key}${local.sfx}"
    OS     = "linux"
    Distro = "amazon"
    Role   = each.value.role
  })

  lifecycle {
    # `ami` comes from an SSM public parameter that is re-read on every plan and
    # is ForceNew. Without this, the day AWS republishes "latest" an otherwise
    # unrelated apply proposes destroying and rebuilding every host in this
    # module. Re-imaging is now deliberate:
    #   terraform apply -replace='module.estate.module.amazonlinux[0].aws_instance.amazonlinux["app1"]'
    ignore_changes = [ami]
  }
}
