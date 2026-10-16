locals {
  sfx      = var.suffix == "" ? "" : "-${var.suffix}"
  az_count = length(var.subnet_ids)

  # One pool per RHEL major version. A pool with an EMPTY role list is simply not
  # deployed, so an operator can run RHEL 9 only, or 8 + 10, without extra flags.
  pools = {
    rhel8 = {
      major       = "8"
      roles       = var.rhel8_server_roles
      ami_id      = var.rhel8_ami_id
      name_filter = var.rhel8_ami_name_filter
    }
    rhel9 = {
      major       = "9"
      roles       = var.rhel9_server_roles
      ami_id      = var.rhel9_ami_id
      name_filter = var.rhel9_ami_name_filter
    }
    rhel10 = {
      major       = "10"
      roles       = var.rhel10_server_roles
      ami_id      = var.rhel10_ami_id
      name_filter = var.rhel10_ami_name_filter
    }
  }

  # Pools that will actually produce instances.
  active_pools = { for k, v in local.pools : k => v if length(v.roles) > 0 }

  # Pools that need an AMI lookup (active, and no explicit ID pinned).
  lookup_pools = { for k, v in local.active_pools : k => v if v.ami_id == "" }

  # Expand each active pool into one instance per role entry, round-robining the
  # list index across the AZ subnets: server i of a pool lands in
  # subnet_ids[i % az_count]. Keys are "<pool>-<n>", e.g. "rhel9-1".
  pool_maps = [
    for pool, cfg in local.active_pools : {
      for idx, role in cfg.roles : "${pool}-${idx + 1}" => {
        pool         = pool
        major        = cfg.major
        role         = role
        subnet_index = idx % local.az_count
      }
    }
  ]
  # Guard the splat: merge() requires at least one argument, and pool_maps is an
  # EMPTY list when every major-version role list is empty (a reachable state —
  # enable_rhel_compute = true with rhel8/9/10 all unset). Without this guard
  # `merge()` fails at plan time with "Not enough function arguments".
  # Single-version modules (compute-amazonlinux, compute-ubuntu) cannot hit this,
  # because their role list is validated to hold at least one entry.
  instances = length(local.pool_maps) > 0 ? merge(local.pool_maps...) : {}

  # Resolved AMI per pool: explicit ID wins, else the discovered image.
  pool_ami_ids = {
    for k, v in local.active_pools :
    k => v.ami_id != "" ? v.ami_id : data.aws_ami.rhel[k].id
  }
}

