provider "aws" {
  region = var.aws_region

  # Global tags applied to every taggable resource. Resource-level
  # `merge(var.tags, { Name = ... })` calls inside the estate module add
  # per-resource names on top of these defaults.
  #
  # This reads module.naming (declared in this root), NOT module.estate — a
  # provider configuration must not depend on an output of a module it is itself
  # configuring.
  default_tags {
    tags = module.naming.tags
  }
}
