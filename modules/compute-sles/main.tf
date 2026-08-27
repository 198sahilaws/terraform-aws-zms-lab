locals {
  sfx      = var.suffix == "" ? "" : "-${var.suffix}"
  az_count = length(var.subnet_ids)

  # One instance per role entry, round-robining across AZ subnets: server i lands
  # in subnet_ids[i % az_count]. The lowercase role value becomes the Role tag and
  # therefore the role_<value> Ansible inventory group.
  instances = {
    for idx, role in var.sles_server_roles : tostring(idx + 1) => {
      subnet_index = idx % local.az_count
      role         = role
    }
  }

  # AMI resolution: an explicit ID always wins; otherwise fall back to the
  # newest SUSE-published image matching the name filter.
  ami_id = var.sles_ami_id != "" ? var.sles_ami_id : data.aws_ami.sles[0].id
}

# SLES has no AWS-published SSM public parameter (unlike Amazon Linux and Ubuntu,
# which resolve via /aws/service/...). SUSE publishes AMIs directly, so look up
# the newest matching image by owner + name pattern instead.
#
# The lookup is skipped entirely when var.sles_ami_id is set, so a pinned AMI
# costs no API call and cannot drift.
#
# VERIFY BEFORE FIRST USE: owner account and name pattern vary by SUSE release
# and occasionally by region. Confirm with:
#   aws ec2 describe-images --owners 013907871322 --region <region> \
#     --filters 'Name=name,Values=suse-sles-15-sp7-*' \
#     --query 'reverse(sort_by(Images,&CreationDate))[:5].[Name,ImageId]' --output table
data "aws_ami" "sles" {
  count       = var.sles_ami_id == "" ? 1 : 0
  most_recent = true
  owners      = var.sles_ami_owners

  filter {
    name   = "name"
    values = [var.sles_ami_name_filter]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
  filter {
    name   = "root-device-type"
    values = ["ebs"]
  }
  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

# SLES workloads: all inbound from the VPC, all outbound. Mirrors the
# compute-linux / compute-windows posture — non-VPC inbound is dropped by the
# default deny, and the bastions keep their own admin-CIDR-locked SGs.
resource "aws_security_group" "sles" {
  name        = "${var.name_prefix}-sles-sg${local.sfx}"
  description = "SLES workloads: all inbound from the VPC, all outbound"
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

  tags = merge(var.tags, { Name = "${var.name_prefix}-sles-sg${local.sfx}" })
}

resource "aws_instance" "sles" {
  for_each = local.instances

  ami                    = local.ami_id
  instance_type          = var.instance_type
  subnet_id              = var.subnet_ids[each.value.subnet_index]
  key_name               = var.key_name
  vpc_security_group_ids = [aws_security_group.sles.id]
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
    tags        = merge(var.tags, { Name = "${var.name_prefix}-sles-${each.key}-root${local.sfx}" })
  }

  # First-boot: best-effort SSM agent enable. SUSE images do not always ship the
  # agent, so every form is tried and the whole line is `|| true` — a missing
  # agent must not fail cloud-init and leave the host unconfigured.
  user_data = <<-EOT
    #cloud-config
    runcmd:
      - systemctl enable --now amazon-ssm-agent 2>/dev/null || zypper --non-interactive install -y amazon-ssm-agent 2>/dev/null && systemctl enable --now amazon-ssm-agent 2>/dev/null || true
  EOT

  # OS=linux puts these hosts in the os_linux group (SSH + become settings);
  # Distro=sles selects inventory/group_vars/distro_sles.yml (login user, zypper
  # package set); Role drives which playbooks target the host.
  tags = merge(var.tags, {
    Name   = "${var.name_prefix}-sles-${each.key}${local.sfx}"
    OS     = "linux"
    Distro = "sles"
    Role   = each.value.role
  })
}
