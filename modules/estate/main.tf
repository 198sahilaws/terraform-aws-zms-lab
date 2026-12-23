#############################
# Random stack suffix (appended to every resource name for uniqueness)
#############################

resource "random_string" "suffix" {
  length  = var.random_suffix_length
  lower   = true
  upper   = false
  numeric = true
  special = false

  # Cross-variable host-key rules (a variable validation can only see its own
  # variable on Terraform < 1.9). Checked here because this resource depends on
  # nothing, so the rules fail the plan before anything else is evaluated.
  lifecycle {
    precondition {
      condition     = length(setintersection(keys(var.linux_hosts), keys(var.windows_hosts))) == 0
      error_message = "linux_hosts and windows_hosts share keys (${join(", ", setintersection(keys(var.linux_hosts), keys(var.windows_hosts)))}). Every host key is also its DNS record and Name, so keys must be unique across both maps."
    }
    precondition {
      condition     = alltrue([for h in values(var.linux_hosts) : h.subnet == null || contains(local.subnet_names, coalesce(h.subnet, "-"))])
      error_message = "linux_hosts subnet must be one of: ${join(", ", local.subnet_names)} (the tiers plus extra_subnets)."
    }
    precondition {
      condition     = contains(local.subnet_names, var.windows_subnet) && contains(local.subnet_names, var.control_subnet)
      error_message = "windows_subnet (${var.windows_subnet}) and control_subnet (${var.control_subnet}) must each be one of: ${join(", ", local.subnet_names)}."
    }
    precondition {
      condition     = length(setintersection(concat(keys(var.linux_hosts), keys(var.windows_hosts)), ["bastion", "winbastion", "ansible-control", "repo"])) == 0
      error_message = "Host keys bastion, winbastion, ansible-control and repo are reserved for the estate's own DNS records."
    }
    # Low item #28. Without this, an empty or weak windows_admin_password only
    # surfaced inside the Windows first-boot script, after the instances were
    # built: New-LocalUser refused it, no account existed, and Ansible's WinRM
    # login failed with a misleading NTLM error. The rule is Windows' default
    # complexity policy (which AD also applies when the forest root promotes
    # the account): at least 8 characters, 3 of the 4 character classes, and
    # not containing the user name.
    precondition {
      condition = (length(var.windows_hosts) == 0 && !var.enable_windows_bastion) || (
        length(var.windows_admin_password) >= 8 &&
        length([for re in ["[a-z]", "[A-Z]", "[0-9]", "[^a-zA-Z0-9]"] : re if can(regex(re, var.windows_admin_password))]) >= 3 &&
        !strcontains(lower(var.windows_admin_password), lower(var.windows_admin_username))
      )
      error_message = "windows_admin_password must be at least 8 characters, use 3 of lowercase / uppercase / digit / symbol, and not contain windows_admin_username (Windows' default password policy). It is required whenever the estate has Windows hosts or the Windows bastion; set it in secrets.auto.tfvars."
    }
  }
}

locals {
  # 5-7 char lowercase alphanumeric string, e.g. "a3f9k2". Appended to the end
  # of every resource name: {prefix}-{environment}-{component}-{suffix}.
  stack_suffix = random_string.suffix.result
}

#############################
# Optional dedicated KMS key for EBS encryption
#############################

resource "aws_kms_key" "ebs" {
  count = var.create_kms_key ? 1 : 0

  description             = "${var.base_name} EBS volume encryption"
  enable_key_rotation     = true
  deletion_window_in_days = 7

  tags = merge(var.tags, { Name = "${var.base_name}-ebs-kms-${local.stack_suffix}" })
}

resource "aws_kms_alias" "ebs" {
  count = var.create_kms_key ? 1 : 0

  name          = "alias/${var.base_name}-ebs-${local.stack_suffix}"
  target_key_id = aws_kms_key.ebs[0].key_id
}

locals {
  ebs_kms_key_id = var.create_kms_key ? aws_kms_key.ebs[0].arn : var.kms_key_id

  # Private-DNS records for the control node (and a stable repo alias).
  ansible_dns_records = var.enable_ansible_control ? {
    "ansible-control" = module.ansible_control[0].private_ip
    "repo"            = module.ansible_control[0].private_ip
  } : {}
}

#############################
# Network
#############################

module "network" {
  source = "../network"