# RHEL has no AWS-published SSM public parameter (unlike Amazon Linux and Ubuntu,
# which resolve via /aws/service/...). Red Hat publishes AMIs directly, so look up
# the newest matching image per major version by owner + name pattern.
#
# The lookup is skipped for any pool with an explicit *_ami_id, so a pinned AMI
# costs no API call and cannot drift.
#
# VERIFIED (eu-west-3): owner 309956199498 and all three default name patterns
# match real images, e.g.
#   RHEL-8.10.0_HVM-20260721-x86_64-2225-Hourly2-GP3
#   RHEL-9.6.0_HVM-20260811-x86_64-0-Hourly2-GP3
#   RHEL-10.0.0_HVM-20260812-x86_64-0-Hourly2-GP3
#
# !! most_recent SELECTS BY PUBLISH DATE, NOT BY VERSION NUMBER.
# Red Hat republishes older minor releases, so the newest-by-date image is often
# NOT the highest minor version. Observed in eu-west-3:
#   RHEL-9.6.0  published 2026-08-11   <- most_recent picks THIS
#   RHEL-9.8.0  published 2026-07-28   <- higher minor, published earlier
#   RHEL-10.0.0 published 2026-08-12   <- most_recent picks THIS
#   RHEL-10.2.0 published 2026-07-28   <- higher minor, published earlier
#
# If you need a specific minor, narrow the filter rather than relying on
# most_recent, e.g. rhel9_ami_name_filter = "RHEL-9.8.*_HVM-*-x86_64-*-Hourly2-GP*"
# or pin rhel9_ami_id outright.
#
# Re-check after a RHEL release with:
#   aws ec2 describe-images --owners 309956199498 --region <region> \
#     --filters 'Name=name,Values=RHEL-9.*_HVM-*x86_64*' \
#     --query 'reverse(sort_by(Images,&CreationDate))[:5].[Name,ImageId]' --output table
#
# NOTE ON LICENSING: the default filters target "Hourly2" images, which are
# pay-as-you-go (subscription cost billed through AWS). BYOS/"Access2" images
# require your own Red Hat subscription attached after boot. Choose deliberately.
data "aws_ami" "rhel" {
  for_each = local.lookup_pools

  most_recent = true
  owners      = var.rhel_ami_owners

  filter {
    name   = "name"
    values = [each.value.name_filter]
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

# RHEL workloads: all inbound from the VPC, all outbound. Mirrors the
# compute-amazonlinux / compute-ubuntu / compute-sles / compute-windows posture — non-VPC inbound is
# dropped by the default deny, and the bastions keep their own locked-down SGs.
resource "aws_security_group" "rhel" {
  name        = "${var.name_prefix}-rhel-sg${local.sfx}"
  description = "RHEL workloads: all inbound from the VPC, all outbound"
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

  tags = merge(var.tags, { Name = "${var.name_prefix}-rhel-sg${local.sfx}" })
}

resource "aws_instance" "rhel" {
  for_each = local.instances

  ami                    = local.pool_ami_ids[each.value.pool]
  instance_type          = var.instance_type
  subnet_id              = var.subnet_ids[each.value.subnet_index]
  key_name               = var.key_name
  vpc_security_group_ids = [aws_security_group.rhel.id]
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
    tags        = merge(var.tags, { Name = "${var.name_prefix}-${each.key}-root${local.sfx}" })
  }

  # First-boot: best-effort SSM agent enable. Red Hat AMIs do not ship the agent
  # preinstalled, so install it from the public S3 RPM if missing. The whole line
  # is `|| true` — no agent must not fail cloud-init and leave the host unusable.
  user_data = <<-EOT
    #cloud-config
    runcmd:
      - systemctl enable --now amazon-ssm-agent 2>/dev/null || dnf install -y https://s3.${var.aws_region}.amazonaws.com/amazon-ssm-${var.aws_region}/latest/linux_amd64/amazon-ssm-agent.rpm 2>/dev/null && systemctl enable --now amazon-ssm-agent 2>/dev/null || true
  EOT

  # cloud-init only executes user-data on FIRST boot. Without this flag, editing
  # the block above updates the user_data attribute in place and the running
  # host never re-runs it — the apply looks clean and changes nothing on the box.
  # Replacement is safe: these are stateless lab workloads that Ansible rebuilds.
  user_data_replace_on_change = true

  # OS=linux puts these hosts in os_linux (SSH + become settings).
  # Distro=rhel selects inventory/group_vars/distro_rhel.yml (login user); one
  # group for all majors keeps the playbooks version-agnostic — dnf, httpd,
  # mariadb and samba behave the same across 8/9/10.
  # OSVersion carries the major so a specific release can still be targeted via
  # the osver_<major> inventory group (e.g. --limit 'role_web:&osver_8').
  tags = merge(var.tags, {
    Name      = "${var.name_prefix}-${each.key}${local.sfx}"
    OS        = "linux"
    Distro    = "rhel"
    OSVersion = each.value.major
    Role      = each.value.role
  })

  lifecycle {
    # `ami` is ForceNew, and the pool lookup above uses `most_recent = true`
    # against a filter Red Hat republishes under constantly. Without this, an
    # otherwise unrelated apply proposes destroying and rebuilding every RHEL
    # host the moment a new image lands. Re-imaging is now deliberate:
    #   terraform apply -replace='module.estate.module.rhel[0].aws_instance.rhel["rhel9-1"]'
    # Pinning a specific image instead is still available via the explicit
    # per-pool AMI ID variables.
    ignore_changes = [ami]
  }
}
