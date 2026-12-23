#############################
# custom-deployment
#############################
#
# The unopinionated root module: every estate knob is exposed, nothing is fixed.
# This reproduces the behaviour the repo root had before the deployments/ split (now examples/),
# so an existing terraform.tfvars works here unchanged.
#
# Use this when you want full control. If you want a KNOWN-GOOD estate shape,
# use one of the three fixed deployments instead — they pin the topology and
# expose only the knobs that must vary per operator:
#
#   ../adds                            Active Directory: forest root DC, an
#                                      additional writable DC, an RODC, a
#                                      domain-joined client and an SMB file
#                                      server, behind a Windows RDP bastion.
#   ../web-app                         The three-tier Service Desk on Ubuntu:
#                                      web :8090, middleware :8091, MySQL, and
#                                      a client generating real HTTP traffic.
#   ../multi-environment-ring-fencing  Two or three isolated copies of that same
#                                      Service Desk — prod/uat/dev — sharing one
#                                      VPC but fenced from each other by
#                                      security group, with AppEnv-tagged hosts.
#
# This deployment can build any of those shapes and more; section 6b of
# terraform.tfvars.example carries ready-made role lists for the two demo
# applications, because the default shape here runs neither of them.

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

  # Naming is resolved HERE, not inside the estate module, so that the provider's
  # default_tags block (providers.tf) does not depend on an output of a module it
  # is itself configuring.
  base_name = module.naming.base_name
  tags      = module.naming.tags

  # --- every remaining estate input, passed straight through -----------------
  random_suffix_length           = var.random_suffix_length
  aws_region                     = var.aws_region
  vpc_cidr                       = var.vpc_cidr
  availability_zones             = var.availability_zones
  public_subnet_cidrs            = var.public_subnet_cidrs
  private_app_subnet_cidrs       = var.private_app_subnet_cidrs
  private_eks_subnet_cidrs       = var.private_eks_subnet_cidrs
  management_subnet_cidrs        = var.management_subnet_cidrs
  map_public_ip_on_launch        = var.map_public_ip_on_launch
  enable_nat_gateway             = var.enable_nat_gateway
  single_nat_gateway             = var.single_nat_gateway
  private_dns_zone_name          = var.private_dns_zone_name
  private_dns_force_destroy      = var.private_dns_force_destroy
  key_pair_name                  = var.key_pair_name
  store_private_key_in_ssm       = var.store_private_key_in_ssm
  private_key_path               = var.private_key_path
  create_kms_key                 = var.create_kms_key
  kms_key_id                     = var.kms_key_id
  bastion_instance_type          = var.bastion_instance_type
  enable_linux_bastion           = var.enable_linux_bastion
  enable_windows_bastion         = var.enable_windows_bastion
  windows_bastion_instance_type  = var.windows_bastion_instance_type
  bastion_allowed_cidrs          = var.bastion_allowed_cidrs
  amazon_linux_instance_type     = var.amazon_linux_instance_type
  ubuntu_instance_type           = var.ubuntu_instance_type
  amazon_linux_server_roles      = var.amazon_linux_server_roles
  ubuntu_server_roles            = var.ubuntu_server_roles
  enable_amazon_linux_compute    = var.enable_amazon_linux_compute
  enable_ubuntu_compute          = var.enable_ubuntu_compute
  enable_windows_compute         = var.enable_windows_compute
  enable_sles_compute            = var.enable_sles_compute
  sles15_server_roles            = var.sles15_server_roles
  sles16_server_roles            = var.sles16_server_roles
  sles_instance_type             = var.sles_instance_type
  sles_ami_owners                = var.sles_ami_owners
  sles15_ami_id                  = var.sles15_ami_id
  sles16_ami_id                  = var.sles16_ami_id
  sles15_ami_name_filter         = var.sles15_ami_name_filter
  sles16_ami_name_filter         = var.sles16_ami_name_filter
  enable_rhel_compute            = var.enable_rhel_compute
  rhel8_server_roles             = var.rhel8_server_roles
  rhel9_server_roles             = var.rhel9_server_roles
  rhel10_server_roles            = var.rhel10_server_roles
  rhel_instance_type             = var.rhel_instance_type
  rhel_ami_owners                = var.rhel_ami_owners
  rhel8_ami_id                   = var.rhel8_ami_id
  rhel9_ami_id                   = var.rhel9_ami_id
  rhel10_ami_id                  = var.rhel10_ami_id
  rhel8_ami_name_filter          = var.rhel8_ami_name_filter
  rhel9_ami_name_filter          = var.rhel9_ami_name_filter
  rhel10_ami_name_filter         = var.rhel10_ami_name_filter
  amazon_linux_ami_ssm_parameter = var.amazon_linux_ami_ssm_parameter
  ubuntu_ami_ssm_parameter       = var.ubuntu_ami_ssm_parameter
  windows_instance_type          = var.windows_instance_type
  windows_server_roles           = var.windows_server_roles
  windows_ami_ssm_parameter      = var.windows_ami_ssm_parameter
  windows_admin_username         = var.windows_admin_username
  windows_admin_password         = var.windows_admin_password
  artifact_bucket                = var.artifact_bucket
  enable_ansible_control         = var.enable_ansible_control
  ansible_control_instance_type  = var.ansible_control_instance_type
  control_repo_url               = var.control_repo_url
  control_repo_branch            = var.control_repo_branch
  reconverge_minutes             = var.reconverge_minutes
  populate_ansible_secret        = var.populate_ansible_secret
  dsrm_password                  = var.dsrm_password
  domain_join_username           = var.domain_join_username
  domain_join_password           = var.domain_join_password

  # The forest. publish_ad_domain tags every Windows host with ADDomain /
  # ADNetBIOS, which the Ansible AD plays read instead of a hard-coded domain.
  ad_domain_name    = var.ad_domain_name
  ad_netbios_name   = local.ad_netbios_name
  publish_ad_domain = true
  mysql_root_password            = var.mysql_root_password
  servicedesk_db_password        = var.servicedesk_db_password
  samba_password                 = var.samba_password
}