  name_prefix              = var.base_name
  suffix                   = local.stack_suffix
  tags                     = var.tags
  aws_region               = var.aws_region
  vpc_cidr                 = var.vpc_cidr
  availability_zones       = var.availability_zones
  public_subnet_cidrs      = var.public_subnet_cidrs
  private_app_subnet_cidrs = var.private_app_subnet_cidrs
  private_eks_subnet_cidrs = var.private_eks_subnet_cidrs
  management_subnet_cidrs  = var.management_subnet_cidrs
  extra_subnets            = var.extra_subnets
  map_public_ip_on_launch  = var.map_public_ip_on_launch
  enable_nat_gateway       = var.enable_nat_gateway
  single_nat_gateway       = var.single_nat_gateway

  # Endpoints wait for the fixed DC addresses to be reserved (see the gate in
  # modules/network). Resource-level graph, so no module-level cycle.
  interface_endpoint_prerequisites = [for r in aws_ec2_subnet_cidr_reservation.dc : r.id]
}

#############################
# SSH key pair (bastion + all Linux hosts)
#############################

module "keypair" {
  source = "../keypair"

  name_prefix      = var.base_name
  suffix           = local.stack_suffix
  key_name         = var.key_pair_name
  tags             = var.tags
  store_in_ssm     = var.store_private_key_in_ssm
  private_key_path = var.private_key_path
}

#############################
# Instance IAM profile (SSM core for keyless Session Manager access; software
# is managed out-of-band by Ansible)
#############################

module "deployment" {
  source = "../deployment"

  name_prefix     = var.base_name
  suffix          = local.stack_suffix
  tags            = var.tags
  artifact_bucket = var.artifact_bucket
}

#############################
# Windows admin password, kept out of user-data (decision D5)
#############################

# A secret holding ONLY the Windows admin password, and an instance role for
# the Windows hosts that may read it. Their first-boot scripts fetch it; the
# password is no longer in any user-data. Created only when the estate has a
# Windows workload or the Windows bastion.
module "windows_credential" {
  source = "../windows-credential"
  count  = length(var.windows_hosts) > 0 || var.enable_windows_bastion ? 1 : 0

  name_prefix     = var.base_name
  suffix          = local.stack_suffix
  tags            = var.tags
  admin_password  = var.windows_admin_password
  artifact_bucket = var.artifact_bucket
}

#############################
# Secrets (Ansible SSH private key + WinRM credential)
#############################

module "secrets" {
  source = "../secrets"
  count  = var.enable_ansible_control ? 1 : 0

  name_prefix             = var.base_name
  suffix                  = local.stack_suffix
  tags                    = var.tags
  ssh_private_key         = module.keypair.private_key_pem
  winrm_username          = var.windows_admin_username
  winrm_password          = var.windows_admin_password
  dsrm_password           = var.dsrm_password
  domain_join_username    = var.domain_join_username
  domain_join_password    = var.domain_join_password
  mysql_root_password     = var.mysql_root_password
  servicedesk_db_password = var.servicedesk_db_password
  samba_password          = var.samba_password
  set_secret              = var.populate_ansible_secret
}

#############################
# Ansible control node (private; reached via bastion / Session Manager)
#############################

module "ansible_control" {
  source = "../ansible-control"
  count  = var.enable_ansible_control ? 1 : 0

  # Secrets Manager containers (SSH key + WinRM credential) must exist before the
  # control node is built — Terraform injects their names into the node's user-data.
  depends_on = [module.secrets]

  name_prefix         = var.base_name
  suffix              = local.stack_suffix
  tags                = var.tags
  vpc_id              = module.network.vpc_id
  vpc_cidr            = module.network.vpc_cidr
  subnet_id           = local.tier_subnet_ids[local.control_tier][0]
  key_name            = module.keypair.key_name
  instance_type       = var.ansible_control_instance_type
  kms_key_id          = local.ebs_kms_key_id
  aws_region          = var.aws_region
  secret_arn          = module.secrets[0].secret_arn
  secret_name         = module.secrets[0].secret_name
  control_repo_url    = var.control_repo_url
  control_repo_branch = var.control_repo_branch
  reconverge_minutes  = var.reconverge_minutes

  # Estate scope for the dynamic inventory. The Environment tag is what
  # separates two deployments sharing one account and region.
  estate_tag = try(var.tags["Environment"], "")
}

#############################
# Bastion (single SSH entry point)
#############################

module "bastion" {
  source = "../bastion"
  count  = var.enable_linux_bastion ? 1 : 0

  name_prefix           = var.base_name
  suffix                = local.stack_suffix
  tags                  = var.tags
  vpc_id                = module.network.vpc_id
  subnet_id             = module.network.public_subnet_ids[0]
  key_name              = module.keypair.key_name
  instance_type         = var.bastion_instance_type
  bastion_allowed_cidrs = var.bastion_allowed_cidrs
  iam_instance_profile  = module.deployment.instance_profile_name
  kms_key_id            = local.ebs_kms_key_id

