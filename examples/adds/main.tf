#############################
# adds-deployment  (Active Directory Domain Services)
#############################
#
# A fixed Active Directory estate:
#
#   dc      Role=dc         forest root DC, fixed IP .10   (windows-adds.yml)
#   adc     Role=adc        additional WRITABLE DC, .11    (windows-adc.yml)
#   rodc    Role=rodc       read-only DC, .12              (windows-rodc.yml)
#   client  Role=client     domain-joined member           (windows-domain-join.yml,
#                                                           windows-client.yml)
#   share   Role=fileshare  domain-joined SMB file server  (windows-domain-join.yml,
#                                                           windows-share.yml)
#   winbastion                 Windows Server, RDP from bastion_allowed_cidrs
#   ansible-control            Ubuntu, private, management subnet
#
# WHAT IS FIXED HERE AND WHY
#   * windows_hosts is hardcoded, with the same host keys as the Azure lab's
#     adds example. A key is the host's identity (Terraform address, Name tag,
#     DNS record), so the map has no order: adding a host never touches another.
#     Exactly one host has role dc (the estate module enforces it): windows-adds
#     builds the forest on role_dc, and every later Windows play assumes it.
#   * The DCs have FIXED private IPs: .10 (dc), .11 (adc) and .12 (rodc) in their
#     subnets (output domain_controller_ips). Every new Windows AMI replaces
#     them, and they come back on the same addresses, so the members' DNS
#     setting stays valid. The AD data does NOT survive a replacement: a
#     replaced forest root is a new, empty forest.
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
#     hosts tagged Role=dc would each try to build safemarch.local independently.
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
# characters (safemarch.local -> SAFEMARCH), without a trailing hyphen. Same rule as the
# Azure lab's examples and as inventory/group_vars/os_windows.yml.
locals {
  ad_netbios_name = (var.ad_netbios_name != "" ? var.ad_netbios_name
    : replace(upper(substr(split(".", var.ad_domain_name)[0], 0, 15)), "/-+$/", "")
  )

  # The AZ the old list layout gave list position i: (i % AZ count) + 1. The
  # estate uses the first two AZs unless availability_zones is set.
  az_count         = length(var.availability_zones) > 0 ? length(var.availability_zones) : 2
  zone_by_position = [for i in range(5) : tostring(i % local.az_count + 1)]
}

module "estate" {
  source = "../../modules/estate"

  base_name = module.naming.base_name
  tags      = module.naming.tags

  # ---------------------------------------------------------------------------
  # FIXED — this deployment's identity. Do not parameterise these.
  # ---------------------------------------------------------------------------
  # zone reproduces where the old list layout put each host (round-robin by
  # list position), so moving to named hosts moves no instance between AZs.
  windows_hosts = {
    dc     = { role = "dc", zone = local.zone_by_position[0] }
    adc    = { role = "adc", zone = local.zone_by_position[1] }
    rodc   = { role = "rodc", zone = local.zone_by_position[2] }
    client = { role = "client", zone = local.zone_by_position[3] }
    share  = { role = "fileshare", zone = local.zone_by_position[4] }
  }

  enable_windows_bastion = true
  enable_linux_bastion   = false
  enable_ansible_control = true


  # ---------------------------------------------------------------------------
  # Operator-supplied
  # ---------------------------------------------------------------------------
  aws_region            = var.aws_region
  vpc_cidr              = var.vpc_cidr
  availability_zones    = var.availability_zones
  enable_nat_gateway    = var.enable_nat_gateway
  single_nat_gateway    = var.single_nat_gateway
  bastion_allowed_cidrs = var.bastion_allowed_cidrs

  # Default "": no Route 53 zone, as in the Azure lab's adds example. The DCs
  # are the DNS for the forest (domain-joined hosts point at the dc), and a
  # private zone named like the forest would shadow them for anything that asks
  # the VPC resolver. The estate warns at plan time if the two names match.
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

# ---------------------------------------------------------------------------
# Host keys: list position -> name (Batch 3, #23)
# ---------------------------------------------------------------------------
# The Windows hosts used to be keyed by list position ("1".."5"). These blocks
# tell Terraform that the existing instances ARE the named hosts, so the switch
# renames them in state instead of destroying and recreating them. With no
# other change pending, `terraform plan` shows five "has moved to" lines, the
# Name tags updating in place, and nothing destroyed except what the fixed DC
# IPs replace: dc, adc and rodc move to .10 / .11 / .12, which AWS can only do
# by replacing them (a new forest; the members must rejoin).
# Harmless on an estate built after the switch: Terraform ignores a moved
# block whose old address is not in state. Safe to delete once every estate
# built from this example has been applied once.
moved {
  from = module.estate.module.compute_windows[0].aws_instance.windows["1"]
  to   = module.estate.module.compute_windows[0].aws_instance.windows["dc"]
}
moved {
  from = module.estate.module.compute_windows[0].aws_instance.windows["2"]
  to   = module.estate.module.compute_windows[0].aws_instance.windows["adc"]
}
moved {
  from = module.estate.module.compute_windows[0].aws_instance.windows["3"]
  to   = module.estate.module.compute_windows[0].aws_instance.windows["rodc"]
}
moved {
  from = module.estate.module.compute_windows[0].aws_instance.windows["4"]
  to   = module.estate.module.compute_windows[0].aws_instance.windows["client"]
}
moved {
  from = module.estate.module.compute_windows[0].aws_instance.windows["5"]
  to   = module.estate.module.compute_windows[0].aws_instance.windows["share"]
}
