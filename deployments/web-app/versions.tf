terraform {
  required_version = ">= 1.5"

  required_providers {
    aws    = { source = "hashicorp/aws", version = "~> 5.0" }
    tls    = { source = "hashicorp/tls", version = "~> 4.0" }
    local  = { source = "hashicorp/local", version = "~> 2.4" }
    random = { source = "hashicorp/random", version = "~> 3.6" }
  }

  # State is local to THIS deployment directory. Each deployment under
  # deployments/ owns an independent state file, so they can be applied and
  # destroyed without touching each other.
  backend "local" {
    path = "terraform.tfstate"
  }
}
