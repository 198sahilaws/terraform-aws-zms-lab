#############################
# adds-deployment  (Active Directory Domain Services)
#############################
#
# A fixed Active Directory estate:
#
#   windows-1  Role=dc         forest root DC for alcor.co.in  (windows-adds.yml)
#   windows-2  Role=adc        additional WRITABLE DC          (windows-adc.yml)
#   windows-3  Role=rodc       read-only DC                    (windows-rodc.yml)
#   windows-4  Role=client     domain-joined member            (windows-domain-join.yml,
#                                                               windows-client.yml)
#   windows-5  Role=fileshare  domain-joined SMB file server   (windows-domain-join.yml,
#                                                               windows-share.yml)
#   winbastion                 Windows Server, RDP from bastion_allowed_cidrs
#   ansible-control            Ubuntu, private, management subnet
#
# WHAT IS FIXED HERE AND WHY
#   * windows_server_roles is hardcoded and ORDER MATTERS. "dc" must be first:
#     windows-adds.yml builds the forest on role_dc, and every later Windows play
#     — the additional DC, the RODC, the domain join — assumes that domain
#     already exists. The estate module enforces the first-entry rule.
#   * The list is APPEND-ONLY. modules/compute-windows keys its for_each on
#     tostring(idx + 1), so an entry's position IS its instance identity:
#     inserting or reordering renames every host after the change point and
#     Terraform destroys and recreates them. "fileshare" is therefore last, not
#     next to the other member server. Add future roles at the end too.
#   * The file server exists so playbooks/windows-share.yml has a host. It is a
#     plain domain member (no Domain_Controller tag), so windows-domain-join.yml
#     joins it first and windows-share.yml then publishes C:\Shares\data as the
#     "data" share, read-only to "Authenticated Users". That principal only means
#     anything once the host is in the forest, which is why the join must land
#     first — converge.sh already runs them in that order. Override the share
#     without touching Terraform:
#       ansible-playbook playbooks/windows-share.yml -e share_name=software
#     No security-group change was needed for SMB: the Windows SG admits all
#     ports from the whole VPC (see modules/compute-windows), so 445 is already
#     open to the estate.
#   * "adc" is a SEPARATE role from "dc" on purpose. windows-adds.yml runs
#     microsoft.ad.domain (create-forest) against EVERY host in role_dc, so two
#     hosts tagged Role=dc would each try to build alcor.co.in independently.
#     role_adc is promoted into the EXISTING forest instead.
#   * Every Linux compute pool is off. The Ansible control node is still an
#     Ubuntu host — it is infrastructure, not a managed workload.
#   * The Windows (RDP) bastion is on and the Linux bastion is off. The control
#     node is reached with SSM Session Manager, or over SSH from the Windows
#     bastion (Server 2022 ships the OpenSSH client).
#
# BRING-UP IS NOT INSTANT. Forest creation, the additional-DC promotion and the
# RODC promotion each reboot their host. Expect several converge cycles before
# the estate settles; the hourly ansible-estate timer gets there on its own.

module "naming" {
  source = "../../modules/naming"

  name_prefix = var.name_prefix
  environment = var.environment
  project     = var.project
  owner       = var.owner
  cost_center = var.cost_center
  tags        = var.tags
}

# NetBIOS name: given, or the first DNS label upper-cased and cut to 15
# characters (alcor.co.in -> ALCOR), without a trailing hyphen. Same rule as the
# Azure lab's examples and as inventory/group_vars/os_windows.yml.
locals {
  ad_netbios_name = (var.ad_netbios_name != "" ? var.ad_netbios_name
    : replace(upper(substr(split(".", var.ad_domain_name)[0], 0, 15)), "/-+$/", "")
  )
}

module "estate" {
  source = "../../modules/estate"

  base_name = module.naming.base_name
  tags      = module.naming.tags

  # ---------------------------------------------------------------------------
  # FIXED — this deployment's identity. Do not parameterise these.
  # ---------------------------------------------------------------------------
  enable_windows_compute = true
  windows_server_roles   = ["dc", "adc", "rodc", "client", "fileshare"]

  enable_amazon_linux_compute = false
  enable_ubuntu_compute       = false
  enable_sles_compute         = false
  enable_rhel_compute         = false

  enable_windows_bastion = true
  enable_linux_bastion   = false
  enable_ansible_control = true

  amazon_linux_server_roles = []
  ubuntu_server_roles       = []
  sles15_server_roles       = []
  sles16_server_roles       = []
  rhel8_server_roles        = []
  rhel9_server_roles        = []
  rhel10_server_roles       = []

  # ---------------------------------------------------------------------------
  # Operator-supplied
  # ---------------------------------------------------------------------------
  aws_region            = var.aws_region
  vpc_cidr              = var.vpc_cidr
  availability_zones    = var.availability_zones
  enable_nat_gateway    = var.enable_nat_gateway
  single_nat_gateway    = var.single_nat_gateway
  bastion_allowed_cidrs = var.bastion_allowed_cidrs

  # Kept aligned with the AD forest name the playbooks build. The private zone
  # holds A records only; it is NOT the AD DNS. Domain-joined hosts point at the
  # DC itself, because AmazonProvidedDNS has no _ldap._tcp.dc._msdcs SRV records.
  private_dns_zone_name = var.private_dns_zone_name

  windows_instance_type         = var.windows_instance_type
  windows_bastion_instance_type = var.windows_bastion_instance_type
  ansible_control_instance_type = var.ansible_control_instance_type
  windows_ami_ssm_parameter     = var.windows_ami_ssm_parameter

  create_kms_key   = var.create_kms_key
  kms_key_id       = var.kms_key_id
  private_key_path = var.private_key_path

  control_repo_url        = var.control_repo_url
  control_repo_branch     = var.control_repo_branch
  reconverge_minutes      = var.reconverge_minutes
  populate_ansible_secret = var.populate_ansible_secret

  windows_admin_username = var.windows_admin_username
  windows_admin_password = var.windows_admin_password
  dsrm_password          = var.dsrm_password
  domain_join_username   = var.domain_join_username
  domain_join_password   = var.domain_join_password

  # The forest. publish_ad_domain tags every Windows host with ADDomain /
  # ADNetBIOS, which the Ansible AD plays read instead of a hard-coded domain.
  ad_domain_name    = var.ad_domain_name
  ad_netbios_name   = local.ad_netbios_name
  publish_ad_domain = true
}
