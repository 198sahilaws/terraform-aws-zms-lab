#############################
# Naming & tagging
#############################

# ---------------------------------------------------------------------------
# THIS FILE MIRRORS modules/estate/variables.tf.
#
# custom-deployment deliberately exposes EVERY estate knob, so its variable set
# is the estate's variable set plus the five naming inputs below. When you add a
# variable to modules/estate/variables.tf, add it here and pass it through in
# main.tf, or custom-deployment silently loses access to it.
#
# The two fixed deployments (adds/, web-app/) expose only a subset on purpose —
# do NOT mirror this file into them.
# ---------------------------------------------------------------------------

variable "name_prefix" {
  description = "Short organisation/stack prefix; first segment of every resource name (e.g. \"zms\")."
  type        = string
  default     = "zms"
}

variable "environment" {
  description = "Deployment environment; second segment of every name and the Environment tag. ALSO the estate's identity for the Ansible inventory - see README, \"Running more than one deployment\"."
  type        = string
  default     = "dev"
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
  description = "Arbitrary additional tags merged on top of the standard set and applied to every resource."
  type        = map(string)
  default     = {}
}

variable "random_suffix_length" {
  description = "Length of the random lowercase-alphanumeric suffix appended to every resource name (5-7)."
  type        = number
  default     = 6

  validation {
    condition     = var.random_suffix_length >= 5 && var.random_suffix_length <= 7
    error_message = "random_suffix_length must be between 5 and 7."
  }
}

#############################
# Provider / region
#############################

variable "aws_region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "eu-west-3"
}

#############################
# Networking
#############################

variable "vpc_cidr" {
  description = "CIDR block for the VPC."
  type        = string
  default     = "10.0.0.0/16"
}

variable "availability_zones" {
  description = "Explicit AZ list. Empty selects the first two AZs in the region automatically."
  type        = list(string)
  default     = []
}

variable "public_subnet_cidrs" {
  description = "Optional explicit public subnet CIDRs (one per AZ). Empty derives them from vpc_cidr."
  type        = list(string)
  default     = []
}

variable "private_app_subnet_cidrs" {
  description = "Optional explicit private EC2 subnet CIDRs (one per AZ). Empty derives them from vpc_cidr."
  type        = list(string)
  default     = []
}

variable "private_eks_subnet_cidrs" {
  description = "Optional explicit private EKS subnet CIDRs (one per AZ). Empty derives them from vpc_cidr."
  type        = list(string)
  default     = []
}

variable "management_subnet_cidrs" {
  description = "Optional explicit management subnet CIDRs (one per AZ; hosts the Ansible control node). Empty derives them from vpc_cidr."
  type        = list(string)
  default     = []
}

variable "map_public_ip_on_launch" {
  description = "Whether public subnets auto-assign public IPs."
  type        = bool
  default     = true
}

variable "enable_nat_gateway" {
  description = "Whether to create NAT gateways and private default routes."
  type        = bool
  default     = true
}

variable "single_nat_gateway" {
  description = "Use a single shared NAT gateway instead of one per AZ (cheaper, less HA)."
  type        = bool
  default     = false
}

#############################
# DNS
#############################

variable "private_dns_zone_name" {
  description = "Route 53 private hosted zone name."
  type        = string
  default     = "internal.example.local"
}

variable "private_dns_force_destroy" {
  description = "Delete all records before destroying the private hosted zone (avoids HostedZoneNotEmpty on terraform destroy)."
  type        = bool
  default     = true
}

#############################
# SSH key pair
#############################

variable "key_pair_name" {
  description = "Name to register the generated SSH public key under. Empty uses \"{name_prefix}-{environment}-key-{suffix}\"."
  type        = string
  default     = ""
}

variable "store_private_key_in_ssm" {
  description = "Also store the generated private key in SSM Parameter Store (SecureString)."
  type        = bool
  default     = false
}

