locals {
  sfx      = var.suffix == "" ? "" : "-${var.suffix}"
  az_count = length(var.subnet_ids)

  # One instance per role entry, round-robining across AZ subnets: server i lands
  # in subnet_ids[i % az_count]. The lowercase role value becomes the Role tag and
  # therefore the role_<value> Ansible inventory group.
  instances = {
    for idx, role in var.ubuntu_server_roles : tostring(idx + 1) => {
      subnet_index = idx % local.az_count
      role         = role
    }
  }

  # Instance and root-volume names. The default branch reproduces the historic
  # "{prefix}-ubuntu-{index}{sfx}" / "{prefix}-ubuntu-{index}-root{sfx}" forms
  # character for character — including the suffix sitting AFTER "-root" — so
  # turning name_by_role off leaves adds / web-app / custom with no plan diff.
  instance_names = {
    for k, v in local.instances : k => var.name_by_role ? "${var.name_prefix}-${v.role}${local.sfx}" : "${var.name_prefix}-ubuntu-${k}${local.sfx}"
  }
  root_volume_names = {
    for k, v in local.instances : k => var.name_by_role ? "${var.name_prefix}-${v.role}-root${local.sfx}" : "${var.name_prefix}-ubuntu-${k}-root${local.sfx}"
  }

  # vpc_cidr is the primary trust boundary; trusted_cidrs widens it without
  # widening the VPC. With trusted_cidrs empty this is exactly [var.vpc_cidr].
  ingress_cidrs = distinct(concat([var.vpc_cidr], var.trusted_cidrs))
}

# Canonical publishes the Ubuntu AMI through an AWS SSM public parameter, so the
# ID resolves correctly in any region with no owner/name lookup and no pinning.
# This is why this module has no *_ami_id / *_ami_owners variables, unlike
# compute-sles and compute-rhel.
data "aws_ssm_parameter" "ami" {
  name = var.ami_ssm_parameter
}

# Ubuntu workloads: all inbound from the trusted range(s), all outbound. Mirrors
# the other compute modules — anything outside them is dropped by the default
# deny, and the bastions keep their own admin-CIDR-locked SGs.
#
# The trusted range defaults to the whole VPC, which is a lab convenience rather
# than a security posture. It is ALSO the only place var.vpc_cidr is read, which
# is what makes per-environment ring fencing possible without forking this
# module: pass one ring's supernet as vpc_cidr and the shared admin subnets as
# trusted_cidrs, and the ring stops accepting traffic from its peers.
resource "aws_security_group" "ubuntu" {
  name        = "${var.name_prefix}-ubuntu-sg${local.sfx}"
  description = "Ubuntu workloads: all inbound from the trusted CIDRs, all outbound"
  vpc_id      = var.vpc_id

  ingress {
    description = "All inbound from the trusted CIDRs (VPC range plus any extras)"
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

  tags = merge(var.tags, { Name = "${var.name_prefix}-ubuntu-sg${local.sfx}" })
}

resource "aws_instance" "ubuntu" {
  for_each = local.instances

  # Duplicate roles are harmless under the default naming (the index keeps names
  # apart) but would give two hosts the same Name tag under name_by_role. This is
  # a precondition rather than a variable validation because cross-variable
  # validation needs Terraform 1.9 and this repo targets >= 1.5.
  lifecycle {
    precondition {
      condition     = !var.name_by_role || length(distinct(var.ubuntu_server_roles)) == length(var.ubuntu_server_roles)
      error_message = "name_by_role = true requires every entry in ubuntu_server_roles to be unique; two hosts would otherwise share a Name tag."
    }

    # `ami` comes from an SSM public parameter that is re-read on every plan and
    # is ForceNew. Without this, the day Canonical republishes "latest" an
    # otherwise unrelated apply proposes destroying and rebuilding every Ubuntu
    # host — including the three-tier Service Desk. Re-imaging is now deliberate:
    #   terraform apply -replace='module.estate.module.ubuntu[0].aws_instance.ubuntu["web"]'
    ignore_changes = [ami]
  }

  ami                    = data.aws_ssm_parameter.ami.value
  instance_type          = var.instance_type
  subnet_id              = var.subnet_ids[each.value.subnet_index]
  key_name               = var.key_name
  vpc_security_group_ids = [aws_security_group.ubuntu.id]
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
    tags        = merge(var.tags, { Name = local.root_volume_names[each.key] })
  }

  # On Ubuntu the SSM agent is delivered as a SNAP, so the unit is named
  # snap.amazon-ssm-agent.amazon-ssm-agent.service rather than amazon-ssm-agent.
  # The plain name is tried first for images that ship the deb instead.
  user_data = <<-EOT
    #cloud-config
    runcmd:
      - systemctl enable --now snap.amazon-ssm-agent.amazon-ssm-agent.service 2>/dev/null || systemctl enable --now amazon-ssm-agent 2>/dev/null || true
  EOT

  # cloud-init only executes user-data on FIRST boot. Without this flag, editing
  # the block above updates the user_data attribute in place and the running
  # host never re-runs it — the apply looks clean and changes nothing on the box.
  # Replacement is safe: these are stateless lab workloads that Ansible rebuilds.
  user_data_replace_on_change = true

  # OS=linux puts these hosts in os_linux (SSH + become settings).
  # Distro=ubuntu selects inventory/group_vars/distro_ubuntu.yml (login user
  # ubuntu, apt package handling). Role drives which playbooks target the host.
  tags = merge(var.tags, {
    Name   = local.instance_names[each.key]
    OS     = "linux"
    Distro = "ubuntu"
    Role   = each.value.role
  })
}
