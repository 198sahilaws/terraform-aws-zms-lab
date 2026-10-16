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
  description = "One entry per Windows server (list length = count, 1-10). Each lowercase value becomes the Role tag and the role_<value> inventory group (e.g. [\"dc\", \"web\"]). Allowed Windows roles: dc (forest root), adc (additional writable DC), rodc (read-only DC), fileshare, web, client. The first three also get Domain_Controller=Enabled. The FIRST entry must be \"dc\". Round-robined across AZs by list order."
  type        = list(string)
  default     = ["dc", "web"]

  validation {
    condition     = length(var.windows_server_roles) <= 10
    error_message = "windows_server_roles must contain at most 10 entries."
  }

  validation {
    # ADDED 2026-10-15. deployments/custom/variables.tf already carried this
    # check; the module did not, so anyone calling the module directly — or the
    # adds deployment, which hardcodes its list here rather than passing a
    # variable through custom's validation — could set a role the estate has no
    # meaning for. The cost is not a failed apply but a silently useless host:
    # the Role tag becomes an inventory group (role_<value>) that no playbook in
    # ZMS-AWS-Ansible-2 targets, so the instance boots, joins nothing, and is
    # configured by the package baseline alone.
    #
    # Mirrors the Linux precedent at modules/compute-amazonlinux/variables.tf.
    # Keep this list, the one in deployments/custom/variables.tf, and the
    # description above in step.
    condition     = alltrue([for r in var.windows_server_roles : contains(["dc", "adc", "rodc", "fileshare", "web", "client"], r)])
    error_message = "Allowed Windows roles are: dc, adc, rodc, fileshare, web, client."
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
