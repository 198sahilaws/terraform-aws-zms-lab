#############################
# Random stack suffix (appended to every resource name for uniqueness)
#############################

resource "random_string" "suffix" {
  length  = var.random_suffix_length
  lower   = true
  upper   = false
  numeric = true
  special = false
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
  map_public_ip_on_launch  = var.map_public_ip_on_launch
  enable_nat_gateway       = var.enable_nat_gateway
  single_nat_gateway       = var.single_nat_gateway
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
  subnet_id           = module.network.management_subnet_ids[0]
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
  vpc_cidr              = module.network.vpc_cidr
  subnet_id             = module.network.public_subnet_ids[0]
  key_name              = module.keypair.key_name
  instance_type         = var.bastion_instance_type
  bastion_allowed_cidrs = var.bastion_allowed_cidrs
  iam_instance_profile  = module.deployment.instance_profile_name
  kms_key_id            = local.ebs_kms_key_id
}

# Optional Windows Server jump host for RDP into the Windows estate. Additive and
# independent of the Linux bastion; tagged OS=bastion so Ansible never targets it.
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
  admin_password        = var.windows_admin_password
  iam_instance_profile  = module.deployment.instance_profile_name
  kms_key_id            = local.ebs_kms_key_id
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
# Linux compute (private)
#############################

# Amazon Linux and Ubuntu are separate modules (rather than two pools of a shared
# compute-linux module) so each owns its own security group, AMI parameter and
# first-boot handling — the SSM agent is a plain systemd unit on Amazon Linux but
# a snap on Ubuntu, which the shared module had to paper over. This also matches
# compute-sles / compute-rhel, so every distro follows one shape.
module "compute_amazonlinux" {
  source = "../compute-amazonlinux"
  count  = var.enable_amazon_linux_compute ? 1 : 0

  name_prefix               = var.base_name
  suffix                    = local.stack_suffix
  tags                      = var.tags
  vpc_id                    = module.network.vpc_id
  vpc_cidr                  = module.network.vpc_cidr
  subnet_ids                = module.network.private_app_subnet_ids
  key_name                  = module.keypair.key_name
  iam_instance_profile      = module.deployment.instance_profile_name
  kms_key_id                = local.ebs_kms_key_id
  instance_type             = var.amazon_linux_instance_type
  amazon_linux_server_roles = var.amazon_linux_server_roles
  ami_ssm_parameter         = var.amazon_linux_ami_ssm_parameter
}

module "compute_ubuntu" {
  source = "../compute-ubuntu"
  count  = var.enable_ubuntu_compute ? 1 : 0

  name_prefix          = var.base_name
  suffix               = local.stack_suffix
  tags                 = var.tags
  vpc_id               = module.network.vpc_id
  vpc_cidr             = module.network.vpc_cidr
  subnet_ids           = module.network.private_app_subnet_ids
  key_name             = module.keypair.key_name
  iam_instance_profile = module.deployment.instance_profile_name
  kms_key_id           = local.ebs_kms_key_id
  instance_type        = var.ubuntu_instance_type
  ubuntu_server_roles  = var.ubuntu_server_roles
  ami_ssm_parameter    = var.ubuntu_ami_ssm_parameter
}

#############################
# SLES compute (private; optional)
#############################

# Its own module, like every other distro: SLES resolves its AMI
# by owner/name lookup instead of an SSM public parameter, and keeping it isolated
# lets it be enabled/disabled without touching the other Linux hosts. It still
# tags OS=linux, so its instances join os_linux and inherit the shared SSH/become
# connection settings; Distro=sles selects the zypper-specific group_vars.
module "compute_sles" {
  source = "../compute-sles"
  count  = var.enable_sles_compute ? 1 : 0

  name_prefix          = var.base_name
  suffix               = local.stack_suffix
  tags                 = var.tags
  vpc_id               = module.network.vpc_id
  vpc_cidr             = module.network.vpc_cidr
  subnet_ids           = module.network.private_app_subnet_ids
  key_name             = module.keypair.key_name
  iam_instance_profile = module.deployment.instance_profile_name
  kms_key_id           = local.ebs_kms_key_id
  instance_type        = var.sles_instance_type
  sles15_server_roles  = var.sles15_server_roles
  sles16_server_roles  = var.sles16_server_roles
  sles_ami_owners      = var.sles_ami_owners
  sles15_ami_id        = var.sles15_ami_id
  sles16_ami_id        = var.sles16_ami_id

  sles15_ami_name_filter = var.sles15_ami_name_filter
  sles16_ami_name_filter = var.sles16_ami_name_filter
}

#############################
# RHEL compute (private; optional — 8 / 9 / 10 side by side)
#############################

# Separate module for the same reasons as compute-sles: RHEL resolves its AMIs by
# owner/name lookup rather than an SSM public parameter, and isolating it lets the
# whole RHEL estate be enabled or disabled without touching the other Linux hosts.
# Instances tag OS=linux so they join os_linux and inherit the shared SSH/become
# settings; Distro=rhel selects one group_vars file for all majors.
module "compute_rhel" {
  source = "../compute-rhel"
  count  = var.enable_rhel_compute ? 1 : 0

