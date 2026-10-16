locals {
  sfx = var.suffix == "" ? "" : "-${var.suffix}"
}

# Resolve the bastion AMI region-agnostically from an SSM public parameter.
data "aws_ssm_parameter" "ami" {
  name = var.ami_ssm_parameter
}

# The only internet-facing SSH entry point. Ingress 22 is locked to admin CIDRs.
resource "aws_security_group" "bastion" {
  name        = "${var.name_prefix}-bastion-sg${local.sfx}"
  description = "Bastion host: SSH in from admin CIDRs only, egress into the VPC"
  vpc_id      = var.vpc_id

  ingress {
    description = "SSH from approved admin CIDRs"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = var.bastion_allowed_cidrs
  }

  egress {
    description = "All egress (reach private hosts, SSM endpoints, package mirrors)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.tags, { Name = "${var.name_prefix}-bastion-sg${local.sfx}" })
}

resource "aws_instance" "bastion" {
  ami                         = data.aws_ssm_parameter.ami.value
  instance_type               = var.instance_type
  subnet_id                   = var.subnet_id
  key_name                    = var.key_name
  vpc_security_group_ids      = [aws_security_group.bastion.id]
  iam_instance_profile        = var.iam_instance_profile
  associate_public_ip_address = true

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
    tags        = merge(var.tags, { Name = "${var.name_prefix}-bastion-root${local.sfx}" })
  }

  # On Ubuntu the SSM agent is delivered as a SNAP, so the unit is named
  # snap.amazon-ssm-agent.amazon-ssm-agent.service; other images ship the deb
  # under the plain name. Both names must be tried SEPARATELY: passing them to
  # one `systemctl enable --now` call fails the whole invocation when either
  # unit is missing, which is always, so the old single-call form enabled
  # nothing and the trailing `|| true` hid it. Session Manager access to the
  # bastion depended on an agent that was never started.
  user_data = <<-EOT
    #cloud-config
    package_update: true
    runcmd:
      - systemctl enable --now snap.amazon-ssm-agent.amazon-ssm-agent.service 2>/dev/null || systemctl enable --now amazon-ssm-agent 2>/dev/null || true
  EOT

  # cloud-init only executes user-data on FIRST boot. Without this flag, editing
  # the block above updates the user_data attribute in place and the running
  # host never re-runs it — the apply looks clean and changes nothing on the box.
  # The bastion holds no state, so replacement is safe. Note it changes the
  # public IP unless associate_eip = true.
  user_data_replace_on_change = true

  tags = merge(var.tags, {
    Name = "${var.name_prefix}-bastion${local.sfx}"
    Role = "bastion"
  })

  lifecycle {
    # `ami` comes from an SSM public parameter that is re-read on every plan and
    # is ForceNew, so a Canonical republish would otherwise turn an unrelated
    # apply into a bastion rebuild — and, without an EIP, a new public IP that
    # every admin's SSH config has to chase. Re-imaging is now deliberate:
    #   terraform apply -replace='module.estate.module.bastion[0].aws_instance.bastion'
    ignore_changes = [ami]
  }
}

resource "aws_eip" "bastion" {
  count    = var.associate_eip ? 1 : 0
  instance = aws_instance.bastion.id
  domain   = "vpc"

  tags = merge(var.tags, { Name = "${var.name_prefix}-bastion-eip${local.sfx}" })
}