variable "private_key_path" {
  description = "Directory to write the generated .pem into. EMPTY = the Terraform root directory. Set this to a LOCAL disk path when the project lives on Google Drive, OneDrive, Dropbox, a network share or a FAT/exFAT volume: those filesystems cannot store NTFS/Unix permissions, so OpenSSH will reject the key with \"permissions are too open\". Example: \"C:/Users/you/.ssh\" or \"/home/you/.ssh\"."
  type        = string
  default     = ""
}

#############################
# Encryption
#############################

variable "create_kms_key" {
  description = "Create a dedicated KMS key for EBS encryption. When false, kms_key_id (or the account default EBS key) is used."
  type        = bool
  default     = true
}

variable "kms_key_id" {
  description = "Existing KMS key ARN/ID for EBS encryption when create_kms_key is false. Null uses the account default EBS key."
  type        = string
  default     = null
}

#############################
# Bastion
#############################

variable "bastion_instance_type" {
  description = "Instance type for the Linux bastion host."
  type        = string
  default     = "t3.micro"
}

variable "enable_linux_bastion" {
  description = "Deploy the Ubuntu (SSH) bastion. When false, no Linux bastion is created and workloads/control node are reachable only in-VPC (e.g. SSM Session Manager)."
  type        = bool
  default     = true
}

variable "enable_windows_bastion" {
  description = "Deploy a Windows Server (RDP) bastion in a public subnet for RDP into the Windows estate. Tagged OS=bastion so Ansible ignores it."
  type        = bool
  default     = false
}

variable "windows_bastion_instance_type" {
  description = "Instance type for the Windows bastion host."
  type        = string
  default     = "t3.medium"
}

variable "bastion_allowed_cidrs" {
  description = "CIDRs permitted to SSH to the bastion. Set to your admin IP(s); 0.0.0.0/0 is permitted (e.g. roaming users) but exposes SSH to the whole internet."
  type        = list(string)
  # Intentionally no default: deployment fails until the operator sets this.

  validation {
    condition     = length(var.bastion_allowed_cidrs) > 0
    error_message = "Set bastion_allowed_cidrs to at least one CIDR (use a specific admin /32 where possible)."
  }
}

#############################
# Linux compute
#############################

variable "amazon_linux_instance_type" {
  description = "Instance type for Amazon Linux servers."
  type        = string
  default     = "t3.medium"
}

variable "ubuntu_instance_type" {
  description = "Instance type for Ubuntu servers."
  type        = string
  default     = "t3.medium"
}

variable "amazon_linux_server_roles" {
  description = "One entry per Amazon Linux server (list length = count, 1-10). Lowercase canonical role becomes the Role tag and the role_<value> Ansible group. Allowed Linux roles: db, web, middleware, fileshare, client. e.g. [\"db\", \"web\"]."
  type        = list(string)
  default     = ["db", "web"]

  validation {
    condition     = length(var.amazon_linux_server_roles) <= 10
    error_message = "amazon_linux_server_roles must contain at most 10 entries (empty is allowed only when the matching enable_*_compute toggle is false)."
  }
  validation {
    condition     = alltrue([for r in var.amazon_linux_server_roles : contains(["db", "web", "middleware", "fileshare", "client"], r)])
    error_message = "Allowed Linux roles are: db, web, middleware, fileshare, client."
  }
}

variable "ubuntu_server_roles" {
  description = "One entry per Ubuntu server (list length = count, 1-10). Lowercase canonical role -> Role tag / role_<value> group. Allowed Linux roles: db, web, middleware, fileshare, client. e.g. [\"db\", \"web\"]."
  type        = list(string)
  default     = ["db", "web"]

  validation {
    condition     = length(var.ubuntu_server_roles) <= 10
    error_message = "ubuntu_server_roles must contain at most 10 entries (empty is allowed only when the matching enable_*_compute toggle is false)."
  }
  validation {
    condition     = alltrue([for r in var.ubuntu_server_roles : contains(["db", "web", "middleware", "fileshare", "client"], r)])
    error_message = "Allowed Linux roles are: db, web, middleware, fileshare, client."
  }
}

