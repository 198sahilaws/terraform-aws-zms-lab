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
  description = "Route 53 private hosted zone name. Empty creates no zone and no A records (use empty with domain controllers, whose AD DNS must stay authoritative; a zone named like the forest would answer for it instead). Must not equal ad_domain_name when the estate has a dc."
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

variable "windows_bastion_winrm" {
  description = "Give the Windows bastion a WinRM HTTPS listener (5986), reachable only from the Ansible control node, so playbooks/flow-bastion.yml can run the F5/F6 flow tests from it. Default true, as in the Azure lab. Changing it stops and starts the bastion (user_data)."
  type        = bool
  default     = true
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
# Hosts (keyed by a stable host key, as in the Azure lab)
#############################

variable "linux_hosts" {
  description = <<-EOT
    Linux workloads, keyed by a stable host key (Azure lab decision 6). The key
    is the instance's Terraform identity, its Name tag ("<base>-<key>-<suffix>")
    and its DNS record, so adding, removing or reordering one host never
    touches another. Keys must not collide with windows_hosts keys or with the
    reserved names bastion, winbastion, ansible-control and repo.

      distro     : amazon | ubuntu | rhel | sles -> Distro tag; routes the
                   host to modules/compute-<distro>
      os_version : rhel 8 | 9 | 10, sles 15 | 16 (required for those, and
                   becomes the OSVersion tag); omit for amazon and ubuntu,
                   whose release comes from the *_ami_ssm_parameter
      role       : db | web | middleware | fileshare | client -> Role tag and
                   the role_<value> Ansible group
      size       : optional instance type; null uses <distro>_instance_type
      zone       : optional "1".."n": the n-th availability zone of this
                   estate. Unset spreads hosts by a stable hash of the key, so
                   the AZ never changes when other hosts come and go.
      private_ip : optional fixed private IP inside the host's subnet
      subnet     : private-app (default) | private-k8s | management | public
      tags       : optional extra tags (the contract tags always win)
  EOT
  type = map(object({
    distro     = string
    os_version = optional(string)
    role       = string
    size       = optional(string)
    zone       = optional(string)
    private_ip = optional(string)
    subnet     = optional(string)
    tags       = optional(map(string), {})
  }))
  # The smoke-test shape the old role lists defaulted to: Amazon Linux and
  # Ubuntu db + web. See terraform.tfvars.example for the demo-app recipes.
  default = {
    al-db  = { distro = "amazon", role = "db" }
    al-web = { distro = "amazon", role = "web" }
    ub-db  = { distro = "ubuntu", role = "db" }
    ub-web = { distro = "ubuntu", role = "web" }
  }

  validation {
    condition     = alltrue([for k, _ in var.linux_hosts : can(regex("^[a-z][a-z0-9-]{0,22}$", k))])
    error_message = "linux_hosts keys must be 1-23 characters: lowercase letters, digits, hyphens, starting with a letter."
  }
  validation {
    condition     = alltrue([for h in values(var.linux_hosts) : contains(["amazon", "ubuntu", "rhel", "sles"], h.distro)])
    error_message = "linux_hosts distro must be amazon, ubuntu, rhel or sles."
  }
  validation {
    condition = alltrue([for h in values(var.linux_hosts) : (
      h.distro == "rhel" ? contains(["8", "9", "10"], coalesce(h.os_version, "-")) :
      h.distro == "sles" ? contains(["15", "16"], coalesce(h.os_version, "-")) :
      h.os_version == null
    )])
    error_message = "os_version must be 8, 9 or 10 for rhel and 15 or 16 for sles, and must be omitted for amazon and ubuntu (their release comes from amazon_linux_ami_ssm_parameter / ubuntu_ami_ssm_parameter)."
  }
  validation {
    condition     = alltrue([for h in values(var.linux_hosts) : contains(["db", "web", "middleware", "fileshare", "client"], h.role)])
    error_message = "Allowed Linux roles are: db, web, middleware, fileshare, client (lowercase, used verbatim as an Ansible group name)."
  }
  validation {
    condition     = alltrue([for h in values(var.linux_hosts) : h.subnet == null || contains(["private-app", "private-k8s", "management", "public"], coalesce(h.subnet, "-"))])
    error_message = "linux_hosts subnet must be private-app (default), private-k8s, management or public."
  }
  validation {
    condition     = alltrue([for h in values(var.linux_hosts) : h.zone == null || can(regex("^[1-9]$", coalesce(h.zone, "-")))])
    error_message = "linux_hosts zone must be \"1\" to \"9\" (the n-th availability zone of this estate)."
  }
  validation {
    condition     = alltrue([for h in values(var.linux_hosts) : h.private_ip == null || can(cidrhost("${coalesce(h.private_ip, "-")}/32", 0))])
    error_message = "linux_hosts private_ip must be an IPv4 address."
  }
}

variable "windows_hosts" {
  description = <<-EOT
    Windows workloads, keyed by a stable host key (Azure lab decision 6). Keys
    are at most 8 characters, as in the Azure lab, and distinct from
    linux_hosts keys. Every Windows host goes in the private-app subnets.

      role       : dc (forest root) | adc (additional writable DC) | rodc |
                   fileshare | web | client -> Role tag and the role_<value>
                   Ansible group. Exactly one dc: windows-adds.yml builds a
                   forest on every role_dc host. dc, adc and rodc also get
                   Domain_Controller=Enabled.
      size       : optional instance type; null uses windows_instance_type
      zone       : optional "1".."n", as for linux_hosts
      private_ip : optional fixed private IP. dc, adc and rodc are ALWAYS
                   fixed: without one they get host number
                   dc_ip_host_numbers[role] in their subnet (.10, .11, .12)
      tags       : optional extra tags
  EOT
  type = map(object({
    role       = string
    size       = optional(string)
    zone       = optional(string)
    private_ip = optional(string)
    tags       = optional(map(string), {})
  }))
  # The old default: a forest-root DC and one web server.
  default = {
    dc      = { role = "dc" }
    win-web = { role = "web" }
  }

  validation {
    condition     = alltrue([for k, _ in var.windows_hosts : can(regex("^[a-z][a-z0-9-]{0,7}$", k))])
    error_message = "windows_hosts keys must be 1-8 characters: lowercase letters, digits, hyphens, starting with a letter."
  }
  validation {
    condition     = alltrue([for h in values(var.windows_hosts) : contains(["dc", "adc", "rodc", "fileshare", "web", "client"], h.role)])
    error_message = "Allowed Windows roles are: dc, adc, rodc, fileshare, web, client."
  }
  validation {
    condition     = length(var.windows_hosts) == 0 || length([for h in values(var.windows_hosts) : h if h.role == "dc"]) == 1
    error_message = "Exactly one Windows host must have role dc. A second dc would build a second forest; use adc for an additional writable DC."
  }
  validation {
    condition     = length([for h in values(var.windows_hosts) : h if h.role == "adc"]) <= 1 && length([for h in values(var.windows_hosts) : h if h.role == "rodc"]) <= 1
    error_message = "At most one adc and one rodc (each takes a fixed IP from dc_ip_host_numbers)."
  }
  validation {
    condition     = alltrue([for h in values(var.windows_hosts) : h.zone == null || can(regex("^[1-9]$", coalesce(h.zone, "-")))])
    error_message = "windows_hosts zone must be \"1\" to \"9\" (the n-th availability zone of this estate)."
  }
  validation {
    condition     = alltrue([for h in values(var.windows_hosts) : h.private_ip == null || can(cidrhost("${coalesce(h.private_ip, "-")}/32", 0))])
    error_message = "windows_hosts private_ip must be an IPv4 address."
  }
}

variable "dc_ip_host_numbers" {
  description = "Host number inside its subnet for each domain-controller role that sets no private_ip (cidrhost). Default .10 / .11 / .12, as in the Azure lab. Each DC's /29 (.8-.15 by default) is reserved in its subnet as an explicit subnet CIDR reservation, so AWS never hands those addresses to another instance."
  type        = map(number)
  default = {
    dc   = 10
    adc  = 11
    rodc = 12
  }

  validation {
    condition     = alltrue([for r in ["dc", "adc", "rodc"] : contains(keys(var.dc_ip_host_numbers), r)])
    error_message = "dc_ip_host_numbers must set dc, adc and rodc."
  }
  validation {
    # 8+: the /29 reserved around a DC must not include the four addresses AWS
    # keeps at the start of every subnet; 247 keeps it clear of the broadcast
    # address AWS reserves at the end of a /24 (.248-.255 holds .255).
    condition     = alltrue([for n in values(var.dc_ip_host_numbers) : n >= 8 && n <= 247 && floor(n) == n])
    error_message = "dc_ip_host_numbers must be whole numbers from 8 to 247."
  }
}

#############################
# Linux instance sizes and AMIs (defaults for linux_hosts)
#############################

variable "amazon_linux_instance_type" {
  description = "Default instance type for amazon hosts that set no size."
  type        = string
  default     = "t3.medium"
}

variable "ubuntu_instance_type" {
  description = "Default instance type for ubuntu hosts that set no size."
  type        = string
  default     = "t3.medium"
}

#############################
# SLES AMI selection (hosts with distro = "sles")
#############################

variable "sles_instance_type" {
  description = "Default instance type for sles hosts that set no size."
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
# RHEL AMI selection (hosts with distro = "rhel")
#############################
# RHEL 8, 9 and 10 run side by side: each host picks its major with
# os_version, and only the majors some host uses are looked up. All majors
# share one security group and one Ansible group (distro_rhel); the OSVersion
# tag still allows per-release targeting via the osver_<major> inventory group.

variable "rhel_instance_type" {
  description = "Default instance type for rhel hosts that set no size (all major versions)."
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
  description = "Default instance type for Windows hosts that set no size."
  type        = string
  default     = "t3.medium"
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
  description = "Domain-join account, e.g. SAFEMARCH\\joinadmin (consolidated secret key 'domain_join_username')."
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
