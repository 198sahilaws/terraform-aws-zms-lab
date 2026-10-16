#############################
# estate-ringfenced
#############################
#
# One estate, one VPC, one Ansible control node — and N independent application
# environment "rings" inside it, each running an identical copy of the tier
# stack and unable to reach its peers.
#
# RELATIONSHIP TO ../estate
#   ../estate composes a single flat environment: one network, one compute pool
#   per distro, every host in the same subnets and the same security group. It
#   backs deployments/adds, web-app and custom. This module is a SIBLING, not a
#   replacement. Forking rather than parameterising was deliberate: adding an
#   environment dimension to ../estate would have put a plan diff in front of
#   three deployments that are working today, to serve one that is not like them.
#
# THE TAG COLLISION, AND WHY THERE IS AN AppEnv TAG
#   The Environment tag is already taken. modules/naming writes it from the
#   deployment's own `environment` variable, it is the estate's identity, and
#   Terraform feeds the same string to the control node as ANSIBLE_ESTATE, which
#   is the filter inventory/aws_ec2.yml uses to decide which instances exist at
#   all. Tagging a host Environment=prod would therefore hide it from a control
#   node tagged Environment=ringfence — the estate would build correctly and be
#   invisible to Ansible.
#
#   So Environment stays the estate, and the ring is a SECOND tag: AppEnv. It
#   sits alongside the existing Role tag, giving every host a two-axis identity:
#
#       Role=web    AppEnv=prod     ->  role_web, appenv_prod
#
#   ACTION REQUIRED IN THE ANSIBLE REPO: the appenv_* groups do not exist until
#   a keyed_groups entry for the AppEnv tag is added to inventory/aws_ec2.yml.
#   Until then this estate deploys correctly, every host appears in the
#   inventory, and there is no way to target one ring — every play hits all of
#   them. That is the one loose end this Terraform cannot close on its own.
#
# HOW THE FENCE IS ACTUALLY ENFORCED
#   Routing inside the VPC is flat. Every ring can route to every other ring.
#   The isolation lives entirely in the per-ring security groups, which come
#   from one line below: each compute_ubuntu call receives its own ring's
#   supernet as vpc_cidr instead of the VPC's. modules/compute-ubuntu reads
#   vpc_cidr in exactly one place — its single all-inbound ingress rule — so
#   narrowing it narrows the blast radius and nothing else. trusted_cidrs then
#   re-admits the shared public and management subnets, without which the
#   bastion could not SSH in and Ansible could not converge anything.
#
#   This is a ring fence, not microsegmentation: inside a ring all four hosts
#   still accept all ports from each other. Tightening that to web:8090 /
#   middleware:8091 / db:3306 is the natural next exercise and would need a
#   compute module with per-tier rules, not a change here.

resource "random_string" "suffix" {
  length  = var.random_suffix_length
  lower   = true
  upper   = false
  numeric = true
  special = false
}

locals {
  stack_suffix = random_string.suffix.result

  # Keyed by ring name so for_each is stable under append; the LIST order in
  # var.environments still decides the address block (see network-ringfence).
  environments_by_name = { for e in var.environments : e.name => e }

  # The network module only needs the addressing half of each entry.
  network_environments = [for e in var.environments : { name = e.name, cidr = e.cidr }]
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

  ansible_dns_records = var.enable_ansible_control ? {
    "ansible-control" = module.ansible_control[0].private_ip
    "repo"            = module.ansible_control[0].private_ip
  } : {}
}

#############################
# Network — shared plane + one ring per environment
#############################

module "network" {
  source = "../network-ringfence"

  name_prefix                = var.base_name
  suffix                     = local.stack_suffix
  tags                       = var.tags
  aws_region                 = var.aws_region
  vpc_cidr                   = var.vpc_cidr
  environments               = local.network_environments
  tiers                      = var.tiers
  availability_zones         = var.availability_zones
  az_count                   = var.az_count
  enable_nat_gateway         = var.enable_nat_gateway
  single_nat_gateway         = var.single_nat_gateway
  interface_endpoints        = var.interface_endpoints
  enable_s3_gateway_endpoint = var.enable_s3_gateway_endpoint
}

#############################
# SSH key pair (bastion, control node, every ring)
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
# Instance IAM profile (SSM core)
#############################

module "deployment" {
  source = "../deployment"

  name_prefix     = var.base_name
  suffix          = local.stack_suffix
  tags            = var.tags
  artifact_bucket = var.artifact_bucket
}

#############################
# Secrets (one consolidated secret for the whole estate)
#############################

