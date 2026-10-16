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

# REMOVED 2026-10-15: `repo_volume_size`. The volume it sized was attached and
# never mounted; see the note in main.tf. The control repo lives on the root
# volume at /opt/control-repo, so size it with `root_volume_size` instead.

variable "kms_key_id" {
  description = "KMS key ARN/ID for EBS encryption. Null uses the account default EBS key."
  type        = string
  default     = null
}

variable "attach_secrets_policy" {
  description = "Attach the scoped secretsmanager:GetSecretValue policy for secret_arn. Plan-known flag (the ARN itself resolves at apply time). Defaults FALSE so that standalone use — no secret_arn — works out of the box; set true (and pass a secret_arn) when the caller wires in the secrets module. Both estate modules do."
  type        = bool
  default     = false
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
  description = "Git URL the control node clones to /opt/control-repo at bootstrap. Empty is a supported state: the bootstrap script logs it and disables its own retry timer, so the node comes up with no Ansible automation."
  type        = string
  default     = ""
}

variable "control_repo_branch" {
  description = "Branch the control repo is cloned at and reset --hard to on every bootstrap run."
  type        = string
  default     = "main"
}

variable "reconverge_minutes" {
  description = "Self-converge interval in minutes, injected into the node for the control repo's own reconverge automation. Not ansible-pull: the control node PUSHES to the estate."
  type        = number
  default     = 15
}