#############################
# SLES compute (optional; disabled by default)
#############################

variable "enable_amazon_linux_compute" {
  description = "Deploy the Amazon Linux 2023 pool. false = no Amazon Linux instances at all (amazon_linux_server_roles is then ignored)."
  type        = bool
  default     = true
}

variable "enable_ubuntu_compute" {
  description = "Deploy the Ubuntu 24.04 pool. false = no Ubuntu instances at all (ubuntu_server_roles is then ignored)."
  type        = bool
  default     = true
}

variable "enable_windows_compute" {
  description = "Deploy the Windows Server pool. false = no Windows instances at all (windows_server_roles is then ignored, and no AD forest is built)."
  type        = bool
  default     = true
}

variable "enable_sles_compute" {
  description = "Deploy the SLES 15 SP7 server pool. Default false so existing deployments do not gain SLES hosts on the next apply."
  type        = bool
  default     = false
}

variable "sles15_server_roles" {
  description = "One entry per SLES 15 SP7 server. Empty = not deployed; otherwise 1-10 entries. Allowed: db, web, middleware, fileshare, client."
  type        = list(string)
  default     = ["db", "web"]

  validation {
    condition     = length(var.sles15_server_roles) == 0 || (length(var.sles15_server_roles) >= 1 && length(var.sles15_server_roles) <= 10)
    error_message = "sles15_server_roles must contain at most 10 entries (empty = not deployed)."
  }
  validation {
    condition     = alltrue([for r in var.sles15_server_roles : contains(["db", "web", "middleware", "fileshare", "client"], r)])
    error_message = "Allowed SLES roles are: db, web, middleware, fileshare, client."
  }
}

variable "sles16_server_roles" {
  description = "One entry per SLES 16 server. Empty = not deployed; otherwise 1-10 entries. Allowed: db, web, middleware, fileshare, client."
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.sles16_server_roles) == 0 || (length(var.sles16_server_roles) >= 1 && length(var.sles16_server_roles) <= 10)
    error_message = "sles16_server_roles must contain at most 10 entries (empty = not deployed)."
  }
  validation {
    condition     = alltrue([for r in var.sles16_server_roles : contains(["db", "web", "middleware", "fileshare", "client"], r)])
    error_message = "Allowed SLES roles are: db, web, middleware, fileshare, client."
  }
}

variable "sles_instance_type" {
  description = "Instance type for SLES servers."
  type        = string
  default     = "t3.medium"
}

variable "sles_ami_owners" {
  description = "AWS account IDs publishing the SLES AMIs. VERIFIED: 013907871322 (SUSE public cloud) for both releases in eu-west-3."
  type        = list(string)
  default     = ["013907871322"]
}

variable "sles15_ami_id" {
  description = "Explicit SLES 15 AMI ID. When set the owner/name lookup is skipped for that pool."
  type        = string
  default     = ""
}

variable "sles16_ami_id" {
  description = "Explicit SLES 16 AMI ID. When set the owner/name lookup is skipped for that pool."
  type        = string
  default     = ""
}

variable "sles15_ami_name_filter" {
  description = "Name glob for the SLES 15 SP7 AMI. VERIFIED for eu-west-3: selects the general-purpose PAYG image. The '????????' matches the 8-digit date exactly and must NOT become '*' — that would also match the '-ecs-' variant."
  type        = string
  default     = "suse-sles-15-sp7-v????????-hvm-ssd-x86_64"
}

variable "sles16_ami_name_filter" {
  description = "Name glob for the SLES 16 AMI. VERIFIED for eu-west-3. Note SLES 16 uses a point release ('16-0') where 15 uses a service pack ('15-sp7')."
  type        = string
  default     = "suse-sles-16-0-v????????-hvm-ssd-x86_64"
}