# One secret, not one per ring. The rings share a credential set on purpose:
# this lab is about network separation, and giving each ring its own secret
# would quietly turn a failed connection into an ambiguous result — you would
# not know whether the fence held or the password was simply wrong.
module "secrets" {
  source = "../secrets"
  count  = var.enable_ansible_control ? 1 : 0

  name_prefix             = var.base_name
  suffix                  = local.stack_suffix
  tags                    = var.tags
  ssh_private_key         = module.keypair.private_key_pem
  winrm_username          = var.windows_admin_username
  winrm_password          = ""
  dsrm_password           = ""
  mysql_root_password     = var.mysql_root_password
  servicedesk_db_password = var.servicedesk_db_password
  samba_password          = var.samba_password
  set_secret              = var.populate_ansible_secret
}

#############################
# Ansible control node (shared management subnet)
#############################

module "ansible_control" {
  source = "../ansible-control"
  count  = var.enable_ansible_control ? 1 : 0

  depends_on = [module.secrets]

  name_prefix         = var.base_name
  suffix              = local.stack_suffix
  tags                = var.tags
  vpc_id              = module.network.vpc_id
  subnet_id           = module.network.management_subnet_ids[0]
  key_name            = module.keypair.key_name
  instance_type       = var.ansible_control_instance_type
  root_volume_size    = var.ansible_control_root_volume_size
  kms_key_id          = local.ebs_kms_key_id
  aws_region          = var.aws_region
  secret_arn          = module.secrets[0].secret_arn
  secret_name         = module.secrets[0].secret_name
  control_repo_url    = var.control_repo_url
  control_repo_branch = var.control_repo_branch
  reconverge_minutes  = var.reconverge_minutes

  # Opt in explicitly. The module defaults this to false so that a standalone
  # control node with no secret_arn still applies; this estate always creates
  # the secret above, so it always wants the scoped read policy.
  attach_secrets_policy = true

  # The control node is the ONE host that deliberately crosses every fence, so
  # it gets the whole VPC as its trusted range rather than a ring's supernet.
  vpc_cidr = module.network.vpc_cidr

  # Estate scope for the dynamic inventory — the Environment tag, which in this
  # deployment identifies the estate, NOT a ring. Rings are AppEnv. Setting this
  # to a ring name would empty the inventory; see the header comment.
  estate_tag = try(var.tags["Environment"], "")
}

#############################
# Bastion (shared public subnet)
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

locals {
  linux_bastion_private_ip  = var.enable_linux_bastion ? module.bastion[0].private_ip : null
  linux_bastion_public_ip   = var.enable_linux_bastion ? module.bastion[0].public_ip : null
  linux_bastion_public_dns  = var.enable_linux_bastion ? module.bastion[0].public_dns : null
  linux_bastion_instance_id = var.enable_linux_bastion ? module.bastion[0].instance_id : null
}

#############################
# Ring compute — one identical stack per environment
#############################

# The whole design converges on this one module call.
#
#   name_prefix   "{base}-{ring}", so names read zms-ringfence-prod-web-<sfx>
#   vpc_cidr      the RING's supernet, not the VPC's — this is the fence
#   trusted_cidrs the shared admin plane, re-admitted so operations still work
#   subnet_ids    the ring's subnets IN TIER ORDER
#   roles         var.tiers, the same order
#
# The last two lines are a pair. modules/compute-ubuntu places host i into
# subnet_ids[i % length(subnet_ids)], so passing the tier list as the role list
# and the tier subnets in tier order makes that modulo an identity mapping:
# web -> the web subnet, middleware -> the middleware subnet, and so on. Both
# orderings come from the single var.tiers list precisely so they cannot drift
# apart — which is also why appending a tier is safe and reordering one is not.
module "compute_ubuntu" {
  source   = "../compute-ubuntu"
  for_each = local.environments_by_name

  name_prefix          = "${var.base_name}-${each.key}"
  suffix               = local.stack_suffix
  tags                 = merge(var.tags, { AppEnv = each.key })
  vpc_id               = module.network.vpc_id
  vpc_cidr             = module.network.environment_cidrs[each.key]
  trusted_cidrs        = module.network.shared_cidrs
  subnet_ids           = module.network.environment_subnet_ids[each.key]
  key_name             = module.keypair.key_name
  iam_instance_profile = module.deployment.instance_profile_name
  kms_key_id           = local.ebs_kms_key_id
  instance_type        = each.value.instance_type != null ? each.value.instance_type : var.ubuntu_instance_type
  ubuntu_server_roles  = var.tiers
  ami_ssm_parameter    = var.ubuntu_ami_ssm_parameter

  # One host per role per ring, so name by role: "prod-web" beats "prod-ubuntu-1".
  name_by_role = true
}

