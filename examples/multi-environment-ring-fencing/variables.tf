#############################
# multi-environment-ring-fencing — operator inputs
#############################
#
# Only the knobs that legitimately vary per operator are exposed. The estate's
# SHAPE — one host per tier per ring, one shared bastion and one shared
# control node — is fixed in main.tf; tier_os picks each tier's distro. For another shape, copy this
# directory (README, Building your own shape).

#############################
# Naming & tagging
#############################

variable "name_prefix" {
  description = "Short organisation/stack prefix; first segment of every resource name."
  type        = string
  default     = "zms"
}

variable "environment" {
  description = "The ESTATE's name. Second segment of every resource name AND the Environment tag, which is what the Ansible control node uses to tell this estate apart from another in the same account and region. This is NOT one of the PROD/UAT/DEV rings — those are set in var.environments and tagged AppEnv. Naming this 'prod' would be actively confusing; leave it as the estate's identity."
  type        = string
  default     = "ringfence"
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
# The rings
#############################

variable "environments" {
  description = <<-EOT
    The application environment rings. Two or three of them; each gets a complete,
    identical copy of the tier stack in its own address block behind its own
    security group.

      name           lowercase alphanumeric. Becomes the AppEnv tag, the
                     appenv_<name> Ansible group, part of every subnet and
                     instance name, and the DNS label prefix.
      cidr           optional. Pins the ring to a specific supernet instead of
                     deriving one from list position.
      instance_type  optional. Overrides ubuntu_instance_type for this ring only,
                     so a dev ring can run smaller than a prod one.

    LIST POSITION PICKS THE ADDRESS BLOCK. Appending a ring is safe. Reordering
    or removing one renumbers every ring after it, which replaces its subnets and
    therefore every instance in it. Set cidr explicitly if you need that freedom.
  EOT

  type = list(object({
    name          = string
    cidr          = optional(string)
    instance_type = optional(string)
  }))

  default = [
    { name = "prod" },
    { name = "uat" },
    { name = "dev" },
  ]

  validation {
    condition     = length(var.environments) >= 2 && length(var.environments) <= 3
    error_message = "environments must contain 2 or 3 entries. One ring is just ../web-app with extra steps, and a fourth has nothing new to teach for roughly 4 more instances of standing cost."
  }
  validation {
    condition     = length(distinct([for e in var.environments : e.name])) == length(var.environments)
    error_message = "environment names must be unique."
  }
  validation {
    condition     = alltrue([for e in var.environments : can(regex("^[a-z0-9]{2,12}$", e.name))])
    error_message = "environment names must be 2-12 lowercase alphanumeric characters, no hyphens or underscores — they are used as DNS labels and as name segments that are themselves hyphen-separated."
  }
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
  description = "CIDR for the single shared VPC. Must not overlap the other deployments (adds 10.192, web-app 10.191, web-app-adds 10.193) or anything you intend to peer with. Needs room for the shared block plus one /20 per ring."
  type        = string
  default     = "10.90.0.0/16"
}

variable "availability_zones" {
  description = "Explicit AZ list. Empty selects the first az_count AZs in the region."
  type        = list(string)
  default     = []
}

variable "az_count" {
  description = "AZs to span. Defaults to 1. This estate's separation is horizontal (between rings), and spreading a ring's tiers over AZs only adds cross-AZ hops on every web->middleware->db call. Raise it only if you specifically want to exercise the AZ dimension too."
  type        = number
  default     = 1
}

variable "enable_nat_gateway" {
  description = "Create NAT gateways and private default routes. Required for package installs and for the control node to clone its repo."
  type        = bool
  default     = true
}

variable "single_nat_gateway" {
  description = "One shared NAT gateway instead of one per AZ. True by default: this is a lab, and a second NAT roughly doubles the standing network cost."
  type        = bool
  default     = true
}

variable "private_dns_zone_name" {
  description = "Route 53 private hosted zone name. Ring hosts register as {ring}-{tier}, e.g. prod-web.ringfence.internal.local."
  type        = string
  default     = "ringfence.internal.local"
}

variable "bastion_allowed_cidrs" {
  description = "CIDRs permitted to SSH to the shared bastion. Set to your admin IP(s); a /32 where possible."
  type        = list(string)

  validation {
    condition     = length(var.bastion_allowed_cidrs) > 0
    error_message = "Set bastion_allowed_cidrs to at least one CIDR (use a specific admin /32 where possible)."
  }
}

#############################
# Instance sizing
#############################

variable "tier_os" {
  description = <<-EOT
    Distro per tier, applied in every ring (the Azure lab's tier_os). Ubuntu by
    default. distro: amazon | ubuntu | rhel | sles; os_version: rhel 8 | 9 |
    10, sles 15 | 16 (null = rhel 9, sles 15), none for amazon and ubuntu
    (their release comes from the AMI SSM parameter). The db tier gets Oracle
    MySQL on Ubuntu and MariaDB on the others. Changing a tier's distro REPLACES
    that tier's host in every ring.
  EOT
  type = map(object({
    distro     = string
    os_version = optional(string)
  }))
  default = {
    web        = { distro = "ubuntu" }
    middleware = { distro = "ubuntu" }
    db         = { distro = "ubuntu" }
    client     = { distro = "ubuntu" }
  }

  validation {
    condition     = toset(keys(var.tier_os)) == toset(["web", "middleware", "db", "client"])
    error_message = "tier_os must have exactly the keys web, middleware, db, client."
  }
}

variable "ubuntu_instance_type" {
  description = "Default instance type for ring hosts (every distro unless its own type below is set). Override per ring with environments[].instance_type."
  type        = string
  default     = "t3.medium"
}

variable "amazon_linux_instance_type" {
  description = "Instance type for Amazon Linux ring hosts. Null uses ubuntu_instance_type."
  type        = string
  default     = null
}

variable "rhel_instance_type" {
  description = "Instance type for RHEL ring hosts. Null uses ubuntu_instance_type. Avoid 1 GiB sizes: dnf can run out of memory."
  type        = string
  default     = null
}

variable "sles_instance_type" {
  description = "Instance type for SLES ring hosts. Null uses ubuntu_instance_type. Avoid 1 GiB sizes: zypper can run out of memory."
  type        = string
  default     = null
}

variable "bastion_instance_type" {
  description = "Instance type for the shared Ubuntu bastion."
  type        = string
  default     = "t3.micro"
}

variable "ansible_control_instance_type" {
  description = "Instance type for the shared Ansible control node. It converges every ring, so it works harder here than in a single-environment estate."
  type        = string
  default     = "t3.medium"
}

variable "amazon_linux_ami_ssm_parameter" {
  description = "SSM public parameter resolving to the Amazon Linux AMI (tiers on distro amazon)."
  type        = string
  default     = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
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
  description = "Root password of every ring's db host: Oracle MySQL on Ubuntu, MariaDB on Amazon Linux, RHEL and SLES (consolidated secret key 'mysql_root_password'). One value across all rings — the rings are separated by network, not by credential."
  type        = string
  sensitive   = true
  default     = ""
}

variable "servicedesk_db_password" {
  description = "Password for the Service Desk 'sdapp' MySQL account (consolidated secret key 'servicedesk_db_password'). One value across all rings — the rings are separated by network, not by credential. Leave it empty and playbooks/servicedesk-db.yml falls back to mysql_root_password, which puts root credentials on every ring's middleware host and defeats the point of the three-tier split."
  type        = string
  sensitive   = true
  default     = ""
}

variable "samba_password" {
  description = "Samba/SMB share account password (consolidated secret key 'samba_password'). Unused unless a fileshare tier is added."
  type        = string
  sensitive   = true
  default     = ""
}
