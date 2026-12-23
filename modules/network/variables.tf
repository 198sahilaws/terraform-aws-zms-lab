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
  description = "CIDR block for the VPC."
  type        = string
  default     = "10.0.0.0/16"
}

variable "availability_zones" {
  description = "Explicit list of AZs to use. If empty, the first two AZs available in the region are selected automatically."
  type        = list(string)
  default     = []
}

variable "az_count" {
  description = "Number of AZs to span when availability_zones is not set explicitly."
  type        = number
  default     = 2
}

variable "public_subnet_cidrs" {
  description = "Optional explicit CIDRs for the public subnets (one per AZ). If empty, derived from vpc_cidr via cidrsubnet()."
  type        = list(string)
  default     = []
}

variable "private_app_subnet_cidrs" {
  description = "Optional explicit CIDRs for the private EC2 subnets (one per AZ). If empty, derived from vpc_cidr via cidrsubnet()."
  type        = list(string)
  default     = []
}

variable "private_eks_subnet_cidrs" {
  description = "Optional explicit CIDRs for the private EKS subnets (one per AZ). If empty, derived from vpc_cidr via cidrsubnet()."
  type        = list(string)
  default     = []
}

variable "management_subnet_cidrs" {
  description = "Optional explicit CIDRs for the private management subnets (one per AZ; hosts the Ansible control node). If empty, derived from vpc_cidr via cidrsubnet()."
  type        = list(string)
  default     = []
}

variable "extra_subnets" {
  description = <<-EOT
    Private subnets beyond the four tiers, keyed by name (the Azure lab's
    extra_subnets; web-app-adds uses client, infra and ansible-management).
    Like private-app, each is one subnet per AZ, routed through that AZ's NAT
    gateway. Give exactly one of:
      offset : /24 number of the FIRST AZ's subnet; AZ n gets offset + n - 1
               (offset 40 -> 10.x.40.0/24, 10.x.41.0/24)
      cidrs  : explicit CIDRs, one per AZ, in AZ order
  EOT
  type = map(object({
    offset = optional(number)
    cidrs  = optional(list(string))
  }))
  default = {}

  validation {
    condition     = alltrue([for n in keys(var.extra_subnets) : can(regex("^[a-z][a-z0-9-]{1,20}$", n)) && !contains(["public", "private-app", "private-k8s", "private-eks", "management"], n)])
    error_message = "extra_subnets names must be 2-21 lowercase letters, digits or hyphens, start with a letter, and not reuse a tier name (public, private-app, private-k8s, management)."
  }
  validation {
    condition     = alltrue([for s in values(var.extra_subnets) : (s.offset == null) != (s.cidrs == null)])
    error_message = "Each extra_subnets entry needs exactly one of offset or cidrs."
  }
  validation {
    condition     = alltrue([for s in values(var.extra_subnets) : s.offset == null || (floor(coalesce(s.offset, 0)) == coalesce(s.offset, 0) && coalesce(s.offset, 0) >= 1 && coalesce(s.offset, 0) <= 250)])
    error_message = "extra_subnets offsets must be whole numbers from 1 to 250. Collisions with the tiers (0, 10, 20, 30 and up) are caught at plan time with the subnet names."
  }
}

variable "map_public_ip_on_launch" {
  description = "Whether instances launched into the public subnets receive a public IP automatically."
  type        = bool
  default     = true
}

variable "enable_nat_gateway" {
  description = "Whether to create NAT gateways and the private->NAT default routes."
  type        = bool
  default     = true
}

variable "single_nat_gateway" {
  description = "When true, create a single shared NAT gateway instead of one per AZ (cost saving, lower availability)."
  type        = bool
  default     = false
}

variable "eks_subnet_tags" {
  description = "Extra tags applied only to the private EKS subnets (e.g. kubernetes.io/role/internal-elb)."
  type        = map(string)
  default = {
    "kubernetes.io/role/internal-elb" = "1"
  }
}

variable "interface_endpoints" {
  description = "List of AWS service short names to create interface VPC endpoints for (keeps SSM traffic off the internet)."
  type        = list(string)
  default     = ["ssm", "ssmmessages", "ec2messages", "ec2"]
}

variable "enable_s3_gateway_endpoint" {
  description = "Whether to create the S3 gateway VPC endpoint (used by SSM Distributor artifacts)."
  type        = bool
  default     = true
}

variable "interface_endpoint_prerequisites" {
  description = "IDs the interface endpoints must wait for. The estate passes its domain-controller subnet CIDR reservations here, so the endpoints' network interfaces (which take addresses in the private-app subnets) cannot grab a fixed DC address before it is reserved."
  type        = list(string)
  default     = []
}
