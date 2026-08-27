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
  description = "VPC CIDR. Instances accept all inbound from this range; non-VPC inbound is dropped by the default deny."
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
  description = "Instance type for all Amazon Linux servers."
  type        = string
  default     = "t3.medium"
}

variable "root_volume_size" {
  description = "Root volume size in GiB."
  type        = number
  default     = 30
}

variable "amazon_linux_server_roles" {
  description = "One entry per Amazon Linux server (list length = count, 2-10). Lowercase role becomes the Role tag and the role_<value> Ansible group. Allowed: db, web, fileshare, client."
  type        = list(string)
  default     = ["db", "web"]

  validation {
    condition     = length(var.amazon_linux_server_roles) >= 2 && length(var.amazon_linux_server_roles) <= 10
    error_message = "Provide between 2 and 10 amazon_linux_server_roles."
  }
  validation {
    condition     = alltrue([for r in var.amazon_linux_server_roles : contains(["db", "web", "fileshare", "client"], r)])
    error_message = "Allowed Linux roles are: db, web, fileshare, client."
  }
}

variable "ami_ssm_parameter" {
  description = "SSM public parameter resolving to the Amazon Linux AMI. Region-agnostic — no owner/name lookup or AMI pinning is needed for this distro."
  type        = string
  default     = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}
