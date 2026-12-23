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

variable "trusted_cidrs" {
  description = "Additional ranges allowed all-inbound alongside vpc_cidr. Default [] makes the ingress rule identical to passing vpc_cidr alone, so existing deployments see no diff. The ring-fenced estate uses it to re-admit the shared public and management subnets after narrowing vpc_cidr to one ring."
  type        = list(string)
  default     = []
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

variable "hosts" {
  description = <<-EOT
    RHEL hosts keyed by a stable host key, as in the Azure lab (decision 6).
    The key is the instance's Terraform identity, its Name tag
    ("<name_prefix>-<key><suffix>") and its DNS record, so adding, removing or
    reordering one host never touches another. modules/estate resolves each
    host's subnet, size and fixed IP before calling this module.

      role          : Role tag -> role_<value> Ansible group
      subnet_id     : subnet to launch into
      os_version    : 8 | 9 | 10 (required) -> OSVersion tag and which AMI pool
      instance_type : optional; null uses var.instance_type
      private_ip    : optional fixed private IP; null lets AWS assign one
      tags          : optional extra tags (the contract tags always win)
  EOT
  type = map(object({
    role          = string
    subnet_id     = string
    os_version    = string
    instance_type = optional(string)
    private_ip    = optional(string)
    tags          = optional(map(string), {})
  }))
  default = {}

  validation {
    condition     = alltrue([for k, _ in var.hosts : can(regex("^[a-z][a-z0-9-]{0,22}$", k))])
    error_message = "Host keys must be 1-23 characters: lowercase letters, digits, hyphens, starting with a letter."
  }
  validation {
    condition     = alltrue([for h in values(var.hosts) : contains(["db", "web", "middleware", "fileshare", "client"], h.role)])
    error_message = "Allowed Linux roles are: db, web, middleware, fileshare, client."
  }
  validation {
    condition     = alltrue([for h in values(var.hosts) : contains(["8", "9", "10"], h.os_version)])
    error_message = "RHEL os_version must be one of 8, 9, 10."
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
