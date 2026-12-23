#############################
# web-app-adds-deployment
#############################
#
# The three-tier Service Desk of ../web-app on the Linux distro of your choice,
# plus an Active Directory forest. Same shape as the Azure lab's
# examples/web-app-adds. 8 instances by default:
#
#   4 x Linux  web, middleware, db, client. Amazon Linux 2023, Ubuntu, RHEL or
#              SLES, chosen for the whole set (linux_distro / linux_os_version)
#              or per tier (tier_os)
#   2 x Windows Server 2022  dc (forest root of ad_domain_name) and rodc
#              (read-only DC, replicating from dc)
#   the bastion (bastion_type: Windows RDP in the example tfvars) and the
#   Ansible control node
#
# Subnets (default VPC 10.193.0.0/16; one /24 per AZ, AZ n at +n-1):
#   public              .0, .1     bastion, NAT gateway
#   private-app         .10, .11   web, middleware, db
#   client              .40, .41   client
#   infra               .50, .51   dc (.10 of its subnet), rodc (.12)
#   ansible-management  .60, .61   Ansible control node (first AZ)
# plus the private-k8s (.20) and management (.30) tiers every estate has;
# nothing is placed in them here. Every private subnet routes through the NAT
# gateway, and every host security group admits the whole VPC, so every host
# reaches the DCs and the control node reaches every host.
#
# The database engine follows the db host's distro, as the Ansible repo maps
# it: Oracle MySQL on Ubuntu (ubuntu-mysql.yml), MariaDB on Amazon Linux, RHEL
# and SLES (amazonlinux-mysql.yml, rhel-mariadb.yml, sles-mariadb.yml). The
# Service Desk schema runs on either.
#
# WHAT IS FIXED HERE AND WHY
#   * The host keys (web, middleware, db, client, dc, rodc) and their roles:
#     a key is the host's Terraform address, Name tag and DNS record, and the
#     Role tag selects its Ansible playbooks. Need another shape? Copy this
#     directory and edit the maps; the estate module takes any linux_hosts /
#     windows_hosts.
#   * Exactly one dc and one rodc, no additional writable DC (adc): the RODC
#     replicates from the dc, as in the Azure lab.
#   * The client is a Linux load generator in its own subnet; there are no
#     domain-joined members. Ansible builds the forest and promotes the RODC.
#
# BRING-UP IS NOT INSTANT. The forest build and the RODC promotion each reboot
# their DC; allow 30-45 minutes and several converge cycles. The Service Desk
# does not depend on AD and is usually up after the first converge.

module "naming" {
  source = "../../modules/naming"

  name_prefix = var.name_prefix
  environment = var.environment
  project     = var.project
  owner       = var.owner
  cost_center = var.cost_center
  tags        = var.tags
}

locals {
  tiers = ["web", "middleware", "db", "client"]

  # Version used when a distro is chosen without one: RHEL 9 (the most widely
  # supported) and SLES 15 (SP7), as in the Azure lab. Amazon Linux and Ubuntu
  # take their release from the AMI SSM parameter, so they carry no version.
  default_os_version = {
    amazon = null
    ubuntu = null
    rhel   = "9"
    sles   = "15"
  }

  # One distro for every tier, unless tier_os names that tier.
  tier_os = {
    for t in local.tiers : t => (
      contains(keys(var.tier_os), t)
      ? {
        distro     = var.tier_os[t].distro
        os_version = var.tier_os[t].os_version != null ? var.tier_os[t].os_version : local.default_os_version[var.tier_os[t].distro]
      }
      : {
        distro     = var.linux_distro
        os_version = var.linux_os_version != null ? var.linux_os_version : local.default_os_version[var.linux_distro]
      }
    )
  }

  linux_hosts = {
    for t, os in local.tier_os : t => {
      distro     = os.distro
      os_version = os.os_version
      role       = t
      size       = lookup(var.instance_types, t, null)
      zone       = lookup(var.instance_zones, t, null)
      # The client gets its own subnet; the other tiers stay in private-app.
      subnet = t == "client" ? "client" : null
    }
  }

  # dc .10 and rodc .12 of the infra subnet in their AZ (the estate's
  # dc_ip_host_numbers), each inside a reserved /29 so AWS never hands the
  # address to anything else.
  windows_hosts = {
    for k in ["dc", "rodc"] : k => {
      role = k
      size = lookup(var.instance_types, k, null)
      zone = lookup(var.instance_zones, k, null)
    }
  }

  # NetBIOS name: given, or the first DNS label upper-cased and cut to 15
  # characters (safemarch.local -> SAFEMARCH), without a trailing hyphen.
  ad_netbios_name = (var.ad_netbios_name != "" ? var.ad_netbios_name
    : replace(upper(substr(split(".", var.ad_domain_name)[0], 0, 15)), "/-+$/", "")
  )

  # /24 offsets of the first AZ's subnet (AZ n gets offset + n - 1), next to
  # the tiers at .0, .10, .20 and .30, unless explicit CIDRs are given.
  extra_subnets = {
    client = {
      offset = length(var.client_subnet_cidrs) == 0 ? 40 : null
      cidrs  = length(var.client_subnet_cidrs) == 0 ? null : var.client_subnet_cidrs
    }
    infra = {
      offset = length(var.infra_subnet_cidrs) == 0 ? 50 : null
      cidrs  = length(var.infra_subnet_cidrs) == 0 ? null : var.infra_subnet_cidrs
    }
    "ansible-management" = {
      offset = length(var.ansible_management_subnet_cidrs) == 0 ? 60 : null
      cidrs  = length(var.ansible_management_subnet_cidrs) == 0 ? null : var.ansible_management_subnet_cidrs
    }
  }
}

