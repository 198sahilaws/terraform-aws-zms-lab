#############################
# web-application-deployment
#############################
#
# A fixed three-tier Ubuntu estate:
#
#   ubuntu-1  Role=web       Apache      (playbooks/ubuntu-apache2.yml)
#   ubuntu-2  Role=db        Oracle MySQL(playbooks/ubuntu-mysql.yml)
#   ubuntu-3  Role=client    client tools(playbooks/linux-client.yml)
#   bastion                  Ubuntu, SSH from bastion_allowed_cidrs
#   ansible-control          private, management subnet
#
# WHAT IS FIXED HERE AND WHY
#   * ubuntu_server_roles is hardcoded. That list IS the machine count and the
#     Role tag, and the Role tag is what selects the Ansible playbook that
#     targets each host. Changing it changes the deployment's identity, so if
#     you need a different shape use ../custom instead of editing this.
#   * Every non-Ubuntu compute pool is off, so no SLES/RHEL/Amazon/Windows hosts
#     and no AD forest.
#   * The Windows bastion is off; the Ubuntu (SSH) bastion is on.
#
# NOTE ON THE DB HOST: playbooks/ubuntu-mysql.yml installs ORACLE MySQL, not
# MariaDB. The ZMS microservices demo app is MariaDB-only and therefore does NOT
# deploy against this estate - it needs the multi-distro topology in ../custom.

module "naming" {
  source = "../../modules/naming"

  name_prefix = var.name_prefix
  environment = var.environment
  project     = var.project
  owner       = var.owner
  cost_center = var.cost_center
  tags        = var.tags
}

module "estate" {
  source = "../../modules/estate"

  base_name = module.naming.base_name
  tags      = module.naming.tags

  # ---------------------------------------------------------------------------
  # FIXED — this deployment's identity. Do not parameterise these.
  # ---------------------------------------------------------------------------
  enable_ubuntu_compute = true
  ubuntu_server_roles   = ["web", "db", "client"]

  enable_amazon_linux_compute = false
  enable_sles_compute         = false
  enable_rhel_compute         = false
  enable_windows_compute      = false

  enable_linux_bastion   = true
  enable_windows_bastion = false
  enable_ansible_control = true

  # Role lists for the disabled pools. The estate module still validates them,
  # so they are set empty rather than left at their non-empty defaults - an
  # empty list makes it unambiguous that nothing is deployed from that pool.
  amazon_linux_server_roles = []
  sles15_server_roles       = []
  sles16_server_roles       = []
  rhel8_server_roles        = []
  rhel9_server_roles        = []
  rhel10_server_roles       = []
  windows_server_roles      = []

  # No Windows hosts and no Windows bastion, so nothing consumes these. They are
  # still written into the consolidated Ansible secret (as empty strings), which
  # is correct: there is no WinRM account to store.
  windows_admin_password = ""

  # ---------------------------------------------------------------------------
  # Operator-supplied
  # ---------------------------------------------------------------------------
  aws_region            = var.aws_region
  vpc_cidr              = var.vpc_cidr
  availability_zones    = var.availability_zones
  enable_nat_gateway    = var.enable_nat_gateway
  single_nat_gateway    = var.single_nat_gateway
  bastion_allowed_cidrs = var.bastion_allowed_cidrs
  private_dns_zone_name = var.private_dns_zone_name

  ubuntu_instance_type          = var.ubuntu_instance_type
  bastion_instance_type         = var.bastion_instance_type
  ansible_control_instance_type = var.ansible_control_instance_type
  ansible_repo_volume_size      = var.ansible_repo_volume_size

  ubuntu_ami_ssm_parameter = var.ubuntu_ami_ssm_parameter

  create_kms_key   = var.create_kms_key
  kms_key_id       = var.kms_key_id
  private_key_path = var.private_key_path

  control_repo_url        = var.control_repo_url
  control_repo_branch     = var.control_repo_branch
  reconverge_minutes      = var.reconverge_minutes
  populate_ansible_secret = var.populate_ansible_secret

  mysql_root_password = var.mysql_root_password
  samba_password      = var.samba_password
}