  # Flow tests: the control node SSHes to the bastion to originate F5/F6.
  ssh_source_security_group_ids = var.enable_ansible_control ? [module.ansible_control[0].security_group_id] : []
}

# Optional Windows Server jump host for RDP into the Windows estate. Additive and
# independent of the Linux bastion; tagged OS=bastion so no configuration play
# targets it (the flow tests reach it through group os_bastion).
module "bastion_windows" {
  source = "../bastion-windows"
  count  = var.enable_windows_bastion ? 1 : 0

  name_prefix           = var.base_name
  suffix                = local.stack_suffix
  tags                  = var.tags
  vpc_id                = module.network.vpc_id
  subnet_id             = module.network.public_subnet_ids[0]
  instance_type         = var.windows_bastion_instance_type
  ami_ssm_parameter     = var.windows_ami_ssm_parameter
  bastion_allowed_cidrs = var.bastion_allowed_cidrs
  admin_username        = var.windows_admin_username
  admin_secret_id       = module.windows_credential[0].secret_arn
  aws_region            = var.aws_region
  iam_instance_profile  = module.windows_credential[0].instance_profile_name
  kms_key_id            = local.ebs_kms_key_id

  # Flow tests: WinRM from the control node, so flow-bastion.yml can run
  # F5/F6 from this host (Azure lab: bootstrap_winrm, default true).
  bootstrap_winrm                 = var.windows_bastion_winrm
  winrm_source_security_group_ids = var.enable_ansible_control ? [module.ansible_control[0].security_group_id] : []
}

# Bastion-derived values, resolved once so consumers tolerate a disabled bastion.
locals {
  linux_bastion_private_ip  = var.enable_linux_bastion ? module.bastion[0].private_ip : null
  linux_bastion_public_ip   = var.enable_linux_bastion ? module.bastion[0].public_ip : null
  linux_bastion_public_dns  = var.enable_linux_bastion ? module.bastion[0].public_dns : null
  linux_bastion_instance_id = var.enable_linux_bastion ? module.bastion[0].instance_id : null
  # The Windows bastion needs SSH (22) into the Linux hosts + control node.
}

#############################
# Host placement (linux_hosts / windows_hosts -> subnet, IP, module)
#############################

