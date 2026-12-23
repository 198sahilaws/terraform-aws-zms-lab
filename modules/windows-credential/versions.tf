# Same constraints as modules/estate/versions.tf; the root modules under
# examples/ pin the exact versions in their lock files.
terraform {
  required_version = ">= 1.5"

  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.0" }
  }
}
