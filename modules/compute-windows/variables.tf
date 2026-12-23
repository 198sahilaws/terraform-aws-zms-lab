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
  description = "VPC CIDR; RDP is allowed from this range / the bastion only, never the internet."
  type        = string
}

variable "subnet_ids" {
  description = "Private EC2 subnet IDs, one per AZ. Servers are round-robined across these (i.e. across AZs)."
  type        = list(string)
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

variable "windows_admin_username" {
  description = "Local Windows administrator account name to ensure/create on first boot."
  type        = string
  sensitive   = true
}

variable "windows_admin_password" {
  description = "Password for the local Windows administrator account (set on first boot). No default; supply via tfvars or environment."
  type        = string
  sensitive   = true
}

variable "instance_type" {
  description = "Instance type for all Windows servers."
  type        = string
  default     = "t3.medium"
}

variable "root_volume_size" {
  description = "Root volume size in GiB for Windows servers."
  type        = number
  default     = 50
}

variable "windows_server_roles" {
  description = "One entry per Windows server (list length = count, 1-10). Each lowercase value becomes the Role tag and the role_<value> inventory group (e.g. [\"dc\", \"web\"]). Roles \"dc\" (forest root), \"adc\" (additional writable DC) and \"rodc\" (read-only DC) also get Domain_Controller=Enabled. Round-robined across AZs by list order."
  type        = list(string)
  default     = ["dc", "web"]

  validation {
    condition     = length(var.windows_server_roles) <= 10
    error_message = "windows_server_roles must contain at most 10 entries."
  }

  validation {
    # The forest-root DC must be instance 1: windows-adds.yml builds the forest
    # on role_dc and every later Windows play assumes that domain exists.
    #
    # try() is required, not decorative: HCL's || does NOT short-circuit around
    # errors, so [0] is still indexed on an empty list and raises "Invalid
    # index" before the || is ever applied. The length() guard alone is a no-op.
    condition     = length(var.windows_server_roles) == 0 || try(var.windows_server_roles[0], null) == "dc"
    error_message = "The FIRST entry of windows_server_roles must be \"dc\"."
  }
}

variable "windows_ami_ssm_parameter" {
  description = "SSM public parameter resolving to the Windows AMI (default Windows Server 2022)."
  type        = string
  default     = "/aws/service/ami-windows-latest/Windows_Server-2022-English-Full-Base"
}

variable "ad_domain_name" {
  description = "AD DNS domain to publish on every Windows host as the ADDomain tag, which the Ansible AD plays use as the forest to build or join. Empty (default) sets no tag and the plays fall back to alcor.co.in."
  type        = string
  default     = ""

  validation {
    condition     = var.ad_domain_name == "" || can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]$", var.ad_domain_name))
    error_message = "ad_domain_name must be a lowercase DNS name with at least two labels, e.g. corp.example.com."
  }
}

variable "ad_netbios_name" {
  description = "NetBIOS domain name to publish as the ADNetBIOS tag. Empty sets no tag; the Ansible play then derives it from the first label of the domain."
  type        = string
  default     = ""

  validation {
    condition     = var.ad_netbios_name == "" || can(regex("^[A-Z0-9][A-Z0-9-]{0,14}$", var.ad_netbios_name))
    error_message = "ad_netbios_name must be 1-15 uppercase letters, digits or hyphens."
  }
}