locals {
  az_n = length(module.network.availability_zones)

  # Subnet tiers by the names the Azure lab uses, plus extra_subnets. Each list
  # has one subnet per AZ, except management (one subnet, first AZ).
  tier_subnet_ids = merge({
    "public"      = module.network.public_subnet_ids
    "private-app" = module.network.private_app_subnet_ids
    "private-k8s" = module.network.private_eks_subnet_ids
    "management"  = module.network.management_subnet_ids
  }, module.network.extra_subnet_ids)
  tier_subnet_cidrs = merge({
    "public"      = module.network.public_subnet_cidrs
    "private-app" = module.network.private_app_subnet_cidrs
    "private-k8s" = module.network.private_eks_subnet_cidrs
    "management"  = module.network.management_subnet_cidrs
  }, module.network.extra_subnet_cidrs)

  # Names a host, windows_subnet or control_subnet may use. Known at plan time
  # (from the inputs, not from the network module), so the preconditions on
  # random_string.suffix can check them before anything is evaluated. An
  # unknown name falls back to the default tier below only so the expressions
  # stay valid while those preconditions fail the plan.
  subnet_names   = concat(["public", "private-app", "private-k8s", "management"], keys(var.extra_subnets))
  windows_tier   = contains(local.subnet_names, var.windows_subnet) ? var.windows_subnet : "private-app"
  control_tier   = contains(local.subnet_names, var.control_subnet) ? var.control_subnet : "management"
  single_subnets = ["management"]

  # Placement depends only on the host itself, never on the other hosts: an
  # explicit zone ("1".."n"), or else a stable hash of the key. So adding or
  # removing a host can never move another one to a different subnet (the old
  # list layout round-robined by position, which did exactly that).
  # Both are KNOWN AT PLAN TIME, so they can key the reservations below. A zone
  # beyond the estate's AZ count is clamped here only so the expression stays
  # valid; the precondition on local_file.connection_details fails the plan.
  linux_place = {
    for k, h in var.linux_hosts : k => {
      tier = contains(local.subnet_names, coalesce(h.subnet, "private-app")) ? coalesce(h.subnet, "private-app") : "private-app"
      az   = h.zone != null ? min(tonumber(h.zone), local.az_n) - 1 : parseint(substr(md5(k), 0, 6), 16) % local.az_n
    }
  }
  windows_place = {
    for k, h in var.windows_hosts : k => {
      tier = local.windows_tier
      az   = h.zone != null ? min(tonumber(h.zone), local.az_n) - 1 : parseint(substr(md5(k), 0, 6), 16) % local.az_n
    }
  }
  # Index into the tier's subnet list: management has a single subnet.
  linux_subnet_index   = { for k, p in local.linux_place : k => contains(local.single_subnets, p.tier) ? 0 : p.az }
  windows_subnet_index = { for k, p in local.windows_place : k => contains(local.single_subnets, p.tier) ? 0 : p.az }

  # Domain controllers always get a fixed IP (Microsoft's guidance, and the
  # Azure lab's design): the host's own private_ip, or host number
  # dc_ip_host_numbers[role] (.10 / .11 / .12) in its subnet. A replaced DC
  # (every new Windows AMI replaces it) comes back on the same address, so the
  # members' DNS setting stays valid.
  dc_roles = ["dc", "adc", "rodc"]
  windows_private_ip = {
    for k, h in var.windows_hosts : k => (
      contains(local.dc_roles, h.role) && h.private_ip == null
      ? cidrhost(local.tier_subnet_cidrs[local.windows_tier][local.windows_subnet_index[k]], var.dc_ip_host_numbers[h.role])
      : h.private_ip
    )
  }

  # One explicit subnet CIDR reservation per /29 that holds a default DC
  # address (.8-.15 with the default host numbers). AWS never auto-assigns an
  # address from an explicit reservation, so no other instance can take .10
  # first and make the DC's launch fail with "address in use". Hosts that set
  # their own private_ip get no reservation: pick an address inside one, or
  # accept that AWS may already have handed it out.
  dc_reservations = {
    for r in distinct([
      for k, h in var.windows_hosts : {
        az    = local.windows_subnet_index[k]
        block = floor(var.dc_ip_host_numbers[h.role] / 8)
      } if contains(local.dc_roles, h.role) && h.private_ip == null
    ]) : "${local.windows_tier}-${r.az}-${r.block}" => r
  }

  # Every compute module reads its subnet IDs through this map. Referencing
  # the reservations here makes each instance wait for them, so on a fresh
  # build no instance can grab a reserved address before the reservation
  # exists. The value is the same subnet ID either way (and known at plan), so
  # this adds ordering, not changes. (depends_on on the module calls would
  # also order them, but it defers the modules' AMI data sources to apply time
  # and would plan a replacement of every instance on every run.)
  placed_subnet_ids = {
    for tier, ids in local.tier_subnet_ids :
    tier => [for id in ids : length(aws_ec2_subnet_cidr_reservation.dc) >= 0 ? id : id]
  }

  # Per-distro host maps, in the shape each compute module expects.
  linux_resolved = {
    for k, h in var.linux_hosts : k => {
      distro        = h.distro
      role          = h.role
      subnet_id     = local.placed_subnet_ids[local.linux_place[k].tier][local.linux_subnet_index[k]]
      instance_type = h.size
      private_ip    = h.private_ip
      os_version    = h.os_version
      tags          = h.tags
    }
  }
  amazon_hosts = {
    for k, h in local.linux_resolved : k => {
      role = h.role, subnet_id = h.subnet_id, instance_type = h.instance_type, private_ip = h.private_ip, tags = h.tags
    } if h.distro == "amazon"
  }
  ubuntu_hosts = {
    for k, h in local.linux_resolved : k => {
      role = h.role, subnet_id = h.subnet_id, instance_type = h.instance_type, private_ip = h.private_ip, tags = h.tags
    } if h.distro == "ubuntu"
  }
  rhel_hosts = {
    for k, h in local.linux_resolved : k => {
      role = h.role, subnet_id = h.subnet_id, os_version = h.os_version, instance_type = h.instance_type, private_ip = h.private_ip, tags = h.tags
    } if h.distro == "rhel"
  }
  sles_hosts = {
    for k, h in local.linux_resolved : k => {
      role = h.role, subnet_id = h.subnet_id, os_version = h.os_version, instance_type = h.instance_type, private_ip = h.private_ip, tags = h.tags
    } if h.distro == "sles"
  }
  windows_resolved = {
    for k, h in var.windows_hosts : k => {
      role          = h.role
      subnet_id     = local.placed_subnet_ids[local.windows_tier][local.windows_subnet_index[k]]
      instance_type = h.size
      private_ip    = local.windows_private_ip[k]
      tags          = h.tags
    }
  }

  # A compute module exists only when some host uses it (Azure has no
  # enable_* switches either; an empty map is "off").
  enable_amazon  = length(local.amazon_hosts) > 0
  enable_ubuntu  = length(local.ubuntu_hosts) > 0
  enable_rhel    = length(local.rhel_hosts) > 0
  enable_sles    = length(local.sles_hosts) > 0
  enable_windows = length(local.windows_resolved) > 0
}

