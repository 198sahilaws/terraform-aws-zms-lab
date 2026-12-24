#############################
# web-application-deployment — operator inputs
#############################
#
# Only the knobs that legitimately vary per operator are exposed. The estate's
# SHAPE (which machines, which roles, which bastion) is fixed in main.tf — see
# the comment there. For another distro use ../web-app-adds; for another shape,
# copy this directory (README, Building your own shape).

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
  default     = "webapp"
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
  default     = "10.191.0.0/16"
}

variable "availability_zones" {
  description = "Explicit AZ list. Empty selects the first two AZs in the region."
  type        = list(string)
  default     = []
}

variable "enable_nat_gateway" {
  description = "Create NAT gateways and private default routes. Required for the hosts to reach package mirrors and for the control node to clone its repo."
  type        = bool
  default     = true
}

variable "single_nat_gateway" {
  description = "Use one shared NAT gateway instead of one per AZ. Defaults to true here: this is a three-host lab estate, and a second NAT gateway roughly doubles the standing cost for availability the estate does not need."
  type        = bool
  default     = true
}

variable "client_subnet_cidrs" {
  description = "CIDRs of the client subnets (the client host), one per AZ. Empty (default) cuts them from vpc_cidr at offset 40: 10.191.40.0/24 and 10.191.41.0/24 with the default VPC. Changing it REPLACES the client."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.client_subnet_cidrs : can(cidrhost(c, 0))])
    error_message = "client_subnet_cidrs must be IPv4 CIDR blocks (plan also checks that they lie inside vpc_cidr, overlap no other subnet and number one per AZ)."
  }
}

variable "infra_subnet_cidrs" {
  description = "CIDRs of the infra subnets, kept empty for infrastructure services, one per AZ. Empty (default) cuts them from vpc_cidr at offset 50: 10.191.50.0/24 and 10.191.51.0/24 with the default VPC."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.infra_subnet_cidrs : can(cidrhost(c, 0))])
    error_message = "infra_subnet_cidrs must be IPv4 CIDR blocks (plan also checks that they lie inside vpc_cidr, overlap no other subnet and number one per AZ)."
  }
}

variable "ansible_management_subnet_cidrs" {
  description = "CIDRs of the ansible-management subnets (the Ansible control node only, in the first AZ), one per AZ. Empty (default) cuts them from vpc_cidr at offset 60: 10.191.60.0/24 and 10.191.61.0/24 with the default VPC. Changing it REPLACES the control node."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.ansible_management_subnet_cidrs : can(cidrhost(c, 0))])
    error_message = "ansible_management_subnet_cidrs must be IPv4 CIDR blocks (plan also checks that they lie inside vpc_cidr, overlap no other subnet and number one per AZ)."
  }
}

variable "private_dns_zone_name" {
  description = "Route 53 private hosted zone name (VPC-internal only)."
  type        = string
  default     = "webapp.internal.local"
}

variable "bastion_allowed_cidrs" {
  description = "CIDRs permitted to SSH to the bastion. Set to your admin IP(s); a /32 where possible."
  type        = list(string)

  validation {
    condition     = length(var.bastion_allowed_cidrs) > 0
    error_message = "Set bastion_allowed_cidrs to at least one CIDR (use a specific admin /32 where possible)."
  }
}

#############################
# Instance sizing
#############################

variable "ubuntu_instance_type" {
  description = "Instance type for the three Ubuntu servers (web, db, client)."
  type        = string
  default     = "t3.medium"
}

variable "bastion_instance_type" {
  description = "Instance type for the Ubuntu bastion."
  type        = string
  default     = "t3.micro"
}

variable "ansible_control_instance_type" {
  description = "Instance type for the Ansible control node."
  type        = string
  default     = "t3.medium"
}

variable "ubuntu_ami_ssm_parameter" {
  description = "SSM public parameter resolving to the Ubuntu AMI."
  type        = string
  default     = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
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
  description = "Directory to write the generated .pem into. EMPTY = this deployment directory. Set a LOCAL disk path if the project lives on Google Drive, OneDrive, Dropbox or a network share — those cannot store the permissions OpenSSH requires."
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
  description = "Branch to check out on the control node."
  type        = string
  default     = "main"
}

variable "reconverge_minutes" {
  description = "How often the control node converges the estate, in minutes (15-1440). Its own repo refresh runs at half that, minimum 5. Changing it rebuilds the control node. Default 60, as in the Azure lab."
  type        = number
  default     = 60
}

variable "populate_ansible_secret" {
  description = "Populate the consolidated Ansible credentials secret from Terraform. When false, only the empty container is created."
  type        = bool
  default     = true
}

variable "mysql_root_password" {
  description = "MySQL root password used by playbooks/ubuntu-mysql.yml on the db host (consolidated secret key 'mysql_root_password')."
  type        = string
  sensitive   = true
  default     = ""
}

variable "servicedesk_db_password" {
  description = "Password for the Service Desk 'sdapp' MySQL account (consolidated secret key 'servicedesk_db_password'). Set this: leaving it empty makes playbooks/servicedesk-db.yml reuse mysql_root_password, so the middleware tier holds root credentials and the three-tier credential split stops meaning anything."
  type        = string
  sensitive   = true
  default     = ""
}

variable "samba_password" {
  description = "Samba/SMB share account password used by playbooks/linux-fileshare.yml (consolidated secret key 'samba_password'). Unused unless you add a fileshare role."
  type        = string
  sensitive   = true
  default     = ""
}