#############################
# RHEL compute (optional; disabled by default)
#############################
# Supports RHEL 8, 9 and 10 side by side. Each major version has its own role
# list; an EMPTY list means that version is not deployed, so you can run any
# combination (9 only, 8+10, all three, ...). All majors share one security group
# and one Ansible group (distro_rhel) because dnf/httpd/mariadb/samba behave the
# same across them; the OSVersion tag still allows per-release targeting via the
# osver_<major> inventory group.

variable "enable_rhel_compute" {
  description = "Deploy the RHEL server pools. Default false so existing deployments do not gain RHEL hosts on the next apply."
  type        = bool
  default     = false
}

variable "rhel8_server_roles" {
  description = "One entry per RHEL 8 server. Empty = not deployed; otherwise 1-10 entries. Allowed: db, web, middleware, fileshare, client."
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.rhel8_server_roles) == 0 || (length(var.rhel8_server_roles) >= 1 && length(var.rhel8_server_roles) <= 10)
    error_message = "rhel8_server_roles must contain at most 10 entries (empty = not deployed)."
  }
  validation {
    condition     = alltrue([for r in var.rhel8_server_roles : contains(["db", "web", "middleware", "fileshare", "client"], r)])
    error_message = "Allowed RHEL roles are: db, web, middleware, fileshare, client."
  }
}

variable "rhel9_server_roles" {
  description = "One entry per RHEL 9 server. Empty = not deployed; otherwise 1-10 entries. Allowed: db, web, middleware, fileshare, client."
  type        = list(string)
  default     = ["db", "web"]

  validation {
    condition     = length(var.rhel9_server_roles) == 0 || (length(var.rhel9_server_roles) >= 1 && length(var.rhel9_server_roles) <= 10)
    error_message = "rhel9_server_roles must contain at most 10 entries (empty = not deployed)."
  }
  validation {
    condition     = alltrue([for r in var.rhel9_server_roles : contains(["db", "web", "middleware", "fileshare", "client"], r)])
    error_message = "Allowed RHEL roles are: db, web, middleware, fileshare, client."
  }
}

variable "rhel10_server_roles" {
  description = "One entry per RHEL 10 server. Empty = not deployed; otherwise 1-10 entries. Allowed: db, web, middleware, fileshare, client."
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.rhel10_server_roles) == 0 || (length(var.rhel10_server_roles) >= 1 && length(var.rhel10_server_roles) <= 10)
    error_message = "rhel10_server_roles must contain at most 10 entries (empty = not deployed)."
  }
  validation {
    condition     = alltrue([for r in var.rhel10_server_roles : contains(["db", "web", "middleware", "fileshare", "client"], r)])
    error_message = "Allowed RHEL roles are: db, web, middleware, fileshare, client."
  }
}

variable "rhel_instance_type" {
  description = "Instance type for RHEL servers (all major versions)."
  type        = string
  default     = "t3.medium"
}

variable "rhel_ami_owners" {
  description = "AWS account IDs publishing the RHEL AMIs (Red Hat's commercial-region account by default). Verify for your region."
  type        = list(string)
  default     = ["309956199498"]
}

variable "rhel8_ami_id" {
  description = "Explicit RHEL 8 AMI ID. When set the owner/name lookup is skipped for that pool."
  type        = string
  default     = ""
}

variable "rhel9_ami_id" {
  description = "Explicit RHEL 9 AMI ID. When set the owner/name lookup is skipped for that pool."
  type        = string
  default     = ""
}

variable "rhel10_ami_id" {
  description = "Explicit RHEL 10 AMI ID. When set the owner/name lookup is skipped for that pool."
  type        = string
  default     = ""
}

variable "rhel8_ami_name_filter" {
  description = "Name glob used to discover the RHEL 8 AMI. Hourly2 = pay-as-you-go; Access2 = BYOS."
  type        = string
  default     = "RHEL-8.*_HVM-*-x86_64-*-Hourly2-GP*"
}

