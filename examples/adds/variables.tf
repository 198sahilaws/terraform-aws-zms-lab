#############################
# adds-deployment — operator inputs
#############################
#
# Only the knobs that legitimately vary per operator are exposed. The estate's
# SHAPE (2 DCs + 1 RODC + 1 client + 1 file server, Windows bastion, no Linux
# workloads) is fixed in main.tf. For another shape, copy this directory (README,
# Building your own shape).

#############################
# Naming & tagging
#############################

variable "name_prefix" {
  description = "Short organisation/stack prefix; first segment of every resource name."
  type        = string
  default     = "zms"
}

variable "environment" {
  description = "Second segment of every name AND the Environment tag. This tag is how the Ansible control node tells this estate apart from another one running in the same account and region — keep it unique per deployment."
  type        = string
  default     = "adds"
}

variable "project" {
  description = "Project name applied as the standard Project tag."
  type        = string
  default     = "zms-aws-lab"
}

variable "owner" {
  description = "Owning team/individual applied as the standard Owner tag."
  type        = string
  default     = "platform-team"
}

variable "cost_center" {
  description = "Cost center identifier applied as the standard CostCenter tag."
  type        = string
  default     = "engineering"
}

variable "tags" {
  description = "Arbitrary additional tags merged on top of the standard set."
  type        = map(string)
  default     = {}
}

#############################
# Region & networking
#############################

variable "aws_region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "eu-west-3"
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC. Must not overlap another deployment you intend to peer with."
  type        = string
  default     = "10.192.0.0/16"
}

variable "availability_zones" {
  description = "Explicit AZ list. Empty selects the first two AZs in the region."
  type        = list(string)
  default     = []
}

variable "enable_nat_gateway" {
  description = "Create NAT gateways and private default routes. Required — the Windows hosts need egress for Windows Update and the control node for its repo clone."
  type        = bool
  default     = true
}

variable "single_nat_gateway" {
  description = "Use one shared NAT gateway instead of one per AZ. Defaults to true: a lab AD forest does not need AZ-redundant egress, and a second NAT gateway roughly doubles the standing cost."
  type        = bool
  default     = true
}

variable "private_dns_zone_name" {
  description = "Route 53 private hosted zone. Default \"\" creates none, as in the Azure lab's adds example: the domain controllers are authoritative for the forest's DNS, and a private zone named like the forest would answer for it instead of them. Set a name that differs from ad_domain_name (e.g. adds.internal.local) if you want A records for the hosts."
  type        = string
  default     = ""
}

variable "bastion_allowed_cidrs" {
  description = "CIDRs permitted to RDP to the Windows bastion. Set to your admin IP(s); a /32 where possible."
  type        = list(string)

  validation {
    condition     = length(var.bastion_allowed_cidrs) > 0
    error_message = "Set bastion_allowed_cidrs to at least one CIDR (use a specific admin /32 where possible)."
  }
}

#############################
# Instance sizing
#############################

variable "windows_instance_type" {
  description = "Instance type for the five Windows servers (dc, adc, rodc, client, fileshare). Domain controllers want headroom; t3.medium is the practical floor. One size applies to all five — the file server does not get its own knob."
  type        = string
  default     = "t3.medium"
}

variable "windows_bastion_instance_type" {
  description = "Instance type for the Windows (RDP) bastion."
  type        = string
  default     = "t3.medium"
}

variable "ansible_control_instance_type" {
  description = "Instance type for the Ansible control node."
  type        = string
  default     = "t3.medium"
}

variable "windows_ami_ssm_parameter" {
  description = "SSM public parameter resolving to the Windows AMI (default Windows Server 2022; switch to ...2019... for 2019). Used by both the servers and the bastion."
  type        = string
  default     = "/aws/service/ami-windows-latest/Windows_Server-2022-English-Full-Base"
}

#############################
# Keys & encryption
#############################

variable "create_kms_key" {
  description = "Create a dedicated KMS key for EBS encryption. When false, kms_key_id (or the account default EBS key) is used."
  type        = bool
  default     = true
}

variable "kms_key_id" {
  description = "Existing KMS key ARN/ID when create_kms_key is false. Null uses the account default EBS key."
  type        = string
  default     = null
}

