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

variable "vpc_id" {
  description = "ID of the VPC."
  type        = string
}

variable "vpc_cidr" {
  description = "VPC CIDR. RHEL instances accept all inbound from this range; non-VPC inbound is dropped by the default deny."
  type        = string
}

variable "subnet_ids" {
  description = "Private EC2 subnet IDs, one per AZ. Servers are round-robined across these (i.e. across AZs)."
  type        = list(string)
}

variable "key_name" {
  description = "EC2 key pair name for SSH access (the shared generated key)."
  type        = string
}

variable "iam_instance_profile" {
  description = "IAM instance profile name granting SSM access."
  type        = string
  default     = null
}

variable "kms_key_id" {
  description = "KMS key ARN/ID for root volume encryption. Null uses the account default EBS key."
  type        = string
  default     = null
}

variable "aws_region" {
  description = "Region name, used to build the SSM agent RPM URL in user_data."
  type        = string
}

variable "instance_type" {
  description = "Instance type for all RHEL servers (every major version)."
  type        = string
  default     = "t3.medium"
}

variable "root_volume_size" {
  description = "Root volume size in GiB for RHEL servers."
  type        = number
  default     = 30
}

#############################
# Per-major-version role lists
#############################
# An EMPTY list means that major version is not deployed; otherwise 1-10 entries,
# one per server. This lets you run any combination of RHEL 8 / 9 / 10 without
# extra enable flags.

variable "rhel8_server_roles" {
  description = "One entry per RHEL 8 server. Empty = do not deploy RHEL 8; otherwise 1-10 entries. Allowed roles: db, web, middleware, fileshare, client."
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.rhel8_server_roles) == 0 || (length(var.rhel8_server_roles) >= 1 && length(var.rhel8_server_roles) <= 10)
    error_message = "rhel8_server_roles must contain at most 10 entries (empty = not deployed)."
  }
  validation {
    condition     = alltrue([for r in var.rhel8_server_roles : contains(["db", "web", "middleware", "fileshare", "client"], r)])
    error_message = "Allowed RHEL roles are: db, web, middleware, fileshare, client."
  }
}

variable "rhel9_server_roles" {
  description = "One entry per RHEL 9 server. Empty = do not deploy RHEL 9; otherwise 1-10 entries. Allowed roles: db, web, middleware, fileshare, client."
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.rhel9_server_roles) == 0 || (length(var.rhel9_server_roles) >= 1 && length(var.rhel9_server_roles) <= 10)
    error_message = "rhel9_server_roles must contain at most 10 entries (empty = not deployed)."
  }
  validation {
    condition     = alltrue([for r in var.rhel9_server_roles : contains(["db", "web", "middleware", "fileshare", "client"], r)])
    error_message = "Allowed RHEL roles are: db, web, middleware, fileshare, client."
  }
}

variable "rhel10_server_roles" {
  description = "One entry per RHEL 10 server. Empty = do not deploy RHEL 10; otherwise 1-10 entries. Allowed roles: db, web, middleware, fileshare, client."
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.rhel10_server_roles) == 0 || (length(var.rhel10_server_roles) >= 1 && length(var.rhel10_server_roles) <= 10)
    error_message = "rhel10_server_roles must contain at most 10 entries (empty = not deployed)."
  }
  validation {
    condition     = alltrue([for r in var.rhel10_server_roles : contains(["db", "web", "middleware", "fileshare", "client"], r)])
    error_message = "Allowed RHEL roles are: db, web, middleware, fileshare, client."
  }
}

#############################
# AMI resolution
#############################
# RHEL has no AWS-published SSM public parameter, so each major version is either
# pinned explicitly or discovered by owner + name pattern. See the data source
# comment in main.tf for how to verify these for your region, and for the
# PAYG (Hourly2) vs BYOS (Access2) licensing distinction.

variable "rhel_ami_owners" {
  description = "AWS account IDs publishing the RHEL AMIs. Default is Red Hat's commercial-region publisher account. VERIFY for your region/partition before first use."
  type        = list(string)
  default     = ["309956199498"]
}

variable "rhel8_ami_id" {
  description = "Explicit RHEL 8 AMI ID. When set it is used verbatim and the lookup is skipped. Empty auto-discovers the newest matching image."
  type        = string
  default     = ""
}

variable "rhel9_ami_id" {
  description = "Explicit RHEL 9 AMI ID. When set it is used verbatim and the lookup is skipped."
  type        = string
  default     = ""
}

variable "rhel10_ami_id" {
  description = "Explicit RHEL 10 AMI ID. When set it is used verbatim and the lookup is skipped."
  type        = string
  default     = ""
}

variable "rhel8_ami_name_filter" {
  description = "Name glob used to discover the RHEL 8 AMI when rhel8_ami_id is empty. Hourly2 = pay-as-you-go; swap for Access2 to use BYOS images."
  type        = string
  default     = "RHEL-8.*_HVM-*-x86_64-*-Hourly2-GP*"
}

variable "rhel9_ami_name_filter" {
  description = "Name glob used to discover the RHEL 9 AMI when rhel9_ami_id is empty."
  type        = string
  default     = "RHEL-9.*_HVM-*-x86_64-*-Hourly2-GP*"
}

variable "rhel10_ami_name_filter" {
  description = "Name glob used to discover the RHEL 10 AMI when rhel10_ami_id is empty. RHEL 10 is recent; verify the naming in your region."
  type        = string
  default     = "RHEL-10.*_HVM-*-x86_64-*-Hourly2-GP*"
}