resource "aws_ec2_subnet_cidr_reservation" "dc" {
  for_each = local.dc_reservations

  subnet_id        = local.tier_subnet_ids[local.windows_tier][each.value.az]
  cidr_block       = cidrsubnet(local.tier_subnet_cidrs[local.windows_tier][each.value.az], 29 - tonumber(split("/", local.tier_subnet_cidrs[local.windows_tier][each.value.az])[1]), each.value.block)
  reservation_type = "explicit"
  description      = "${var.base_name}-${local.stack_suffix}: fixed domain-controller addresses (dc_ip_host_numbers)"
}

#############################
# Linux compute (private)
#############################

# Amazon Linux and Ubuntu are separate modules (rather than two pools of a shared
# compute-linux module) so each owns its own security group, AMI parameter and
# first-boot handling — the SSM agent is a plain systemd unit on Amazon Linux but
# a snap on Ubuntu, which the shared module had to paper over. This also matches
# compute-sles / compute-rhel, so every distro follows one shape. The Azure lab
# has one compute-linux module; the INPUT (linux_hosts with a distro field) is
# the same in both labs, and this estate routes each host by distro.
module "compute_amazonlinux" {
  source = "../compute-amazonlinux"
  count  = local.enable_amazon ? 1 : 0

  name_prefix          = var.base_name
  suffix               = local.stack_suffix
  tags                 = var.tags
  vpc_id               = module.network.vpc_id
  vpc_cidr             = module.network.vpc_cidr
  key_name             = module.keypair.key_name
  iam_instance_profile = module.deployment.instance_profile_name
  kms_key_id           = local.ebs_kms_key_id
  instance_type        = var.amazon_linux_instance_type
  hosts                = local.amazon_hosts
  ami_ssm_parameter    = var.amazon_linux_ami_ssm_parameter
}

module "compute_ubuntu" {
  source = "../compute-ubuntu"
  count  = local.enable_ubuntu ? 1 : 0

  name_prefix          = var.base_name
  suffix               = local.stack_suffix
  tags                 = var.tags
  vpc_id               = module.network.vpc_id
  vpc_cidr             = module.network.vpc_cidr
  key_name             = module.keypair.key_name
  iam_instance_profile = module.deployment.instance_profile_name
  kms_key_id           = local.ebs_kms_key_id
  instance_type        = var.ubuntu_instance_type
  hosts                = local.ubuntu_hosts
  ami_ssm_parameter    = var.ubuntu_ami_ssm_parameter
}

#############################
# SLES compute (private)
#############################

# Its own module, like every other distro: SLES resolves its AMI
# by owner/name lookup instead of an SSM public parameter. It still
# tags OS=linux, so its instances join os_linux and inherit the shared SSH/become
# connection settings; Distro=sles selects the zypper-specific group_vars.
module "compute_sles" {
  source = "../compute-sles"
  count  = local.enable_sles ? 1 : 0

  name_prefix          = var.base_name
  suffix               = local.stack_suffix
  tags                 = var.tags
  vpc_id               = module.network.vpc_id
  vpc_cidr             = module.network.vpc_cidr
  key_name             = module.keypair.key_name
  iam_instance_profile = module.deployment.instance_profile_name
  kms_key_id           = local.ebs_kms_key_id
  instance_type        = var.sles_instance_type
  hosts                = local.sles_hosts
  sles_ami_owners      = var.sles_ami_owners
  sles15_ami_id        = var.sles15_ami_id
  sles16_ami_id        = var.sles16_ami_id

  sles15_ami_name_filter = var.sles15_ami_name_filter
  sles16_ami_name_filter = var.sles16_ami_name_filter
}

#############################
# RHEL compute (private; 8 / 9 / 10 side by side)
#############################

# Separate module for the same reasons as compute-sles: RHEL resolves its AMIs by
# owner/name lookup rather than an SSM public parameter.
# Instances tag OS=linux so they join os_linux and inherit the shared SSH/become
# settings; Distro=rhel selects one group_vars file for all majors.
module "compute_rhel" {
  source = "../compute-rhel"
  count  = local.enable_rhel ? 1 : 0

