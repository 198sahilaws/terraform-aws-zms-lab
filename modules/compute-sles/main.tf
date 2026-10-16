locals {
  sfx      = var.suffix == "" ? "" : "-${var.suffix}"
  az_count = length(var.subnet_ids)

  # One pool per SLES major release. A pool with an EMPTY role list is simply not
  # deployed, so an operator can run SLES 15 only, 16 only, or both side by side.
  #
  # NOTE THE NAMING SCHEMES DIFFER: SLES 15 uses service packs
  # ("suse-sles-15-sp7-..."), SLES 16 uses a point release
  # ("suse-sles-16-0-..."). That is why the name filter is per-pool rather than
  # derived from the major version.
  pools = {
    sles15 = {
      major       = "15"
      roles       = var.sles15_server_roles
      ami_id      = var.sles15_ami_id
      name_filter = var.sles15_ami_name_filter
    }
    sles16 = {
      major       = "16"
      roles       = var.sles16_server_roles
      ami_id      = var.sles16_ami_id
      name_filter = var.sles16_ami_name_filter
    }
  }

  # Pools that will actually produce instances.
  active_pools = { for k, v in local.pools : k => v if length(v.roles) > 0 }

  # Pools that need an AMI lookup (active, and no explicit ID pinned).
  lookup_pools = { for k, v in local.active_pools : k => v if v.ami_id == "" }

  # Expand each active pool into one instance per role entry, round-robining the
  # list index across the AZ subnets: server i of a pool lands in
  # subnet_ids[i % az_count]. Keys are "<pool>-<n>", e.g. "sles16-1".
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
  # EMPTY list when both role lists are empty (reachable: enable_sles_compute =
  # true with sles15/sles16 both unset). Without this guard `merge()` fails at
  # plan time with "Not enough function arguments".
  instances = length(local.pool_maps) > 0 ? merge(local.pool_maps...) : {}

  # Resolved AMI per pool: explicit ID wins, else the discovered image.
  pool_ami_ids = {
    for k, v in local.active_pools :
    k => v.ami_id != "" ? v.ami_id : data.aws_ami.sles[k].id
  }
}

# SLES has no AWS-published SSM public parameter (unlike Amazon Linux and Ubuntu,
# which resolve via /aws/service/...). SUSE publishes AMIs directly, so look up
# the newest matching image per major release by owner + name pattern.
#
# The lookup is skipped for any pool with an explicit *_ami_id, so a pinned AMI
# costs no API call and cannot drift.
#
# VERIFIED (eu-west-3): owner 013907871322 is correct, and SUSE publishes the
# SAME four x86_64 variants for both releases. The default filters select the
# general-purpose image and exclude the rest:
#
#   suse-sles-15-sp7-vYYYYMMDD-hvm-ssd-x86_64             <- SELECTED (PAYG)
#   suse-sles-15-sp7-vYYYYMMDD-ecs-hvm-ssd-x86_64         excluded (ECS-optimised)
#   suse-sles-15-sp7-chost-byos-vYYYYMMDD-hvm-ssd-x86_64  excluded (container host, BYOS)
#   suse-sles-15-sp7-sapcal-vYYYYMMDD-hvm-ssd-x86_64      excluded (SAP appliance)
#
#   suse-sles-16-0-vYYYYMMDD-hvm-ssd-x86_64               <- SELECTED (PAYG)
#   suse-sles-16-0-vYYYYMMDD-ecs-hvm-ssd-x86_64           excluded
#   suse-sles-16-0-chost-byos-vYYYYMMDD-hvm-ssd-x86_64    excluded
#   suse-sles-16-0-sapcal-vYYYYMMDD-hvm-ssd-x86_64        excluded
#
# The '????????' in each filter is load-bearing: it matches the 8-digit date and
# nothing else. A plain '*' would ALSO match the "-ecs-" variant (the wildcard
# spans the extra token), and most_recent would then silently pick whichever was
# published last — a wrong image rather than a loud failure.
#
# Excluding BYOS is functional, not cosmetic: a BYOS image has no package
# repositories until registered with SUSEConnect, so baseline, sles-apache2 and
# sles-mariadb would all fail on an unregistered host.
#
# Re-enumerate the variants after a new release with:
#   aws ec2 describe-images --owners 013907871322 --region <region> \
#     --filters 'Name=name,Values=suse-sles-16-*x86_64' \
#     --query 'Images[].Name' --output text | tr '\t' '\n' \
#     | sed -E 's/-v[0-9]{8}-/-vDATE-/' | sort -u
data "aws_ami" "sles" {
  for_each = local.lookup_pools

  most_recent = true
  owners      = var.sles_ami_owners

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

# SLES workloads: all inbound from the VPC, all outbound. Mirrors the
# compute-amazonlinux / compute-ubuntu / compute-rhel / compute-windows posture — non-VPC inbound is
# dropped by the default deny, and the bastions keep their own locked-down SGs.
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

  ami                    = local.pool_ami_ids[each.value.pool]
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
    tags        = merge(var.tags, { Name = "${var.name_prefix}-${each.key}-root${local.sfx}" })
  }

  # First-boot: best-effort SSM agent enable. SUSE images do not always ship the
  # agent, so every form is tried and the whole line ends `|| true` — a missing
  # agent must not fail cloud-init and leave the host unconfigured.
  user_data = <<-EOT
    #cloud-config
    runcmd:
      - systemctl enable --now amazon-ssm-agent 2>/dev/null || zypper --non-interactive install -y amazon-ssm-agent 2>/dev/null && systemctl enable --now amazon-ssm-agent 2>/dev/null || true
  EOT

  # cloud-init only executes user-data on FIRST boot. Without this flag, editing
  # the block above updates the user_data attribute in place and the running
  # host never re-runs it — the apply looks clean and changes nothing on the box.
  # Replacement is safe: these are stateless lab workloads that Ansible rebuilds.
  user_data_replace_on_change = true

  # OS=linux puts these hosts in os_linux (SSH + become settings).
  # Distro=sles selects inventory/group_vars/distro_sles.yml — ONE group for both
  # releases, because zypper / apache2 / mariadb / samba behave the same on 15
  # and 16.
  # OSVersion carries the major release so a specific one can still be targeted
  # via the osver_<major> inventory group (e.g. --limit 'role_web:&osver_16').
  tags = merge(var.tags, {
    Name      = "${var.name_prefix}-${each.key}${local.sfx}"
    OS        = "linux"
    Distro    = "sles"
    OSVersion = each.value.major
    Role      = each.value.role
  })

  lifecycle {
    # `ami` is ForceNew, and the pool lookup above uses `most_recent = true`, so
    # a new SUSE publish turns an unrelated apply into a rebuild of every SLES
    # host. Re-imaging is now deliberate:
    #   terraform apply -replace='module.estate.module.sles[0].aws_instance.sles["sles15-1"]'
    # Pinning a specific image instead is still available via the explicit
    # per-pool AMI ID variables.
    ignore_changes = [ami]
  }
}
