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
  description = "VPC CIDR. SLES instances accept all inbound from this range; non-VPC inbound is dropped by the default deny."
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

variable "instance_type" {
  description = "Instance type for all SLES servers (every major release)."
  type        = string
  default     = "t3.medium"
}

variable "root_volume_size" {
  description = "Root volume size in GiB for SLES servers."
  type        = number
  default     = 30
}

#############################
# Per-major-release role lists
#############################
# An EMPTY list means that release is not deployed; otherwise 1-10 entries, one
# per server. This lets you run SLES 15 only, SLES 16 only, or both, without
# extra enable flags.

variable "hosts" {
  description = <<-EOT
    SLES hosts keyed by a stable host key, as in the Azure lab (decision 6).
    The key is the instance's Terraform identity, its Name tag
    ("<name_prefix>-<key><suffix>") and its DNS record, so adding, removing or
    reordering one host never touches another. modules/estate resolves each
    host's subnet, size and fixed IP before calling this module.

      role          : Role tag -> role_<value> Ansible group
      subnet_id     : subnet to launch into
      os_version    : 15 | 16 (required) -> OSVersion tag and which AMI pool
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
    condition     = alltrue([for h in values(var.hosts) : contains(["15", "16"], h.os_version)])
    error_message = "SLES os_version must be one of 15, 16."
  }
}

#############################
# AMI resolution
#############################
# SLES has no AWS-published SSM public parameter, so each release is either
# pinned explicitly or discovered by owner + name pattern. See the data source
# comment in main.tf for the full variant list and the BYOS caveat.

variable "sles_ami_owners" {
  description = "AWS account IDs (or aliases) that publish the SLES AMIs. VERIFIED: 013907871322 is SUSE's public-cloud publisher account (confirmed in eu-west-3, both releases)."
  type        = list(string)
  default     = ["013907871322"]
}

variable "sles15_ami_id" {
  description = "Explicit SLES 15 AMI ID. When set it is used verbatim and the lookup is skipped for that pool."
  type        = string
  default     = ""
}

variable "sles16_ami_id" {
  description = "Explicit SLES 16 AMI ID. When set it is used verbatim and the lookup is skipped for that pool."
  type        = string
  default     = ""
}

variable "sles15_ami_name_filter" {
  description = <<-DESC
    Name glob for the SLES 15 SP7 AMI. VERIFIED against eu-west-3.

    Selects the GENERAL PURPOSE PAYG image and excludes every other variant:
      suse-sles-15-sp7-vYYYYMMDD-hvm-ssd-x86_64            <- SELECTED
      suse-sles-15-sp7-vYYYYMMDD-ecs-hvm-ssd-x86_64        excluded (ECS-optimised)
      suse-sles-15-sp7-chost-byos-vYYYYMMDD-hvm-ssd-x86_64 excluded (container host, BYOS)
      suse-sles-15-sp7-sapcal-vYYYYMMDD-hvm-ssd-x86_64     excluded (SAP appliance)

    The '????????' matches the 8-digit date and nothing else. Replacing it with
    '*' would also match the '-ecs-' variant and could silently select the wrong
    image. DO NOT "simplify" it.

    Change 'sp7' here to target a different service pack.
  DESC
  type        = string
  default     = "suse-sles-15-sp7-v????????-hvm-ssd-x86_64"
}

variable "sles16_ami_name_filter" {
  description = <<-DESC
    Name glob for the SLES 16 AMI. VERIFIED against eu-west-3.

    NOTE THE DIFFERENT SCHEME: SLES 16 uses a point release ("16-0") where
    SLES 15 uses a service pack ("15-sp7"). Same four variants, same rules:
      suse-sles-16-0-vYYYYMMDD-hvm-ssd-x86_64            <- SELECTED
      suse-sles-16-0-vYYYYMMDD-ecs-hvm-ssd-x86_64        excluded (ECS-optimised)
      suse-sles-16-0-chost-byos-vYYYYMMDD-hvm-ssd-x86_64 excluded (container host, BYOS)
      suse-sles-16-0-sapcal-vYYYYMMDD-hvm-ssd-x86_64     excluded (SAP appliance)

    Change '16-0' to '16-1' etc. for a later point release.
  DESC
  type        = string
  default     = "suse-sles-16-0-v????????-hvm-ssd-x86_64"
}