  name_prefix          = var.base_name
  suffix               = local.stack_suffix
  tags                 = var.tags
  vpc_id               = module.network.vpc_id
  vpc_cidr             = module.network.vpc_cidr
  key_name             = module.keypair.key_name
  iam_instance_profile = module.deployment.instance_profile_name
  kms_key_id           = local.ebs_kms_key_id
  aws_region           = var.aws_region
  instance_type        = var.rhel_instance_type
  hosts                = local.rhel_hosts

  rhel_ami_owners        = var.rhel_ami_owners
  rhel8_ami_id           = var.rhel8_ami_id
  rhel9_ami_id           = var.rhel9_ami_id
  rhel10_ami_id          = var.rhel10_ami_id
  rhel8_ami_name_filter  = var.rhel8_ami_name_filter
  rhel9_ami_name_filter  = var.rhel9_ami_name_filter
  rhel10_ami_name_filter = var.rhel10_ami_name_filter
}

locals {
  # Guarded accessors for the count-gated compute modules. Every consumer (DNS,
  # connection-details, outputs) reads THESE, never module.compute_x.* directly —
  # a count-gated module is a list, so an unguarded reference breaks the moment
  # no host uses it.
  amazon_dns_records      = local.enable_amazon ? module.compute_amazonlinux[0].dns_records : {}
  amazon_instances_detail = local.enable_amazon ? module.compute_amazonlinux[0].instances_detail : {}
  amazon_instance_ids     = local.enable_amazon ? module.compute_amazonlinux[0].instance_ids : {}
  amazon_private_ips      = local.enable_amazon ? module.compute_amazonlinux[0].private_ips : {}
  amazon_public_ips       = local.enable_amazon ? module.compute_amazonlinux[0].public_ips : {}

  ubuntu_dns_records      = local.enable_ubuntu ? module.compute_ubuntu[0].dns_records : {}
  ubuntu_instances_detail = local.enable_ubuntu ? module.compute_ubuntu[0].instances_detail : {}
  ubuntu_instance_ids     = local.enable_ubuntu ? module.compute_ubuntu[0].instance_ids : {}
  ubuntu_private_ips      = local.enable_ubuntu ? module.compute_ubuntu[0].private_ips : {}
  ubuntu_public_ips       = local.enable_ubuntu ? module.compute_ubuntu[0].public_ips : {}

  windows_dns_records      = local.enable_windows ? module.compute_windows[0].dns_records : {}
  windows_instances_detail = local.enable_windows ? module.compute_windows[0].instances_detail : {}
  windows_instance_ids     = local.enable_windows ? module.compute_windows[0].instance_ids : {}
  windows_private_ips      = local.enable_windows ? module.compute_windows[0].private_ips : {}
  windows_public_ips       = local.enable_windows ? module.compute_windows[0].public_ips : {}

  sles_dns_records      = local.enable_sles ? module.compute_sles[0].dns_records : {}
  sles_instances_detail = local.enable_sles ? module.compute_sles[0].instances_detail : {}
  rhel_dns_records      = local.enable_rhel ? module.compute_rhel[0].dns_records : {}
  rhel_instances_detail = local.enable_rhel ? module.compute_rhel[0].instances_detail : {}

  # The forest root's fixed address (null without a dc host).
  dc_private_ip = one([for k, h in var.windows_hosts : local.windows_private_ip[k] if h.role == "dc"])
}

#############################
# Windows compute (private)
#############################

module "compute_windows" {
  source = "../compute-windows"
  count  = local.enable_windows ? 1 : 0

  name_prefix               = var.base_name
  suffix                    = local.stack_suffix
  tags                      = var.tags
  vpc_id                    = module.network.vpc_id
  vpc_cidr                  = module.network.vpc_cidr
  iam_instance_profile      = module.windows_credential[0].instance_profile_name
  kms_key_id                = local.ebs_kms_key_id
  instance_type             = var.windows_instance_type
  hosts                     = local.windows_resolved
  windows_ami_ssm_parameter = var.windows_ami_ssm_parameter
  windows_admin_username    = var.windows_admin_username
  admin_secret_id           = module.windows_credential[0].secret_arn
  aws_region                = var.aws_region

  ad_domain_name  = var.publish_ad_domain ? var.ad_domain_name : ""
  ad_netbios_name = var.publish_ad_domain ? var.ad_netbios_name : ""
}

#############################
# DNS (private zone + dynamic A records for every instance)
#############################

module "dns" {
  source = "../dns"

  name_prefix   = var.base_name
  suffix        = local.stack_suffix
  tags          = var.tags
  vpc_id        = module.network.vpc_id
  zone_name     = var.private_dns_zone_name
  force_destroy = var.private_dns_force_destroy

