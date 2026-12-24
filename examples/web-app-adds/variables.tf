#############################
# web-app-adds-deployment — operator inputs
#############################
#
# The estate's shape (four Linux tiers, dc + rodc, which subnet each lands in)
# is fixed in main.tf. These are the knobs that vary per operator, plus the
# Linux distro choice that is the point of this deployment.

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
  default     = "webappad"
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
  description = "CIDR block for the VPC. Subnets are /24s cut from it: the tiers at .0, .10, .20 and .30, client at .40, infra at .50 and ansible-management at .60 (one per AZ, AZ n at +n-1), unless the *_subnet_cidrs below are set. Must not overlap another deployment you intend to peer with."
  type        = string
  default     = "10.193.0.0/16"

  validation {
    condition     = can(cidrhost(var.vpc_cidr, 0)) && tonumber(split("/", var.vpc_cidr)[1]) <= 16
    error_message = "vpc_cidr must be a valid IPv4 CIDR of /16 or larger (the derived subnets are /24s at offsets up to .61)."
  }
}

variable "availability_zones" {
  description = "Explicit AZ list. Empty selects the first two AZs in the region. Each host's AZ is picked by a stable hash of its key unless instance_zones sets it, so adding an AZ never moves a host whose zone is set."
  type        = list(string)
  default     = []
}

variable "enable_nat_gateway" {
  description = "Create NAT gateways and private default routes. Required for the hosts to reach package mirrors and Windows Update, and for the control node to clone its repo."
  type        = bool
  default     = true
}

variable "single_nat_gateway" {
  description = "Use one shared NAT gateway instead of one per AZ (lab default: a second one roughly doubles the standing cost)."
  type        = bool
  default     = true
}

variable "client_subnet_cidrs" {
  description = "CIDRs of the client subnets (the client host), one per AZ. Empty (default) cuts them from vpc_cidr at offset 40: 10.193.40.0/24 and 10.193.41.0/24 with the default VPC."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.client_subnet_cidrs : can(cidrhost(c, 0))])
    error_message = "client_subnet_cidrs must be IPv4 CIDR blocks (plan also checks that they lie inside vpc_cidr, overlap no other subnet and number one per AZ)."
  }
}

variable "infra_subnet_cidrs" {
  description = "CIDRs of the infra subnets, which hold both domain controllers, one per AZ. Empty (default) cuts them from vpc_cidr at offset 50: 10.193.50.0/24 and 10.193.51.0/24 with the default VPC. The dc takes .10 and the rodc .12 of the subnet in its AZ."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.infra_subnet_cidrs : can(cidrhost(c, 0)) && tonumber(split("/", c)[1]) <= 27])
    error_message = "infra_subnet_cidrs must be IPv4 CIDR blocks of /27 or larger (the DCs' /29 reservations at .8-.15 must sit clear of AWS's own addresses)."
  }
}

variable "ansible_management_subnet_cidrs" {
  description = "CIDRs of the ansible-management subnets (the Ansible control node only, in the first AZ), one per AZ. Empty (default) cuts them from vpc_cidr at offset 60: 10.193.60.0/24 and 10.193.61.0/24 with the default VPC."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.ansible_management_subnet_cidrs : can(cidrhost(c, 0))])
    error_message = "ansible_management_subnet_cidrs must be IPv4 CIDR blocks (plan also checks that they lie inside vpc_cidr, overlap no other subnet and number one per AZ)."
  }
}

variable "private_dns_zone_name" {
  description = "Route 53 private hosted zone for the Linux tiers (web, middleware, db, client records). \"\" creates none. Must differ from ad_domain_name (plan fails otherwise): a private zone named like the forest would answer for it instead of the domain controllers."
  type        = string
  default     = "webappad.internal.local"
}

variable "bastion_allowed_cidrs" {
  description = "CIDRs permitted to reach the bastion (SSH 22 / RDP 3389). Set to your admin IP(s); a /32 where possible."
  type        = list(string)

  validation {
    condition     = length(var.bastion_allowed_cidrs) > 0
    error_message = "Set bastion_allowed_cidrs to at least one CIDR (use a specific admin /32 where possible)."
  }
}

