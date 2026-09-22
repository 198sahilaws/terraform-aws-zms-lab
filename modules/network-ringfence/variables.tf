variable "name_prefix" {
  description = "Base name (\"{prefix}-{environment}\") used to compose resource names."
  type        = string
}

variable "suffix" {
  description = "Random alphanumeric suffix appended to the end of every resource name in this module."
  type        = string
  default     = ""
}

variable "tags" {
  description = "Tags applied to every resource in this module."
  type        = map(string)
  default     = {}
}

variable "aws_region" {
  description = "AWS region, used to build VPC endpoint service names."
  type        = string
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC. Everything below is carved out of it, so it must be large enough for one supernet per environment plus the shared block — a /16 with the default newbits gives sixteen /20s, which is ample."
  type        = string
  default     = "10.90.0.0/16"
}

variable "environments" {
  description = "Ordered list of environment rings. LIST POSITION PICKS THE ADDRESS BLOCK, so appending is safe and reordering renumbers (and therefore replaces) every subnet in every ring after the moved entry. Set cidr explicitly to pin a ring to a block and escape that coupling."
  type = list(object({
    name = string
    cidr = optional(string)
  }))

  validation {
    condition     = length(var.environments) > 0
    error_message = "environments must contain at least one entry."
  }
  validation {
    condition     = length(distinct([for e in var.environments : e.name])) == length(var.environments)
    error_message = "environment names must be unique — the name is the map key for every subnet and route table in this module."
  }
  validation {
    condition     = alltrue([for e in var.environments : can(regex("^[a-z0-9]+$", e.name))])
    error_message = "environment names must be lowercase alphanumeric with no separators; they end up in subnet names, instance names and DNS labels."
  }
}

variable "tiers" {
  description = "Ordered list of application tiers. Each environment gets exactly one subnet per tier, and the ORDER here is the order of environment_subnet_ids — which is what lets the compute module's subnet_ids[idx % count] placement land role N in tier N's subnet. Reordering this reassigns every host to a different subnet."
  type        = list(string)
  default     = ["web", "middleware", "db", "client"]

  validation {
    condition     = length(distinct(var.tiers)) == length(var.tiers)
    error_message = "tier names must be unique."
  }
  validation {
    condition     = alltrue([for t in var.tiers : can(regex("^[a-z0-9-]+$", t))])
    error_message = "tier names must be lowercase alphanumeric or hyphen."
  }
}

variable "supernet_newbits" {
  description = "Bits added to the VPC prefix to carve per-environment supernets. 4 on a /16 gives /20 rings: index 0 is the shared block, 1..15 are available to environments."
  type        = number
  default     = 4
}

variable "tier_newbits" {
  description = "Bits added to a supernet prefix to carve tier subnets. 4 on a /20 gives /24 subnets, sixteen per ring."
  type        = number
  default     = 4
}

variable "management_subnet_index" {
  description = "Slot within the shared supernet used by the management subnet. Kept clear of the public subnets, which occupy slots 0..az_count-1."
  type        = number
  default     = 8
}

variable "availability_zones" {
  description = "Explicit list of AZs. Empty selects the first az_count AZs in the region."
  type        = list(string)
  default     = []
}

variable "az_count" {
  description = "Number of AZs to span when availability_zones is not set. Defaults to 1: this estate's point is horizontal separation between environments, and spreading a ring's tiers across AZs only adds cross-AZ hops between web, middleware and db. Raise it if you want the AZ dimension as well."
  type        = number
  default     = 1
}

variable "map_public_ip_on_launch" {
  description = "Whether instances launched into the public subnets receive a public IP automatically."
  type        = bool
  default     = true
}

variable "enable_nat_gateway" {
  description = "Create NAT gateways and the private->NAT default routes. Required for package installs and for the control node to clone its repo."
  type        = bool
  default     = true
}

variable "single_nat_gateway" {
  description = "Use one shared NAT gateway rather than one per AZ. True by default — a second NAT roughly doubles the standing cost of a lab that does not need the availability."
  type        = bool
  default     = true
}

variable "interface_endpoints" {
  description = "AWS service short names to create interface VPC endpoints for (keeps SSM traffic off the internet)."
  type        = list(string)
  default     = ["ssm", "ssmmessages", "ec2messages", "ec2"]
}

variable "enable_s3_gateway_endpoint" {
  description = "Create the S3 gateway VPC endpoint."
  type        = bool
  default     = true
}