  # Merge bastion + all Linux + all Windows hosts. Adding an instance to the
  # compute maps auto-registers a record here.
  instance_records = merge(
    var.enable_linux_bastion ? { "bastion" = local.linux_bastion_private_ip } : {},
    var.enable_windows_bastion ? { "winbastion" = module.bastion_windows[0].private_ip } : {},
    local.amazon_dns_records,
    local.ubuntu_dns_records,
    local.sles_dns_records,
    local.rhel_dns_records,
    local.windows_dns_records,
    local.ansible_dns_records,
  )
}

#############################
# Connection details file (written on apply)
#############################

locals {
  # Linux-family hosts: bastion + (optional) control node + every Linux distro.
  #
  # EVERY entry must carry the SAME attribute set — concat() requires a uniform
  # object type. The infrastructure hosts (bastion, control node) have no Distro
  # or Role tag, so they get synthetic values, and no AZ output exists for them,
  # so az is "" and the template renders it as "-".
  conn_linux_hosts = concat(
    var.enable_linux_bastion ? [{
      name        = "${var.base_name}-bastion-${local.stack_suffix}"
      tags        = merge(var.tags, { Name = "${var.base_name}-bastion-${local.stack_suffix}", Role = "bastion" })
      instance_id = local.linux_bastion_instance_id
      subnet_id   = module.network.public_subnet_ids[0]
      az          = ""
      private_ip  = local.linux_bastion_private_ip
      public_ip   = local.linux_bastion_public_ip
      username    = "ubuntu"
      distro      = "ubuntu"
      role        = "bastion"
    }] : [],
    var.enable_ansible_control ? [{
      name        = "${var.base_name}-ansible-control-${local.stack_suffix}"
      tags        = merge(var.tags, { Name = "${var.base_name}-ansible-control-${local.stack_suffix}", Role = "ansible-control" })
      instance_id = module.ansible_control[0].instance_id
      subnet_id   = local.tier_subnet_ids[local.control_tier][0]
      az          = ""
      private_ip  = module.ansible_control[0].private_ip
      public_ip   = ""
      username    = "ubuntu"
      distro      = "ubuntu"
      role        = "ansible-control"
    }] : [],
    [for k, d in local.amazon_instances_detail : {
      name        = d.name
      tags        = d.tags
      instance_id = d.instance_id
      subnet_id   = d.subnet_id
      az          = d.az
      private_ip  = d.private_ip
      public_ip   = d.public_ip
      username    = d.username
      distro      = d.distro
      role        = d.role
    }],
    [for k, d in local.ubuntu_instances_detail : {
      name        = d.name
      tags        = d.tags
      instance_id = d.instance_id
      subnet_id   = d.subnet_id
      az          = d.az
      private_ip  = d.private_ip
      public_ip   = d.public_ip
      username    = d.username
      distro      = d.distro
      role        = d.role
    }],
    [for k, d in local.sles_instances_detail : {
      name        = d.name
      tags        = d.tags
      instance_id = d.instance_id
      subnet_id   = d.subnet_id
      az          = d.az
      private_ip  = d.private_ip
      public_ip   = d.public_ip
      username    = d.username
      distro      = d.distro
      role        = d.role
    }],
    [for k, d in local.rhel_instances_detail : {
      name        = d.name
      tags        = d.tags
      instance_id = d.instance_id
      subnet_id   = d.subnet_id
      az          = d.az
      private_ip  = d.private_ip
      public_ip   = d.public_ip
      username    = d.username
      distro      = d.distro
      role        = d.role
    }],
  )

  conn_windows_hosts = concat(
    var.enable_windows_bastion ? [{
      name        = "${var.base_name}-winbastion-${local.stack_suffix}"
      tags        = merge(var.tags, { Name = "${var.base_name}-winbastion-${local.stack_suffix}", Role = "bastion" })
      instance_id = module.bastion_windows[0].instance_id
      subnet_id   = module.network.public_subnet_ids[0]
      az          = ""
      private_ip  = module.bastion_windows[0].private_ip
      public_ip   = module.bastion_windows[0].public_ip
      role        = "bastion"
    }] : [],
    [for k, d in local.windows_instances_detail : {
      name        = d.name
      tags        = d.tags
      instance_id = d.instance_id
      subnet_id   = d.subnet_id
      az          = d.az
      private_ip  = d.private_ip
      public_ip   = d.public_ip
      role        = d.role
    }],
  )
}