variable "bastion_type" {
  description = "Which bastion to build in the public subnet: linux (Ubuntu, SSH), windows (RDP; the easy way to reach the DCs), both, or none (reach instances with SSM Session Manager only)."
  type        = string
  default     = "linux"

  validation {
    condition     = contains(["linux", "windows", "both", "none"], var.bastion_type)
    error_message = "bastion_type must be linux, windows, both or none."
  }
}

#############################
# Linux distribution for the Service Desk tiers
#############################

variable "linux_distro" {
  description = "Distribution for every Linux tier (web, middleware, db, client): amazon (Amazon Linux 2023), ubuntu, rhel or sles. tier_os overrides it per tier. Changing it REPLACES the instances it affects."
  type        = string
  default     = "ubuntu"

  validation {
    condition     = contains(["amazon", "ubuntu", "rhel", "sles"], var.linux_distro)
    error_message = "linux_distro must be amazon, ubuntu, rhel or sles."
  }
}

variable "linux_os_version" {
  description = "Version of linux_distro: rhel 8 | 9 | 10, sles 15 | 16. Null (default) picks rhel 9 or sles 15 (SP7). Amazon Linux and Ubuntu take none: their release comes from amazon_linux_ami_ssm_parameter / ubuntu_ami_ssm_parameter. Changing it REPLACES the instances it affects."
  type        = string
  default     = null
}

variable "tier_os" {
  description = <<-EOT
    Per-tier override of linux_distro / linux_os_version. Keys: web,
    middleware, db, client; tiers not listed use linux_distro. os_version null
    picks that distro's default (rhel 9, sles 15; none for amazon and ubuntu).
    Example:
      tier_os = { db = { distro = "rhel", os_version = "9" } }
  EOT
  type = map(object({
    distro     = string
    os_version = optional(string)
  }))
  default = {}

  validation {
    condition     = length(setsubtract(keys(var.tier_os), ["web", "middleware", "db", "client"])) == 0
    error_message = "tier_os keys must be web, middleware, db or client."
  }

  validation {
    condition = alltrue([for o in values(var.tier_os) : (
      contains(["amazon", "ubuntu", "rhel", "sles"], o.distro) &&
      (o.os_version == null || contains(
        lookup({ amazon = [], ubuntu = [], rhel = ["8", "9", "10"], sles = ["15", "16"] }, o.distro, []),
        coalesce(o.os_version, "-")
      ))
    )])
    error_message = "Each tier_os entry needs distro amazon, ubuntu, rhel or sles, and an os_version that distro offers: rhel 8 | 9 | 10, sles 15 | 16, none for amazon and ubuntu."
  }
}

#############################
# Instance sizing and placement
#############################

variable "linux_instance_type" {
  description = "Instance type for the four Linux tiers. t3.medium (4 GiB) suits every distro; avoid 1 GiB sizes on RHEL and SLES, where dnf and zypper can run out of memory."
  type        = string
  default     = "t3.medium"
}

variable "windows_instance_type" {
  description = "Instance type for both domain controllers. t3.medium is the practical floor for a DC."
  type        = string
  default     = "t3.medium"
}