# Input rules that compare two variables. A variable validation can only see
# its own variable on Terraform < 1.9 (the Azure lab needs 1.9 for these), so
# they live here: a failed precondition stops the plan before anything is
# built.
resource "terraform_data" "input_checks" {
  lifecycle {
    precondition {
      condition     = lower(var.private_dns_zone_name) != lower(var.ad_domain_name)
      error_message = "private_dns_zone_name must not equal ad_domain_name. The domain controllers are authoritative for the forest; use a different zone name, or \"\" for none."
    }
    precondition {
      condition     = var.linux_os_version == null || contains(lookup({ amazon = [], ubuntu = [], rhel = ["8", "9", "10"], sles = ["15", "16"] }, var.linux_distro, []), coalesce(var.linux_os_version, "-"))
      error_message = "linux_os_version does not match linux_distro: rhel takes 8, 9 or 10, sles 15 or 16, and amazon / ubuntu take none (their release comes from amazon_linux_ami_ssm_parameter / ubuntu_ami_ssm_parameter). Leave it null for the default."
    }
  }
}

module "estate" {
  source = "../../modules/estate"

  base_name = module.naming.base_name
  tags      = module.naming.tags

  # ---------------------------------------------------------------------------
  # FIXED: this deployment's shape (see the header).
  # ---------------------------------------------------------------------------
  linux_hosts   = local.linux_hosts
  windows_hosts = local.windows_hosts

  # The client, infra and ansible-management subnets. Same routing as the
  # tiers (NAT gateway), and the hosts' security groups already admit the
  # whole VPC, so the DCs reach Windows Update and every tier reaches the DCs.
  extra_subnets  = local.extra_subnets
  windows_subnet = "infra"
  control_subnet = "ansible-management"

  enable_linux_bastion   = contains(["linux", "both"], var.bastion_type)
  enable_windows_bastion = contains(["windows", "both"], var.bastion_type)
  enable_ansible_control = true

  # The forest. publish_ad_domain tags both DCs with ADDomain / ADNetBIOS,
  # which the Ansible AD plays read instead of their built-in default.
  ad_domain_name    = var.ad_domain_name
  ad_netbios_name   = local.ad_netbios_name
  publish_ad_domain = true

  # ---------------------------------------------------------------------------
  # Operator-supplied
  # ---------------------------------------------------------------------------
  aws_region            = var.aws_region
  vpc_cidr              = var.vpc_cidr
  availability_zones    = var.availability_zones
  enable_nat_gateway    = var.enable_nat_gateway
  single_nat_gateway    = var.single_nat_gateway
  bastion_allowed_cidrs = var.bastion_allowed_cidrs

  # The Linux tiers' Route 53 private zone (web, middleware, db, client
  # records). It must not be named like the forest (input_checks above), or
  # it would answer for the domain instead of the domain controllers.
  private_dns_zone_name = var.private_dns_zone_name

  # One default per OS; instance_types overrides it per host (size above).
  amazon_linux_instance_type    = var.linux_instance_type
  ubuntu_instance_type          = var.linux_instance_type
  rhel_instance_type            = var.linux_instance_type
  sles_instance_type            = var.linux_instance_type
  windows_instance_type         = var.windows_instance_type
  bastion_instance_type         = lookup(var.instance_types, "bastion", var.bastion_instance_type)
  windows_bastion_instance_type = lookup(var.instance_types, "windows_bastion", var.windows_bastion_instance_type)
  ansible_control_instance_type = lookup(var.instance_types, "ansible_control", var.ansible_control_instance_type)

  amazon_linux_ami_ssm_parameter = var.amazon_linux_ami_ssm_parameter
  ubuntu_ami_ssm_parameter       = var.ubuntu_ami_ssm_parameter
  windows_ami_ssm_parameter      = var.windows_ami_ssm_parameter

  create_kms_key   = var.create_kms_key
  kms_key_id       = var.kms_key_id
  private_key_path = var.private_key_path

  control_repo_url        = var.control_repo_url
  control_repo_branch     = var.control_repo_branch
  reconverge_minutes      = var.reconverge_minutes
  populate_ansible_secret = var.populate_ansible_secret

  windows_admin_username  = var.windows_admin_username
  windows_admin_password  = var.windows_admin_password
  dsrm_password           = var.dsrm_password
  domain_join_username    = var.domain_join_username
  domain_join_password    = var.domain_join_password
  mysql_root_password     = var.mysql_root_password
  servicedesk_db_password = var.servicedesk_db_password
}