  name_prefix          = var.base_name
  suffix               = local.stack_suffix
  tags                 = var.tags
  vpc_id               = module.network.vpc_id
  vpc_cidr             = module.network.vpc_cidr
  subnet_ids           = module.network.private_app_subnet_ids
  key_name             = module.keypair.key_name
  iam_instance_profile = module.deployment.instance_profile_name
  kms_key_id           = local.ebs_kms_key_id
  aws_region           = var.aws_region
  instance_type        = var.rhel_instance_type

  rhel8_server_roles  = var.rhel8_server_roles
  rhel9_server_roles  = var.rhel9_server_roles
  rhel10_server_roles = var.rhel10_server_roles

  rhel_ami_owners        = var.rhel_ami_owners
  rhel8_ami_id           = var.rhel8_ami_id
  rhel9_ami_id           = var.rhel9_ami_id
  rhel10_ami_id          = var.rhel10_ami_id
  rhel8_ami_name_filter  = var.rhel8_ami_name_filter
  rhel9_ami_name_filter  = var.rhel9_ami_name_filter
  rhel10_ami_name_filter = var.rhel10_ami_name_filter
}

locals {
  # Resolved once so DNS, outputs and the connection-details file all tolerate
  # the optional modules being disabled.
  # Guarded accessors for the count-gated compute modules. Every consumer (DNS,
  # connection-details, outputs) reads THESE, never module.compute_x.* directly —
  # a count-gated module is a list, so an unguarded reference breaks the moment
  # the toggle is false.
  amazon_dns_records      = var.enable_amazon_linux_compute ? module.compute_amazonlinux[0].dns_records : {}
  amazon_instances_detail = var.enable_amazon_linux_compute ? module.compute_amazonlinux[0].instances_detail : {}
  amazon_instance_ids     = var.enable_amazon_linux_compute ? module.compute_amazonlinux[0].instance_ids : {}
  amazon_private_ips      = var.enable_amazon_linux_compute ? module.compute_amazonlinux[0].private_ips : {}
  amazon_public_ips       = var.enable_amazon_linux_compute ? module.compute_amazonlinux[0].public_ips : {}

  ubuntu_dns_records      = var.enable_ubuntu_compute ? module.compute_ubuntu[0].dns_records : {}
  ubuntu_instances_detail = var.enable_ubuntu_compute ? module.compute_ubuntu[0].instances_detail : {}
  ubuntu_instance_ids     = var.enable_ubuntu_compute ? module.compute_ubuntu[0].instance_ids : {}
  ubuntu_private_ips      = var.enable_ubuntu_compute ? module.compute_ubuntu[0].private_ips : {}
  ubuntu_public_ips       = var.enable_ubuntu_compute ? module.compute_ubuntu[0].public_ips : {}

  windows_dns_records      = var.enable_windows_compute ? module.compute_windows[0].dns_records : {}
  windows_instances_detail = var.enable_windows_compute ? module.compute_windows[0].instances_detail : {}
  windows_instance_ids     = var.enable_windows_compute ? module.compute_windows[0].instance_ids : {}
  windows_private_ips      = var.enable_windows_compute ? module.compute_windows[0].private_ips : {}
  windows_public_ips       = var.enable_windows_compute ? module.compute_windows[0].public_ips : {}

  sles_dns_records      = var.enable_sles_compute ? module.compute_sles[0].dns_records : {}
  sles_instances_detail = var.enable_sles_compute ? module.compute_sles[0].instances_detail : {}
  rhel_dns_records      = var.enable_rhel_compute ? module.compute_rhel[0].dns_records : {}
  rhel_instances_detail = var.enable_rhel_compute ? module.compute_rhel[0].instances_detail : {}
}

#############################
# Windows compute (private)
#############################

module "compute_windows" {
  source = "../compute-windows"
  count  = var.enable_windows_compute ? 1 : 0

  name_prefix               = var.base_name
  suffix                    = local.stack_suffix
  tags                      = var.tags
  vpc_id                    = module.network.vpc_id
  vpc_cidr                  = module.network.vpc_cidr
  subnet_ids                = module.network.private_app_subnet_ids
  iam_instance_profile      = module.deployment.instance_profile_name
  kms_key_id                = local.ebs_kms_key_id
  instance_type             = var.windows_instance_type
  windows_server_roles      = var.windows_server_roles
  windows_ami_ssm_parameter = var.windows_ami_ssm_parameter
  windows_admin_username    = var.windows_admin_username
  windows_admin_password    = var.windows_admin_password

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
      subnet_id   = module.network.management_subnet_ids[0]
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
  content = templatefile("${path.module}/templates/connection-details.tftpl", {
    region             = var.aws_region
    ssh_key_path       = module.keypair.private_key_path
    windows_user       = nonsensitive(var.windows_admin_username)
    linux_hosts        = local.conn_linux_hosts
    windows_hosts      = local.conn_windows_hosts
    linux_bastion_ip   = var.enable_linux_bastion ? local.linux_bastion_public_ip : ""
    windows_bastion_ip = var.enable_windows_bastion ? module.bastion_windows[0].public_ip : ""
  })
}

# ---------------------------------------------------------------------------
# Plan-time guardrails (warnings: a check block never blocks an apply).
# ---------------------------------------------------------------------------

# Promoting the forest root turns the local Windows admin account into a domain
# account that keeps windows_admin_password, and windows-adds.yml makes it a
# Domain Admin. If domain_join_username names that same account (ALCOR\zmsadmin,
# zmsadmin@alcor.co.in or plain zmsadmin) with a DIFFERENT password, every domain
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