variable "private_key_path" {
  description = "Directory to write the generated .pem into. EMPTY = this deployment directory. The key reaches the Ansible control node via Secrets Manager, so this file only matters for direct SSH from your workstation."
  type        = string
  default     = ""
}

#############################
# Ansible control node
#############################

variable "control_repo_url" {
  description = "Git URL the control node clones for its Ansible config. Empty skips the clone/converge automation."
  type        = string
  default     = "https://github.com/zms-pm-specialist/ansible-aws-zms-lab.git"
}

variable "control_repo_branch" {
  description = "Branch to check out on the control node. The additional-DC playbook (windows-adc.yml) must exist on this branch or the second DC is built but never promoted."
  type        = string
  default     = "main"
}

variable "reconverge_minutes" {
  description = "How often the control node converges the estate, in minutes (15-1440). Its own repo refresh runs at half that, minimum 5. Changing it rebuilds the control node. Default 60, as in the Azure lab."
  type        = number
  default     = 60
}

variable "populate_ansible_secret" {
  description = "Populate the consolidated Ansible credentials secret from Terraform. When false, only the empty container is created and you set the JSON value out of band."
  type        = bool
  default     = true
}

#############################
# Windows / AD credentials
#############################

variable "windows_admin_username" {
  description = "Local Windows administrator account created on first boot and used by Ansible over WinRM."
  type        = string
  sensitive   = true
  default     = "zmsadmin"
}

variable "windows_admin_password" {
  description = "Password for the local Windows administrator account. REQUIRED — no default. Supply via terraform.tfvars or TF_VAR_windows_admin_password. Must satisfy the AD default password policy or forest creation fails."
  type        = string
  sensitive   = true
}

variable "dsrm_password" {
  description = "AD DS Directory Services Restore Mode (safe-mode) password, used by windows-adds.yml, windows-adc.yml and windows-rodc.yml. REQUIRED for this deployment — promotion fails without it."
  type        = string
  sensitive   = true

  # The DCs enforce the default domain password policy on it. Checked here so a
  # weak or empty value fails the plan instead of the forest promotion. Same
  # rule as examples/web-app-adds.
  validation {
    condition = (
      length(var.dsrm_password) >= 8 &&
      length([for re in ["[a-z]", "[A-Z]", "[0-9]", "[\\W_]"] : re if can(regex(re, var.dsrm_password))]) >= 3
    )
    error_message = "dsrm_password must be at least 8 characters with 3 of: lowercase, uppercase, digit, symbol (the Windows domain password policy)."
  }
}

variable "domain_join_username" {
  description = "Domain-join account, e.g. SAFEMARCH\\zmsadmin. Used by windows-domain-join.yml and the DC promotions."
  type        = string
  sensitive   = true
  default     = ""
}

variable "domain_join_password" {
  description = "Password for the domain-join account."
  type        = string
  sensitive   = true
  default     = ""
}

variable "ad_domain_name" {
  description = "DNS name of the AD forest the domain controllers build, e.g. corp.example.com. Published as the ADDomain tag on every Windows host. Default safemarch.local, as in the Azure lab (this lab built alcor.co.in before: set ad_domain_name = \"alcor.co.in\" to keep an existing forest). Changing it after the forest exists does NOT rename the domain (Ansible only builds a forest once); rebuild the Windows instances instead."
  type        = string
  default     = "safemarch.local"

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]$", var.ad_domain_name)) && length(var.ad_domain_name) <= 64
    error_message = "ad_domain_name must be a lowercase DNS name with at least two labels and at most 64 characters, e.g. corp.example.com (a single-label name such as \"corp\" is not supported by AD DS)."
  }
}

variable "ad_netbios_name" {
  description = "NetBIOS name of the domain, published as the ADNetBIOS tag. Empty (default) uses the first label of ad_domain_name in upper case, cut to 15 characters (safemarch.local -> SAFEMARCH)."
  type        = string
  default     = ""

  validation {
    condition     = var.ad_netbios_name == "" || can(regex("^[A-Z0-9][A-Z0-9-]{0,14}$", var.ad_netbios_name))
    error_message = "ad_netbios_name must be 1-15 uppercase letters, digits or hyphens."
  }
}
