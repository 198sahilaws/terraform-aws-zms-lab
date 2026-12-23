locals {
  sfx = var.suffix == "" ? "" : "-${var.suffix}"

  # vpc_cidr is the primary trust boundary; trusted_cidrs widens it without
  # widening the VPC. With trusted_cidrs empty this is exactly [var.vpc_cidr],
  # so the flat estate sees no diff. The ring-fenced estate passes one ring's
  # supernet as vpc_cidr and the shared admin subnets as trusted_cidrs (same
  # input as compute-ubuntu).
  ingress_cidrs = distinct(concat([var.vpc_cidr], var.trusted_cidrs))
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
    cidr_blocks = local.ingress_cidrs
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
  for_each = var.hosts

  ami                    = data.aws_ssm_parameter.ami.value
  instance_type          = coalesce(each.value.instance_type, var.instance_type)
  subnet_id              = each.value.subnet_id
  private_ip             = each.value.private_ip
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
    tags        = merge(var.tags, each.value.tags, { Name = "${var.name_prefix}-${each.key}-root${local.sfx}" })
  }

  # The SSM agent ships preinstalled on Amazon Linux as a plain systemd unit
  # (no snap wrapper, unlike Ubuntu), so enabling it is a single command.
  user_data = <<-EOT
    #cloud-config
    runcmd:
      - systemctl enable --now amazon-ssm-agent || true
  EOT

  # OS=linux puts these hosts in os_linux (SSH + become settings).
  # Distro=amazon selects inventory/group_vars/distro_amazon.yml (login user
  # ec2-user, dnf package handling). Role drives which playbooks target the host.
  tags = merge(var.tags, each.value.tags, {
    Name   = "${var.name_prefix}-${each.key}${local.sfx}"
    OS     = "linux"
    Distro = "amazon"
    Role   = each.value.role
  })
}