variable "bastion_instance_type" {
  description = "Instance type for the Ubuntu (SSH) bastion."
  type        = string
  default     = "t3.micro"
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

variable "instance_types" {
  description = "Per-instance instance type, overriding the defaults above. Keys: web, middleware, db, client, dc, rodc, bastion, windows_bastion, ansible_control (the Azure lab's vm_sizes). Resizing stops and starts the instance."
  type        = map(string)
  default     = {}

  validation {
    condition     = length(setsubtract(keys(var.instance_types), ["web", "middleware", "db", "client", "dc", "rodc", "bastion", "windows_bastion", "ansible_control"])) == 0
    error_message = "instance_types keys must be web, middleware, db, client, dc, rodc, bastion, windows_bastion or ansible_control."
  }
}

variable "instance_zones" {
  description = "Per-host availability zone, \"1\" to the number of AZs: the n-th AZ of this estate. Keys: web, middleware, db, client, dc, rodc (the Azure lab's vm_zones). Unset hosts are spread by a stable hash of their key. Changing a host's zone REPLACES it (a DC comes back as a new, empty DC)."
  type        = map(string)
  default     = {}

  validation {
    condition     = length(setsubtract(keys(var.instance_zones), ["web", "middleware", "db", "client", "dc", "rodc"])) == 0 && alltrue([for z in values(var.instance_zones) : can(regex("^[1-9]$", z))])
    error_message = "instance_zones keys must be web, middleware, db, client, dc or rodc, and values \"1\" to \"9\"."
  }
}

variable "amazon_linux_ami_ssm_parameter" {
  description = "SSM public parameter resolving to the Amazon Linux AMI (tiers on distro amazon)."
  type        = string
  default     = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

variable "ubuntu_ami_ssm_parameter" {
  description = "SSM public parameter resolving to the Ubuntu AMI (tiers on distro ubuntu, and the Linux bastion). Swap 24.04 for 22.04 in the path to pin that release."
  type        = string
  default     = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

variable "windows_ami_ssm_parameter" {
  description = "SSM public parameter resolving to the Windows AMI (default Windows Server 2022). Used by the DCs and the Windows bastion."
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
  description = "Directory to write the generated .pem into. EMPTY = this deployment directory. Set a LOCAL disk path if the project lives on Google Drive, OneDrive, Dropbox or a network share — those cannot store the permissions OpenSSH requires."
  type        = string
  default     = ""
}

#############################
# Ansible control node
#############################

variable "control_repo_url" {
  description = "Git URL the control node clones for its Ansible config. Empty skips the clone/converge automation. Needs the Ansible repo with the Service Desk on os_linux (any distro) and the ADDomain-tag AD plays."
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
  description = "Populate the consolidated Ansible credentials secret from Terraform. When false, only the empty container is created and you set the JSON value out of band."
  type        = bool
  default     = true
}

#############################
# Active Directory
#############################

variable "ad_domain_name" {
  description = "DNS name of the AD forest the domain controllers build, e.g. corp.example.com. Published as the ADDomain tag on both DCs. Default safemarch.local, as in the adds example. Changing it after the forest exists does NOT rename the domain (Ansible only builds a forest once); rebuild the DCs instead."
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

#############################
# Credentials (put these in secrets.auto.tfvars)
#############################

variable "windows_admin_username" {
  description = "Local Windows administrator account created on first boot and used by Ansible over WinRM; also the domain administrator once the forest exists."
  type        = string
  sensitive   = true
  default     = "zmsadmin"
}

variable "windows_admin_password" {
  description = "Password for the local Windows administrator account. REQUIRED — no default. Put it in secrets.auto.tfvars. Stored in Secrets Manager; the Windows instances fetch it at first boot."
  type        = string
  sensitive   = true
}

variable "dsrm_password" {
  description = "AD DS Directory Services Restore Mode password for both domain controllers. REQUIRED: this deployment always builds a forest, and windows-adds.yml and windows-rodc.yml stop without it. Put it in secrets.auto.tfvars."
  type        = string
  sensitive   = true

  # The DCs enforce the default domain password policy on it.
  validation {
    condition = (
      length(var.dsrm_password) >= 8 &&
      length([for re in ["[a-z]", "[A-Z]", "[0-9]", "[\\W_]"] : re if can(regex(re, var.dsrm_password))]) >= 3
    )
    error_message = "dsrm_password must be at least 8 characters with 3 of: lowercase, uppercase, digit, symbol (the Windows domain password policy)."
  }
}

variable "domain_join_username" {
  description = "Account that promotes the RODC. Empty (recommended) uses <NETBIOS>\\<windows_admin_username>."
  type        = string
  sensitive   = true
  default     = ""
}

variable "domain_join_password" {
  description = "Password for domain_join_username."
  type        = string
  sensitive   = true
  default     = ""
}

variable "mysql_root_password" {
  description = "Root password of the db host: Oracle MySQL on Ubuntu, MariaDB on Amazon Linux, RHEL or SLES (consolidated secret key 'mysql_root_password'). Empty leaves root on socket authentication."
  type        = string
  sensitive   = true
  default     = ""
}

variable "servicedesk_db_password" {
  description = "Password for the Service Desk 'sdapp' database account (consolidated secret key 'servicedesk_db_password'). Set this: leaving it empty makes playbooks/servicedesk-db.yml reuse mysql_root_password, so the middleware tier holds root credentials."
  type        = string
  sensitive   = true
  default     = ""
}