resource "local_file" "connection_details" {
  filename = "${path.root}/connection-details.txt"

  # linux_bastion_ip / windows_bastion_ip are passed so the template can print
  # the RDP/SSH route that ACTUALLY exists. With both bastions disabled the
  # template falls back to SSM only, instead of naming a host that isn't there.
  # Placement guardrails. Here because this resource reads every host, and a
  # failed precondition still fails the whole plan before anything is built.
  lifecycle {
    precondition {
      condition     = alltrue([for z in concat([for h in values(var.linux_hosts) : h.zone], [for h in values(var.windows_hosts) : h.zone]) : z == null || tonumber(coalesce(z, "1")) <= local.az_n])
      error_message = "A host sets zone beyond this estate's ${local.az_n} availability zone(s). Use \"1\" to \"${local.az_n}\", or add AZs (availability_zones)."
    }
    precondition {
      condition = alltrue(concat(
        [for k, h in var.linux_hosts : h.private_ip == null || cidrhost("${coalesce(h.private_ip, "0.0.0.0")}/${split("/", local.tier_subnet_cidrs[local.linux_place[k].tier][local.linux_subnet_index[k]])[1]}", 0) == cidrhost(local.tier_subnet_cidrs[local.linux_place[k].tier][local.linux_subnet_index[k]], 0)],
        [for k, ip in local.windows_private_ip : ip == null || cidrhost("${coalesce(ip, "0.0.0.0")}/${split("/", local.tier_subnet_cidrs[local.windows_tier][local.windows_subnet_index[k]])[1]}", 0) == cidrhost(local.tier_subnet_cidrs[local.windows_tier][local.windows_subnet_index[k]], 0)],
      ))
      error_message = "A host's private_ip is outside the subnet it lands in (its subnet tier in its zone). Pick an address inside that subnet, or set zone so the host lands in the subnet that contains it."
    }
  }

  content = templatefile("${path.module}/templates/connection-details.tftpl", {
    region             = var.aws_region
    ssh_key_path       = module.keypair.private_key_path
    windows_user       = nonsensitive(var.windows_admin_username)
    linux_hosts        = local.conn_linux_hosts
    windows_hosts      = local.conn_windows_hosts
    linux_bastion_ip   = var.enable_linux_bastion ? local.linux_bastion_public_ip : ""
    windows_bastion_ip = var.enable_windows_bastion ? module.bastion_windows[0].public_ip : ""
    admin_secret_name  = length(module.windows_credential) > 0 ? module.windows_credential[0].secret_name : ""
  })
}

# ---------------------------------------------------------------------------
# Plan-time guardrails (warnings: a check block never blocks an apply).
# ---------------------------------------------------------------------------

# A Route 53 private zone named like the AD forest shadows the domain
# controllers: the VPC resolver answers for that name from Route 53, so domain
# members and DC promotions that ask it (the DCs forward to it) find no SRV
# records. Same check as the Azure lab's estate module.
check "dns_zone_vs_ad_forest" {
  assert {
    condition = !(
      var.private_dns_zone_name != "" &&
      lower(var.private_dns_zone_name) == lower(var.ad_domain_name) &&
      length([for h in values(var.windows_hosts) : h if h.role == "dc"]) > 0
    )
    error_message = "private_dns_zone_name equals the AD forest name (${var.ad_domain_name}) and this estate has a dc. Use a different zone name, or \"\" for none, so the domain controllers stay authoritative."
  }
}

# Promoting the forest root turns the local Windows admin account into a domain
# account that keeps windows_admin_password, and windows-adds.yml makes it a
# Domain Admin. If domain_join_username names that same account (SAFEMARCH\zmsadmin,
# zmsadmin@safemarch.local or plain zmsadmin) with a DIFFERENT password, every domain
# join and ADC/RODC promotion is refused -- after five one-minute retries, and
# reported as a failed join rather than a wrong password. The Ansible plays run
# the same test at run time (playbooks/tasks/domain-join-credentials.yml).
# Same check as the Azure lab's estate module. Here windows_admin_username is
# marked sensitive, and Terraform withholds a check message that contains a
# sensitive value, so the (non-secret) user name is unwrapped for the message.
check "domain_join_matches_admin_password" {
  assert {
    condition = !(
      var.domain_join_username != "" &&
      lower(replace(replace(var.domain_join_username, "/^.*\\\\/", ""), "/@.*$/", "")) == lower(var.windows_admin_username) &&
      var.domain_join_password != var.windows_admin_password
    )
    error_message = "domain_join_username names the Windows admin account (${nonsensitive(var.windows_admin_username)}), but domain_join_password differs from windows_admin_password. The forest root DC carries that account into the domain with windows_admin_password, so domain joins and ADC/RODC promotion will be refused. Leave domain_join_username and domain_join_password empty to use the admin account, set domain_join_password to windows_admin_password, or name a different domain account."
  }
}
