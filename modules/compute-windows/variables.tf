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

variable "admin_secret_id" {
  description = "ARN of the secret holding only the Windows admin password (modules/windows-credential). The first-boot script reads it with the instance role; the password itself is never in user-data."
  type        = string
}

variable "aws_region" {
  description = "Region of admin_secret_id."
  type        = string
}

variable "instance_type" {
  description = "Default instance type for Windows hosts that set no instance_type."
  type        = string
  default     = "t3.medium"
}

variable "root_volume_size" {
  description = "Root volume size in GiB for Windows servers."
  type        = number
  default     = 50
}

variable "hosts" {
  description = <<-EOT
    Windows hosts keyed by a stable host key, as in the Azure lab (decision 6).
    The key is the instance's Terraform identity, its Name tag
    ("<name_prefix>-<key><suffix>") and its DNS record, so adding, removing or
    reordering one host never touches another. Keys are at most 8 characters,
    as in the Azure lab, where the key is also the Windows computer name
    ("<prefix>-<key>", 15-character limit). modules/estate resolves each host's
    subnet, size and fixed IP before calling this module; it gives dc, adc and
    rodc a fixed IP unless the host sets one.

      role          : dc (forest root) | adc (additional writable DC) |
                      rodc | fileshare | web | client -> Role tag and the
                      role_<value> Ansible group. dc, adc and rodc also get
                      Domain_Controller=Enabled.
      subnet_id     : subnet to launch into
      instance_type : optional; null uses var.instance_type
      private_ip    : optional fixed private IP; null lets AWS assign one
      tags          : optional extra tags (the contract tags always win)
  EOT
  type = map(object({
    role          = string
    subnet_id     = string
    instance_type = optional(string)
    private_ip    = optional(string)
    tags          = optional(map(string), {})
  }))
  default = {}

  validation {
    condition     = alltrue([for k, _ in var.hosts : can(regex("^[a-z][a-z0-9-]{0,7}$", k))])
    error_message = "Windows host keys must be 1-8 characters: lowercase letters, digits, hyphens, starting with a letter."
  }
  validation {
    condition     = alltrue([for h in values(var.hosts) : contains(["dc", "adc", "rodc", "fileshare", "web", "client"], h.role)])
    error_message = "Allowed Windows roles are: dc, adc, rodc, fileshare, web, client."
  }
  validation {
    # windows-adds.yml builds a forest on EVERY role_dc host, so a second dc
    # would build a second, separate forest with the same name.
    condition     = length(var.hosts) == 0 || length([for h in values(var.hosts) : h if h.role == "dc"]) == 1
    error_message = "Exactly one Windows host must have role dc. A second dc would build a second forest; use adc for an additional writable DC."
  }
  validation {
    condition     = length([for h in values(var.hosts) : h if h.role == "adc"]) <= 1 && length([for h in values(var.hosts) : h if h.role == "rodc"]) <= 1
    error_message = "At most one adc and one rodc (each takes a fixed IP from dc_ip_host_numbers)."
  }
}

variable "windows_ami_ssm_parameter" {
  description = "SSM public parameter resolving to the Windows AMI (default Windows Server 2022)."
  type        = string
  default     = "/aws/service/ami-windows-latest/Windows_Server-2022-English-Full-Base"
}

variable "ad_domain_name" {
  description = "AD DNS domain to publish on every Windows host as the ADDomain tag, which the Ansible AD plays use as the forest to build or join. Empty (default) sets no tag and the plays fall back to safemarch.local."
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