locals {
  # Flat {ring}-{tier} addressing, rebuilt per ring rather than merged from each
  # call's dns_records output — those key on the module's for_each index
  # ("ubuntu-1"), which is identical in every ring and would collapse three
  # rings into one on merge.
  #
  # KEYS MUST BE KNOWN AT PLAN TIME. This index is therefore built from
  # roles_by_key, which compute-ubuntu derives from its INPUT variable, and not
  # from instances_detail.role, which is the Role tag read back off a
  # not-yet-created aws_instance. The two carry the same string but the second
  # is unknown until apply, and module.dns does `for_each = var.instance_records`
  # — so keying off it fails the plan with "Invalid for_each argument: map
  # includes keys derived from resource attributes". Keys here, values below.
  ring_host_index = merge([
    for env, m in module.compute_ubuntu : {
      for k, role in m.roles_by_key : "${env}-${role}" => { env = env, key = k }
    }
  ]...)

  # Values, which are allowed to be unknown until apply.
  ring_instances = {
    for host, ref in local.ring_host_index :
    host => merge(module.compute_ubuntu[ref.env].instances_detail[ref.key], { environment = ref.env })
  }

  ring_dns_records = {
    for host, ref in local.ring_host_index :
    host => module.compute_ubuntu[ref.env].private_ips[ref.key]
  }
}

#############################
# DNS (private zone; one A record per ring host)
#############################

module "dns" {
  source = "../dns"

  name_prefix   = var.base_name
  suffix        = local.stack_suffix
  tags          = var.tags
  vpc_id        = module.network.vpc_id
  zone_name     = var.private_dns_zone_name
  force_destroy = var.private_dns_force_destroy

  # Host records are {ring}-{tier}: prod-web, uat-db, dev-middleware. Flat rather
  # than web.prod.<zone>, because a flat label is what the Ansible inventory and
  # the app env files already expect and because one zone is easier to destroy.
  instance_records = merge(
    var.enable_linux_bastion ? { "bastion" = local.linux_bastion_private_ip } : {},
    local.ring_dns_records,
    local.ansible_dns_records,
  )
}

#############################
# Connection details file (written on apply)
#############################

locals {
  # Grouped by ring so the file reads the way the estate is shaped. Every entry
  # carries the same attribute set — concat()/the template both require a
  # uniform object type, and the infrastructure hosts have no Role or AZ, so
  # they get synthetic values rather than being left out.
  conn_admin_hosts = concat(
    var.enable_linux_bastion ? [{
      name        = "${var.base_name}-bastion-${local.stack_suffix}"
      instance_id = local.linux_bastion_instance_id
      subnet_id   = module.network.public_subnet_ids[0]
      az          = ""
      private_ip  = local.linux_bastion_private_ip
      public_ip   = local.linux_bastion_public_ip
      username    = "ubuntu"
      role        = "bastion"
    }] : [],
    var.enable_ansible_control ? [{
      name        = "${var.base_name}-ansible-control-${local.stack_suffix}"
      instance_id = module.ansible_control[0].instance_id
      subnet_id   = module.network.management_subnet_ids[0]
      az          = ""
      private_ip  = module.ansible_control[0].private_ip
      public_ip   = ""
      username    = "ubuntu"
      role        = "ansible-control"
    }] : [],
  )

  conn_rings = [
    for e in var.environments : {
      name    = e.name
      cidr    = module.network.environment_cidrs[e.name]
      subnets = module.network.environment_subnet_cidrs[e.name]
      hosts = [
        for t in var.tiers : {
          name        = local.ring_instances["${e.name}-${t}"].name
          tier        = t
          instance_id = local.ring_instances["${e.name}-${t}"].instance_id
          subnet_id   = local.ring_instances["${e.name}-${t}"].subnet_id
          az          = local.ring_instances["${e.name}-${t}"].az
          private_ip  = local.ring_instances["${e.name}-${t}"].private_ip
          username    = local.ring_instances["${e.name}-${t}"].username
          role        = local.ring_instances["${e.name}-${t}"].role
        }
      ]
    }
  ]
}

resource "local_file" "connection_details" {
  filename = "${path.root}/connection-details.txt"

  content = templatefile("${path.module}/templates/connection-details.tftpl", {
    region           = var.aws_region
    estate_tag       = try(var.tags["Environment"], "")
    ssh_key_path     = module.keypair.private_key_path
    vpc_cidr         = module.network.vpc_cidr
    shared_cidrs     = module.network.shared_cidrs
    admin_hosts      = local.conn_admin_hosts
    rings            = local.conn_rings
    tiers            = var.tiers
    linux_bastion_ip = var.enable_linux_bastion ? local.linux_bastion_public_ip : ""
    zone_name        = var.private_dns_zone_name
  })
}
