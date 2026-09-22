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
  description = "Primary trusted range. Instances accept all inbound from it; anything else is dropped by the default deny. Normally the whole VPC CIDR — but it is only ever read by the security group below, so a caller that wants a narrower blast radius can pass a sub-range instead. deployments/multi-environment-ring-fencing does exactly that: each environment ring gets its own supernet here, which is what stops PROD talking to DEV."
  type        = string
}

variable "trusted_cidrs" {
  description = "Additional ranges allowed all-inbound alongside vpc_cidr. Default [] makes the ingress rule byte-identical to passing vpc_cidr alone, so existing deployments see no diff. The ring-fenced estate uses it to re-admit the shared public and management subnets after narrowing vpc_cidr — without it the bastion could not SSH in and Ansible could not reach the hosts."
  type        = list(string)
  default     = []
}

variable "name_by_role" {
  description = "Name instances \"{name_prefix}-{role}\" instead of \"{name_prefix}-ubuntu-{index}\". Only safe when every role value is unique, which a precondition on the instance enforces. Intended for topologies with exactly one host per role, where \"zms-ring-prod-web\" is far more useful than \"zms-ring-prod-ubuntu-1\". The for_each KEY is unchanged either way, so flipping this renames in place — it does not replace instances."
  type        = bool
  default     = false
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
  description = "Instance type for all Ubuntu servers."
  type        = string
  default     = "t3.medium"
}

variable "root_volume_size" {
  description = "Root volume size in GiB."
  type        = number
  default     = 30
}

variable "ubuntu_server_roles" {
  description = "One entry per Ubuntu server (list length = count, 1-10). Lowercase role becomes the Role tag and the role_<value> Ansible group. Allowed: db, web, middleware, fileshare, client."
  type        = list(string)
  default     = ["db", "web"]

  validation {
    condition     = length(var.ubuntu_server_roles) <= 10
    error_message = "ubuntu_server_roles must contain at most 10 entries."
  }
  validation {
    condition     = alltrue([for r in var.ubuntu_server_roles : contains(["db", "web", "middleware", "fileshare", "client"], r)])
    error_message = "Allowed Linux roles are: db, web, middleware, fileshare, client."
  }
}

variable "ami_ssm_parameter" {
  description = "SSM public parameter resolving to the Ubuntu AMI. Region-agnostic — no owner/name lookup or AMI pinning is needed for this distro."
  type        = string
  default     = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}
