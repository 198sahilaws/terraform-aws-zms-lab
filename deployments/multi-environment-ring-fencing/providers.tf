provider "aws" {
  region = var.aws_region

  # Global tags applied to every taggable resource. Resource-level
  # `merge(var.tags, { Name = ... })` calls inside the estate module add
  # per-resource names, Role and AppEnv on top of these defaults.
  #
  # This reads module.naming (declared in this root), NOT module.estate — a
  # provider configuration must not depend on an output of a module it is itself
  # configuring.
  #
  # NOTE the Environment tag that lands here is the ESTATE's name, not one of the
  # PROD/UAT/DEV rings. The rings are tagged AppEnv. See main.tf for why.
  default_tags {
    tags = module.naming.tags
  }
}
