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
  description = "VPC CIDR (informational / for any VPC-scoped rules)."
  type        = string
}

variable "subnet_id" {
  description = "Management (private) subnet ID to launch the control node into (no public IP)."
  type        = string
}

variable "key_name" {
  description = "EC2 key pair name for admin SSH to the control node."
  type        = string
}

variable "ami_ssm_parameter" {
  description = "SSM public parameter resolving to the control-node AMI (default Ubuntu 24.04)."
  type        = string
  default     = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

variable "instance_type" {
  description = "Instance type for the control node."
  type        = string
  default     = "t3.medium"
}

variable "root_volume_size" {
  description = "Root EBS volume size in GiB."
  type        = number
  default     = 20
}

variable "kms_key_id" {
  description = "KMS key ARN/ID for EBS encryption. Null uses the account default EBS key."
  type        = string
  default     = null
}

variable "attach_secrets_policy" {
  description = "Attach the scoped secretsmanager:GetSecretValue policy for secret_arn. Plan-known flag (the ARN itself resolves at apply time). Set false for standalone use without secrets."
  type        = bool
  default     = true
}

variable "aws_region" {
  description = "AWS region, injected into the control node so it can resolve Secrets Manager / inventory."
  type        = string
}

variable "secret_arn" {
  description = "ARN of the consolidated Ansible credentials secret the control node may read."
  type        = string
  default     = ""
}

variable "secret_name" {
  description = "Name of the consolidated Ansible credentials secret, injected into /etc/ansible at build time."
  type        = string
  default     = ""
}

variable "estate_tag" {
  description = "Value of this estate's Environment tag. Injected into /etc/ansible/estate.env as ANSIBLE_ESTATE so the aws_ec2 dynamic inventory discovers only THIS deployment's instances. Empty falls back to a '*' wildcard, i.e. the pre-isolation behaviour."
  type        = string
  default     = ""
}

variable "control_repo_url" {
  description = "Git URL of the Ansible repo the control node clones to /opt/control-repo and pushes from. Empty installs Ansible but configures no automation."
  type        = string
  default     = ""
}

variable "control_repo_branch" {
  description = "Branch of control_repo_url the control node tracks."
  type        = string
  default     = "main"
}

variable "reconverge_minutes" {
  description = "How often the control node converges the estate (ansible-estate.timer, OnUnitActiveSec). The repo refresh and self-converge (ansible-bootstrap.timer) runs at half that interval, minimum 5 minutes (60 -> 60/30, the Ansible repo's own defaults). Applied as systemd drop-ins written by cloud-init, so the unit files in the Ansible repo stay unchanged. Part of user_data: changing it rebuilds the control node. Same variable and default as the Azure lab."
  type        = number
  default     = 60

  validation {
    condition     = var.reconverge_minutes == floor(var.reconverge_minutes) && var.reconverge_minutes >= 15 && var.reconverge_minutes <= 1440
    error_message = "reconverge_minutes must be a whole number from 15 to 1440."
  }
}