variable "rhel9_ami_name_filter" {
  description = "Name glob used to discover the RHEL 9 AMI."
  type        = string
  default     = "RHEL-9.*_HVM-*-x86_64-*-Hourly2-GP*"
}

variable "rhel10_ami_name_filter" {
  description = "Name glob used to discover the RHEL 10 AMI. RHEL 10 is recent; verify naming in your region."
  type        = string
  default     = "RHEL-10.*_HVM-*-x86_64-*-Hourly2-GP*"
}

variable "amazon_linux_ami_ssm_parameter" {
  description = "SSM public parameter resolving to the Amazon Linux AMI."
  type        = string
  default     = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

variable "ubuntu_ami_ssm_parameter" {
  description = "SSM public parameter resolving to the Ubuntu AMI."
  type        = string
  default     = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

#############################
# Windows compute
#############################

variable "windows_instance_type" {
  description = "Instance type for all Windows servers."
  type        = string
  default     = "t3.medium"
}

variable "windows_server_roles" {
  description = "One entry per Windows server (list length = count, 1-10). Lowercase canonical role -> Role tag / role_<value> group; a \"dc\", \"adc\" or \"rodc\" role also gets Domain_Controller=Enabled. Allowed Windows roles: dc (forest root), adc (additional writable DC), rodc (read-only DC), fileshare, web, client. The FIRST entry must be \"dc\". e.g. [\"dc\", \"web\"]."
  type        = list(string)
  default     = ["dc", "web"]

  validation {
    condition     = length(var.windows_server_roles) <= 10
    error_message = "windows_server_roles must contain at most 10 entries (empty is allowed only when the matching enable_*_compute toggle is false)."
  }
  validation {
    condition     = alltrue([for r in var.windows_server_roles : contains(["dc", "adc", "rodc", "fileshare", "web", "client"], r)])
    error_message = "Allowed Windows roles are: dc, adc, rodc, fileshare, web, client."
  }
  validation {
    # The FIRST entry must be the forest-root DC. windows-adds.yml builds the
    # forest on role_dc and every other Windows play depends on that domain
    # already existing, so the DC has to be instance 1 — not merely present
    # somewhere in the list.
    #
    # try() is required, not decorative: HCL's || does NOT short-circuit around
    # errors, so [0] is still indexed on an empty list and raises "Invalid
    # index" before the || is ever applied. The length() guard alone is a no-op.
    condition     = length(var.windows_server_roles) == 0 || try(var.windows_server_roles[0], null) == "dc"
    error_message = "The FIRST entry of windows_server_roles must be \"dc\" - the forest root domain controller is always the first Windows server. Example: [\"dc\", \"rodc\", \"web\"]."
  }
}

variable "windows_ami_ssm_parameter" {
  description = "SSM public parameter resolving to the Windows AMI (default Windows Server 2022; switch to ...2019... for 2019)."
  type        = string
  default     = "/aws/service/ami-windows-latest/Windows_Server-2022-English-Full-Base"
}

variable "windows_admin_username" {
  description = "Local Windows administrator account name to ensure on first boot."
  type        = string
  sensitive   = true
  default     = "zmsadmin"
}

variable "windows_admin_password" {
  description = "Password for the local Windows administrator account. No default; supply via tfvars or TF_VAR_windows_admin_password."
  type        = string
  sensitive   = true
}

#############################
# Software management (Ansible — handled out-of-band)
#############################

variable "artifact_bucket" {
  description = "Optional S3 bucket of software artifacts (e.g. for Ansible to fetch deb/rpm/MSI). Empty disables the scoped S3 read policy on instances."
  type        = string
  default     = ""
}

#############################
# Ansible control node
#############################

variable "enable_ansible_control" {
  description = "Create the Ansible control node, its secrets, and the SG-to-SG push paths to managed hosts."
  type        = bool
  default     = true
}

variable "ansible_control_instance_type" {
  description = "Instance type for the Ansible control node."
  type        = string
  default     = "t3.medium"
}

variable "control_repo_url" {
  description = "Git URL the control node clones for its Ansible push config. Empty skips the clone/reconverge automation."
  type        = string
  default     = "https://github.com/198sahilaws/ZMS-AWS-Ansible-2.git"
}

variable "control_repo_branch" {
  description = "Branch/checkout for ansible-pull."
  type        = string
  default     = "main"
}

variable "reconverge_minutes" {
  description = "How often the control node converges the estate, in minutes (15-1440). Its own repo refresh runs at half that, minimum 5. Changing it rebuilds the control node. Default 60, as in the Azure lab."
  type        = number
  default     = 60
}

variable "populate_ansible_secret" {
  description = "Populate the single consolidated Ansible credentials secret (SSH key + WinRM account) from Terraform. When false, only the empty container is created and the JSON value is set out of band."
  type        = bool
  default     = true
}

# Additional credentials folded into the single consolidated secret. All
# sensitive, all default to empty — set them in terraform.tfvars (or via
# TF_VAR_*) for the playbooks that need them.
variable "dsrm_password" {
  description = "AD DS DSRM / safe-mode password used by playbooks/windows-adds.yml (consolidated secret key 'dsrm_password')."
  type        = string
  sensitive   = true
  default     = ""
}

variable "domain_join_username" {
  description = "Domain-join account, e.g. ALCOR\\joinadmin (consolidated secret key 'domain_join_username')."
  type        = string
  sensitive   = true
  default     = ""
}

variable "domain_join_password" {
  description = "Password for the domain-join account (consolidated secret key 'domain_join_password')."
  type        = string
  sensitive   = true
  default     = ""
}

variable "mysql_root_password" {
  description = "MySQL root password used by the mysql playbooks (consolidated secret key 'mysql_root_password')."
  type        = string
  sensitive   = true
  default     = ""
}

variable "servicedesk_db_password" {
  description = "Password for the Service Desk 'sdapp' MySQL account (consolidated secret key 'servicedesk_db_password'). Only relevant if this estate has both a 'db' and a 'middleware' Ubuntu role. Empty means the playbooks fall back to mysql_root_password and warn."
  type        = string
  sensitive   = true
  default     = ""
}

variable "samba_password" {
  description = "Samba/SMB share account password used by the linux-fileshare playbook (consolidated secret key 'samba_password')."
  type        = string
  sensitive   = true
  default     = ""
}

variable "ad_domain_name" {
  description = "DNS name of the AD forest the domain controllers build, e.g. corp.example.com. Published as the ADDomain tag on every Windows host. Default alcor.co.in (the forest this lab has always built; the Azure lab's adds example defaults to safemarch.local). Changing it after the forest exists does NOT rename the domain (Ansible only builds a forest once); rebuild the Windows instances instead."
  type        = string
  default     = "alcor.co.in"

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]$", var.ad_domain_name)) && length(var.ad_domain_name) <= 64
    error_message = "ad_domain_name must be a lowercase DNS name with at least two labels and at most 64 characters, e.g. corp.example.com (a single-label name such as \"corp\" is not supported by AD DS)."
  }
}

variable "ad_netbios_name" {
  description = "NetBIOS name of the domain, published as the ADNetBIOS tag. Empty (default) uses the first label of ad_domain_name in upper case, cut to 15 characters (alcor.co.in -> ALCOR)."
  type        = string
  default     = ""

  validation {
    condition     = var.ad_netbios_name == "" || can(regex("^[A-Z0-9][A-Z0-9-]{0,14}$", var.ad_netbios_name))
    error_message = "ad_netbios_name must be 1-15 uppercase letters, digits or hyphens."
  }
}
