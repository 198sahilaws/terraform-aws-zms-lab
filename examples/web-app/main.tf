#############################
# web-application-deployment
#############################
#
# A fixed three-tier Ubuntu estate:
#
#   web         Role=web         Apache       (playbooks/ubuntu-apache2.yml)
#                                Service Desk frontend + reverse proxy, :8090
#                                (playbooks/servicedesk-web.yml)
#   db          Role=db          Oracle MySQL (playbooks/ubuntu-mysql.yml)
#                                Service Desk schema  (playbooks/servicedesk-db.yml)
#   client      Role=client      client tools (playbooks/linux-client.yml)
#                                sd-traffic timer (playbooks/servicedesk-client.yml)
#   middleware  Role=middleware  Service Desk business logic, :8091
#                                (playbooks/servicedesk-middleware.yml)
#   bastion                    Ubuntu, SSH from bastion_allowed_cidrs
#   ansible-control            private, ansible-management subnet
#
# Subnets (default VPC 10.191.0.0/16; one /24 per AZ, AZ n at +n-1), the same
# layout as the Azure lab's web-app:
#   public              .0, .1     bastion, NAT gateway
#   private-app         .10, .11   web, middleware, db
#   client              .40, .41   client
#   infra               .50, .51   infrastructure services (nothing placed yet)
#   ansible-management  .60, .61   Ansible control node (first AZ)
# plus the private-k8s (.20) and management (.30) tiers every estate has;
# nothing is placed in them here. Every private subnet routes through the NAT
# gateway and every host security group admits the whole VPC, so the client
# still reaches the web tier and the control node still reaches every host.
#
# The three tiers are web / middleware / db. The client host is a load
# generator, not a tier. Only the middleware host holds DB credentials; the
# web host talks to it over HTTP and has no route to MySQL of its own.
#
# WHAT IS FIXED HERE AND WHY
#   * linux_hosts is hardcoded, with the same host keys as the Azure lab's
#     web-app example. That map IS the machine count and the Role tag, and the
#     Role tag is what selects the Ansible playbook that targets each host.
#     Changing it changes the deployment's identity, so if you need a different
#     shape copy this directory instead (README, Building your own shape), or
#     use ../web-app-adds for the same stack on another distro.
#   * No other distro and no Windows hosts, so no AD forest.
#   * The Windows bastion is off; the Ubuntu (SSH) bastion is on.
#
# NOTE ON THE DB HOST: playbooks/ubuntu-mysql.yml installs ORACLE MySQL, not
# MariaDB.

module "naming" {
  source = "../../modules/naming"

  name_prefix = var.name_prefix
  environment = var.environment
  project     = var.project
  owner       = var.owner
  cost_center = var.cost_center
  tags        = var.tags
}

# The AZ the old list layout gave list position i: (i % AZ count) + 1. The
# estate uses the first two AZs unless availability_zones is set.
locals {
  az_count         = length(var.availability_zones) > 0 ? length(var.availability_zones) : 2
  zone_by_position = [for i in range(4) : tostring(i % local.az_count + 1)]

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

module "estate" {
  source = "../../modules/estate"

  base_name = module.naming.base_name
  tags      = module.naming.tags

  # ---------------------------------------------------------------------------
  # FIXED — this deployment's identity. Do not parameterise these.
  # ---------------------------------------------------------------------------
  # Named hosts, keyed as in the Azure lab. zone reproduces where the old list
  # layout (["web", "db", "client", "middleware"], round-robin by position) put
  # each host, so moving to named hosts moves no instance between AZs.
  linux_hosts = {
    web        = { distro = "ubuntu", role = "web", zone = local.zone_by_position[0] }
    db         = { distro = "ubuntu", role = "db", zone = local.zone_by_position[1] }
    client     = { distro = "ubuntu", role = "client", zone = local.zone_by_position[2], subnet = "client" }
    middleware = { distro = "ubuntu", role = "middleware", zone = local.zone_by_position[3] }
  }

  # The client and the control node each in a subnet of their own, and an
  # empty infra subnet, as in the Azure lab's web-app.
  extra_subnets  = local.extra_subnets
  control_subnet = "ansible-management"

  enable_linux_bastion   = true
  enable_windows_bastion = false
  enable_ansible_control = true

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

  ubuntu_ami_ssm_parameter = var.ubuntu_ami_ssm_parameter

  create_kms_key   = var.create_kms_key
  kms_key_id       = var.kms_key_id
  private_key_path = var.private_key_path

  control_repo_url        = var.control_repo_url
  control_repo_branch     = var.control_repo_branch
  reconverge_minutes      = var.reconverge_minutes
  populate_ansible_secret = var.populate_ansible_secret

  mysql_root_password     = var.mysql_root_password
  servicedesk_db_password = var.servicedesk_db_password
  samba_password          = var.samba_password
}

# ---------------------------------------------------------------------------
# Host keys: list position -> name (Batch 3, #23)
# ---------------------------------------------------------------------------
# The Ubuntu hosts used to be keyed by list position ("1".."4"). These blocks
# tell Terraform that the existing instances ARE the named hosts, so the switch
# renames them in state instead of destroying and recreating them. With no
# other change pending, `terraform plan` shows four "has moved to" lines and
# the Name tags and DNS records updating, and nothing replaced. Harmless on an
# estate built after the switch (Terraform ignores a moved block whose old
# address is not in state); safe to delete once every estate built from this
# example has been applied once.
moved {
  from = module.estate.module.compute_ubuntu[0].aws_instance.ubuntu["1"]
  to   = module.estate.module.compute_ubuntu[0].aws_instance.ubuntu["web"]
}
moved {
  from = module.estate.module.compute_ubuntu[0].aws_instance.ubuntu["2"]
  to   = module.estate.module.compute_ubuntu[0].aws_instance.ubuntu["db"]
}
moved {
  from = module.estate.module.compute_ubuntu[0].aws_instance.ubuntu["3"]
  to   = module.estate.module.compute_ubuntu[0].aws_instance.ubuntu["client"]
}
moved {
  from = module.estate.module.compute_ubuntu[0].aws_instance.ubuntu["4"]
  to   = module.estate.module.compute_ubuntu[0].aws_instance.ubuntu["middleware"]
}
