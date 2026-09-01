###############################################################################
#  ONE-TIME STATE MIGRATION — compute-linux split into two modules
#
#  WHY THIS FILE EXISTS
#  Amazon Linux and Ubuntu used to live in a single `compute-linux` module with
#  pool-prefixed keys:
#      module.compute_linux.aws_instance.linux["amazon-1"]
#      module.compute_linux.aws_instance.linux["ubuntu-1"]
#
#  They now live in their own modules with per-module keys:
#      module.compute_amazonlinux[0].aws_instance.amazonlinux["1"]
#      module.compute_ubuntu[0].aws_instance.ubuntu["1"]
#
#  Terraform treats a changed resource address as "destroy the old, create the
#  new". WITHOUT this file, `terraform apply` would DESTROY AND REBUILD every
#  Amazon Linux and Ubuntu instance — new instance IDs, new private IPs, and a
#  full Ansible reconverge.
#
#  `moved` blocks tell Terraform the resources are the same ones under a new
#  address, so they are preserved. The plan should then show only IN-PLACE
#  updates (Name tag and security-group id change; the SG itself is replaced,
#  which is an in-place update on the instance).
#
#  ------------------------------------------------------------------------
#  THESE BLOCKS MATCH THE CURRENT terraform.tfvars:
#      amazon_linux_server_roles = ["db", "web"]           -> keys 1, 2
#      ubuntu_server_roles       = ["db", "web", "client"] -> keys 1, 2, 3
#
#  If your role lists are a DIFFERENT LENGTH, add or remove blocks to match —
#  one per server, numbered in list order. A `moved` block naming a key that
#  does not exist is an error, so keep these in sync with the lists.
#  ------------------------------------------------------------------------
#
#  HOW TO USE
#    1. terraform plan      # expect NO destroy/create of instances
#    2. terraform apply
#    3. DELETE THIS FILE — the migration is recorded in state and the blocks
#       are dead weight afterwards.
#
#  ALTERNATIVE: if you would rather not keep this file at all, run the
#  equivalent CLI commands once and skip straight to step 3:
#    terraform state mv 'module.compute_linux.aws_instance.linux["amazon-1"]' \
#                       'module.compute_amazonlinux[0].aws_instance.amazonlinux["1"]'
#    ...one per instance...
#
#  NOT MIGRATED ON PURPOSE: the old shared security group
#  (module.compute_linux.aws_security_group.linux) becomes TWO new groups, so
#  there is no 1:1 mapping. Terraform creates both and updates each instance's
#  vpc_security_group_ids in place — no instance replacement.
###############################################################################

# --- Amazon Linux ------------------------------------------------------------
moved {
  from = module.compute_linux.aws_instance.linux["amazon-1"]
  to   = module.compute_amazonlinux[0].aws_instance.amazonlinux["1"]
}

moved {
  from = module.compute_linux.aws_instance.linux["amazon-2"]
  to   = module.compute_amazonlinux[0].aws_instance.amazonlinux["2"]
}

# --- Ubuntu ------------------------------------------------------------------
moved {
  from = module.compute_linux.aws_instance.linux["ubuntu-1"]
  to   = module.compute_ubuntu[0].aws_instance.ubuntu["1"]
}

moved {
  from = module.compute_linux.aws_instance.linux["ubuntu-2"]
  to   = module.compute_ubuntu[0].aws_instance.ubuntu["2"]
}

moved {
  from = module.compute_linux.aws_instance.linux["ubuntu-3"]
  to   = module.compute_ubuntu[0].aws_instance.ubuntu["3"]
}
