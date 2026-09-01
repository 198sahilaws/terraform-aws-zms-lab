# Provider requirements for the estate composition module.
#
# NOTE: no `backend` block and no `provider` block here — a reusable module must
# declare only which providers it NEEDS. Each root module under deployments/
# owns its own backend and its own configured `provider "aws"`, which is what
# lets the three deployments hold three independent state files.
terraform {
  required_version = ">= 1.5"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.4"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}
