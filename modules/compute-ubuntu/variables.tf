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
  description = "Primary trusted range. Instances accept all inbound from it; anything else is dropped by the default deny. Normally the whole VPC CIDR — but it is only ever read by the security group below, so a caller that wants a narrower blast radius can pass a sub-range instead. examples/multi-environment-ring-fencing does exactly that: each environment ring gets its own supernet here, which is what stops PROD talking to DEV."
  type        = string
}

variable "trusted_cidrs" {
  description = "Additional ranges allowed all-inbound alongside vpc_cidr. Default [] makes the ingress rule byte-identical to passing vpc_cidr alone, so existing deployments see no diff. The ring-fenced estate uses it to re-admit the shared public and management subnets after narrowing vpc_cidr — without it the bastion could not SSH in and Ansible could not reach the hosts."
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
  description = "Default instance type for Ubuntu hosts that set no instance_type."
  type        = string
  default     = "t3.medium"
}

variable "root_volume_size" {
  description = "Root volume size in GiB."
  type        = number
  default     = 30
}

variable "hosts" {
  description = <<-EOT
    Ubuntu hosts keyed by a stable host key, as in the Azure lab (decision 6).
    The key is the instance's Terraform identity, its Name tag
    ("<name_prefix>-<key><suffix>") and its DNS record, so adding, removing or
    reordering one host never touches another. modules/estate resolves each
    host's subnet, size and fixed IP before calling this module.

      role          : Role tag -> role_<value> Ansible group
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
    condition     = alltrue([for k, _ in var.hosts : can(regex("^[a-z][a-z0-9-]{0,22}$", k))])
    error_message = "Host keys must be 1-23 characters: lowercase letters, digits, hyphens, starting with a letter."
  }
  validation {
    condition     = alltrue([for h in values(var.hosts) : contains(["db", "web", "middleware", "fileshare", "client"], h.role)])
    error_message = "Allowed Linux roles are: db, web, middleware, fileshare, client."
  }
}

variable "ami_ssm_parameter" {
  description = "SSM public parameter resolving to the Ubuntu AMI. Region-agnostic — no owner/name lookup or AMI pinning is needed for this distro."
  type        = string
  default     = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}
