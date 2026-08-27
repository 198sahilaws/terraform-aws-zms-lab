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

variable "instance_type" {
  description = "Instance type for all SLES servers."
  type        = string
  default     = "t3.medium"
}

variable "root_volume_size" {
  description = "Root volume size in GiB for SLES servers."
  type        = number
  default     = 30
}

variable "sles_server_roles" {
  description = "One entry per SLES server (list length = count, 2-10). Lowercase role becomes the Role tag and the role_<value> Ansible group. Allowed: db, web, fileshare, client. e.g. [\"db\", \"web\"]."
  type        = list(string)
  default     = ["db", "web"]

  validation {
    condition     = length(var.sles_server_roles) >= 2 && length(var.sles_server_roles) <= 10
    error_message = "Provide between 2 and 10 sles_server_roles."
  }
  validation {
    condition     = alltrue([for r in var.sles_server_roles : contains(["db", "web", "fileshare", "client"], r)])
    error_message = "Allowed SLES roles are: db, web, fileshare, client."
  }
}

#############################
# AMI resolution
#############################
# SLES has no AWS-published SSM public parameter, so the AMI is either pinned
# explicitly or discovered by owner + name pattern. See the data source comment
# in main.tf for how to verify the values below for your region.

variable "sles_ami_id" {
  description = "Explicit SLES AMI ID. When set, it is used verbatim and the owner/name lookup is skipped entirely (deterministic, no drift). Leave empty to auto-discover the newest matching image."
  type        = string
  default     = ""
}

variable "sles_ami_owners" {
  description = "AWS account IDs (or aliases) that publish the SLES AMIs. Default is SUSE's public-cloud publisher account. VERIFY for your region before first use."
  type        = list(string)
  default     = ["013907871322"]
}

variable "sles_ami_name_filter" {
  description = "Name glob used to find the SLES AMI when sles_ami_id is empty. Adjust for a different service pack or architecture."
  type        = string
  default     = "suse-sles-15-sp7-v*-hvm-ssd-x86_64"
}
