#############################
# multi-environment-ring-fencing
#############################
#
# The three-tier Service Desk, replicated across two or three isolated
# environment rings inside one VPC.
#
#   shared   bastion            Ubuntu, SSH from bastion_allowed_cidrs
#            ansible-control    private, shared management subnet
#
#   per ring (prod / uat / dev, whatever terraform.tfvars says):
#            <ring>-web         Service Desk frontend, :8090
#            <ring>-middleware  Service Desk business logic, :8091
#            <ring>-db          Oracle MySQL, :3306
#            <ring>-client      sd-traffic load generator (not a tier)
#
# With the default three rings that is 14 instances: 4 x 3 plus the two shared.
#
# WHAT IS FIXED HERE AND WHY
#   * The tier list is hardcoded. It is simultaneously the subnet layout, the
#     machine count, the Role tags and therefore the Ansible playbook selection.
#     Changing it changes the deployment's identity — copy this directory
#     instead (README, Building your own shape).
#   * One distro per tier, the same in every ring (tier_os; Ubuntu by default),
#     as in the Azure lab. The rings stay identical to each other, so the
#     environment axis is still the only thing that differs between them. No
#     Windows, no AD forest, no EKS.
#   * One bastion and one control node, shared. Per-ring control nodes would
#     mean three secrets, three converges, and three copies of the cloud-init
#     surface that is already this lab's most fragile part.
#
# WHAT THE OPERATOR CHOOSES
#   var.environments in terraform.tfvars: two or three rings, named freely.
#   Each ring also takes an optional cidr and an optional instance_type.
#   var.tier_os: the distro of each tier (amazon, ubuntu, rhel or sles).
#
# THE ONE THING TERRAFORM CANNOT FINISH
#   Rings are tagged AppEnv=<ring>, not Environment=<ring>. Environment is
#   already the estate's identity and is what the control node passes to the
#   dynamic inventory as ANSIBLE_ESTATE; reusing it per ring would make the
#   control node's inventory filter match nothing at all.
#
#   The consequence: until inventory/aws_ec2.yml in the Ansible repo grows a
#   keyed_groups entry for the AppEnv tag, the appenv_prod / appenv_uat /
#   appenv_dev groups do not exist and every play targets every ring at once.
#   The estate still builds, converges and is correctly fenced — you just cannot
#   address one ring on its own. Add this to the inventory's keyed_groups:
#
#       - key: tags['AppEnv']
#         prefix: appenv
#         separator: "_"
#
#   after which `role_web:&appenv_prod` is one host.
#
# HOW THE FENCE WORKS, IN ONE SENTENCE
#   Every ring's compute modules (one per distro the tiers use) are handed the
#   ring's own /20 as vpc_cidr instead of the VPC's /16, and each compute module
#   reads vpc_cidr in exactly one place — the single all-inbound ingress rule on
#   its security group.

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
  source = "../../modules/estate-ringfenced"

  base_name = module.naming.base_name
  tags      = module.naming.tags

  # ---------------------------------------------------------------------------
  # FIXED — this deployment's identity. Do not parameterise these.
  # ---------------------------------------------------------------------------
  #
  # APPEND-ONLY, and for two reasons at once. This list is the subnet order in
  # each ring AND the host order within each ring, and modules/compute-ubuntu
  # places host i into subnet_ids[i % count] — so tier N only lands in tier N's
  # subnet while the two orders agree. Appending keeps them agreeing. Reordering
  # silently moves db into the web subnet and forces replacement of every host
  # after the moved entry, in every ring simultaneously.
  #
  # "client" is last because it is a load generator rather than a tier; the
  # three actual tiers are web -> middleware -> db, in call order.
  tiers = ["web", "middleware", "db", "client"]

  enable_linux_bastion   = true
  enable_ansible_control = true

  # No Windows hosts anywhere in this estate. The key is still written into the
  # consolidated secret as an empty string, which is correct: there is no WinRM
  # account to store, and keeping the key set identical across deployments means
  # the same Ansible lookups work unchanged.
  windows_admin_username = ""

  # ---------------------------------------------------------------------------
  # Operator-supplied
  # ---------------------------------------------------------------------------
  environments = var.environments
  tier_os      = var.tier_os

  aws_region            = var.aws_region
  vpc_cidr              = var.vpc_cidr
  availability_zones    = var.availability_zones
  az_count              = var.az_count
  enable_nat_gateway    = var.enable_nat_gateway
  single_nat_gateway    = var.single_nat_gateway
  bastion_allowed_cidrs = var.bastion_allowed_cidrs
  private_dns_zone_name = var.private_dns_zone_name

  ubuntu_instance_type          = var.ubuntu_instance_type
  amazon_linux_instance_type    = var.amazon_linux_instance_type
  rhel_instance_type            = var.rhel_instance_type
  sles_instance_type            = var.sles_instance_type
  bastion_instance_type         = var.bastion_instance_type
  ansible_control_instance_type = var.ansible_control_instance_type

  ubuntu_ami_ssm_parameter       = var.ubuntu_ami_ssm_parameter
  amazon_linux_ami_ssm_parameter = var.amazon_linux_ami_ssm_parameter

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
# Host keys: list position -> tier name (Batch 3, #23)
# ---------------------------------------------------------------------------
# Each ring's hosts used to be keyed by position in the tiers list ("1".."4"); they
# are now keyed by tier name, as in the Azure lab. These blocks cover the
# default rings (prod, uat, dev) and this example's tiers (web, middleware, db,
# client). Names, subnets and tags are unchanged, so the plan shows only
# "has moved to" lines. A block whose ring or tier you do not have is ignored.
# With other ring names, write your own blocks in
# the same form (from "<position>" to "<tier>"), or run terraform state mv.
moved {
  from = module.estate.module.compute_ubuntu["prod"].aws_instance.ubuntu["1"]
  to   = module.estate.module.compute_ubuntu["prod"].aws_instance.ubuntu["web"]
}
moved {
  from = module.estate.module.compute_ubuntu["prod"].aws_instance.ubuntu["2"]
  to   = module.estate.module.compute_ubuntu["prod"].aws_instance.ubuntu["middleware"]
}
moved {
  from = module.estate.module.compute_ubuntu["prod"].aws_instance.ubuntu["3"]
  to   = module.estate.module.compute_ubuntu["prod"].aws_instance.ubuntu["db"]
}
moved {
  from = module.estate.module.compute_ubuntu["prod"].aws_instance.ubuntu["4"]
  to   = module.estate.module.compute_ubuntu["prod"].aws_instance.ubuntu["client"]
}
moved {
  from = module.estate.module.compute_ubuntu["uat"].aws_instance.ubuntu["1"]
  to   = module.estate.module.compute_ubuntu["uat"].aws_instance.ubuntu["web"]
}
moved {
  from = module.estate.module.compute_ubuntu["uat"].aws_instance.ubuntu["2"]
  to   = module.estate.module.compute_ubuntu["uat"].aws_instance.ubuntu["middleware"]
}
moved {
  from = module.estate.module.compute_ubuntu["uat"].aws_instance.ubuntu["3"]
  to   = module.estate.module.compute_ubuntu["uat"].aws_instance.ubuntu["db"]
}
moved {
  from = module.estate.module.compute_ubuntu["uat"].aws_instance.ubuntu["4"]
  to   = module.estate.module.compute_ubuntu["uat"].aws_instance.ubuntu["client"]
}
moved {
  from = module.estate.module.compute_ubuntu["dev"].aws_instance.ubuntu["1"]
  to   = module.estate.module.compute_ubuntu["dev"].aws_instance.ubuntu["web"]
}
moved {
  from = module.estate.module.compute_ubuntu["dev"].aws_instance.ubuntu["2"]
  to   = module.estate.module.compute_ubuntu["dev"].aws_instance.ubuntu["middleware"]
}
moved {
  from = module.estate.module.compute_ubuntu["dev"].aws_instance.ubuntu["3"]
  to   = module.estate.module.compute_ubuntu["dev"].aws_instance.ubuntu["db"]
}
moved {
  from = module.estate.module.compute_ubuntu["dev"].aws_instance.ubuntu["4"]
  to   = module.estate.module.compute_ubuntu["dev"].aws_instance.ubuntu["client"]
}
