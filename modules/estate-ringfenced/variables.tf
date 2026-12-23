#############################
# estate-ringfenced — inputs
#############################

variable "base_name" {
  description = "\"{prefix}-{environment}\" from modules/naming. Every resource name starts here. NOTE the word \"environment\" in that pattern is the ESTATE's identity (the Environment tag), not one of the application rings below — see the header comment in main.tf."
  type        = string
}

variable "tags" {
  description = "Tag map from modules/naming, already applied as provider default_tags. Passed through so resource-level merge() calls can add Name, Role and AppEnv on top."
  type        = map(string)
  default     = {}
}

variable "aws_region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "eu-west-3"
}

#############################
# Environment rings
#############################

variable "environments" {
  description = "Ordered list of application environment rings. Each gets a full copy of the tier stack in its own address block with its own security group. LIST POSITION PICKS THE ADDRESS BLOCK — append freely, never reorder. instance_type overrides ubuntu_instance_type for that ring alone (so a dev ring can be small); cidr pins the ring to a block and breaks the coupling to list position."
  type = list(object({
    name          = string
    cidr          = optional(string)
    instance_type = optional(string)
  }))

  validation {
    condition     = length(var.environments) > 0
    error_message = "environments must contain at least one entry."
  }
  validation {
    condition     = length(distinct([for e in var.environments : e.name])) == length(var.environments)
    error_message = "environment names must be unique."
  }
  validation {
    condition     = alltrue([for e in var.environments : can(regex("^[a-z0-9]+$", e.name))])
    error_message = "environment names must be lowercase alphanumeric with no separators; they appear in subnet names, instance names and DNS labels."
  }
}

variable "tiers" {
  description = "Ordered list of tiers built in EVERY ring. A tier name is simultaneously the subnet's Tier tag, the instance's Role tag and host key (\"<ring>-<tier>\" in DNS), and therefore the role_<value> Ansible group — so the values must be real Linux roles. Order sets the subnet each tier gets, so append new tiers at the end; reordering would move hosts between subnets."
  type        = list(string)
  default     = ["web", "middleware", "db", "client"]

  validation {
    condition     = length(var.tiers) > 0 && length(var.tiers) <= 10
    error_message = "tiers must contain between 1 and 10 entries."
  }
  validation {
    condition     = length(distinct(var.tiers)) == length(var.tiers)
    error_message = "tier names must be unique — they are the instance Name tags in this estate."
  }
  validation {
    condition     = alltrue([for t in var.tiers : contains(["db", "web", "middleware", "fileshare", "client"], t)])
    error_message = "Each tier must be an allowed Linux role: db, web, middleware, fileshare, client. The tier name becomes the Role tag, and modules/compute-ubuntu rejects anything outside this set."
  }
}

#############################
# Network
#############################

variable "tier_os" {
  description = <<-EOT
    Distro per tier, applied in every ring (the Azure lab's tier_os). Tiers not
    listed run Ubuntu. distro: amazon | ubuntu | rhel | sles; os_version: rhel
    8 | 9 | 10, sles 15 | 16 (null = rhel 9, sles 15), none for amazon and
    ubuntu (their release comes from the AMI SSM parameter). Changing a tier's
    distro or version REPLACES that tier's host in every ring.
  EOT
  type = map(object({
    distro     = string
    os_version = optional(string)
  }))
  default = {}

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

variable "vpc_cidr" {
  description = "CIDR for the single shared VPC. Must be large enough for the shared block plus one supernet per ring."
  type        = string
  default     = "10.90.0.0/16"
}

variable "availability_zones" {
  description = "Explicit AZ list. Empty selects the first az_count AZs in the region."
  type        = list(string)
  default     = []
}

variable "az_count" {
  description = "AZs to span when availability_zones is empty. Defaults to 1 — see modules/network-ringfence."
  type        = number
  default     = 1
}

variable "enable_nat_gateway" {
  description = "Create NAT gateways and private default routes."
  type        = bool
  default     = true
}

variable "single_nat_gateway" {
  description = "One shared NAT gateway rather than one per AZ."
  type        = bool
  default     = true
}

variable "private_dns_zone_name" {
  description = "Route 53 private hosted zone name (VPC-internal only). Records are {ring}-{tier}, e.g. prod-web."
  type        = string
  default     = "ringfence.internal.local"
}

variable "private_dns_force_destroy" {
  description = "Delete all records before destroying the zone."
  type        = bool
  default     = true
}

variable "interface_endpoints" {
  description = "AWS service short names to create interface VPC endpoints for."
  type        = list(string)
  default     = ["ssm", "ssmmessages", "ec2messages", "ec2"]
}

variable "enable_s3_gateway_endpoint" {
  description = "Create the S3 gateway VPC endpoint."
  type        = bool
  default     = true
}

#############################
# Shared admin plane
#############################

variable "enable_linux_bastion" {
  description = "Create the Ubuntu SSH bastion in the shared public subnet."
  type        = bool
  default     = true
}

variable "enable_ansible_control" {
  description = "Create the Ansible control node and the consolidated secret in the shared management subnet."
  type        = bool
  default     = true
}

variable "bastion_allowed_cidrs" {
  description = "CIDRs permitted to SSH to the bastion. A /32 where possible."
  type        = list(string)
  default     = []
}

#############################
# Sizing
#############################

variable "ubuntu_instance_type" {
  description = "Default instance type for Ubuntu ring hosts, and for every other distro whose own type below is null; overridable per ring via environments[].instance_type."
  type        = string
  default     = "t3.medium"
}

variable "amazon_linux_instance_type" {
  description = "Default instance type for Amazon Linux ring hosts (tier_os). Null uses ubuntu_instance_type."
  type        = string
  default     = null
}

variable "rhel_instance_type" {
  description = "Default instance type for RHEL ring hosts (tier_os). Null uses ubuntu_instance_type. Avoid 1 GiB sizes: dnf can run out of memory."
  type        = string
  default     = null
}

variable "sles_instance_type" {
  description = "Default instance type for SLES ring hosts (tier_os). Null uses ubuntu_instance_type. Avoid 1 GiB sizes: zypper can run out of memory."
  type        = string
  default     = null
}

variable "amazon_linux_ami_ssm_parameter" {
  description = "SSM public parameter resolving to the Amazon Linux AMI (tiers on distro amazon)."
  type        = string
  default     = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

variable "bastion_instance_type" {
  description = "Instance type for the Ubuntu bastion."
  type        = string
  default     = "t3.micro"
}

variable "ansible_control_instance_type" {
  description = "Instance type for the Ansible control node. This node converges every ring, so it carries more work here than in a single-environment estate."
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
  description = "Create a dedicated KMS key for EBS encryption."
  type        = bool
  default     = true
}

variable "kms_key_id" {
  description = "Existing KMS key ARN/ID when create_kms_key is false. Null uses the account default EBS key."
  type        = string
  default     = null
}

variable "key_pair_name" {
  description = "EC2 key pair name. Empty derives \"{base_name}-key-{suffix}\". ONE key for the whole estate, every ring included — the rings are separated at the network layer, not by credential."
  type        = string
  default     = ""
}

variable "store_private_key_in_ssm" {
  description = "Also store the generated private key as a SecureString SSM parameter."
  type        = bool
  default     = false
}

variable "private_key_path" {
  description = "Directory to write the generated .pem into. EMPTY = the root deployment directory. Set a LOCAL disk path if the project lives on Google Drive, OneDrive, Dropbox or a network share — those cannot hold the permissions OpenSSH requires."
  type        = string
  default     = ""
}

variable "random_suffix_length" {
  description = "Length of the random alphanumeric stack suffix appended to every resource name."
  type        = number
  default     = 6
}

variable "artifact_bucket" {
  description = "Optional S3 bucket of software artifacts. Empty disables the S3 read policy."
  type        = string
  default     = ""
}

#############################
# Ansible control node
#############################

variable "control_repo_url" {
  description = "Git URL the control node clones for its Ansible config. Empty skips the clone/converge automation."
  type        = string
  default     = ""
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
  description = "Populate the consolidated Ansible credentials secret from Terraform. When false only the empty container is created."
  type        = bool
  default     = true
}

variable "mysql_root_password" {
  description = "MySQL root password for the db host in every ring (consolidated secret key 'mysql_root_password')."
  type        = string
  sensitive   = true
  default     = ""
}

variable "servicedesk_db_password" {
  description = "Password for the Service Desk 'sdapp' MySQL account (consolidated secret key 'servicedesk_db_password'). One value across all rings, like mysql_root_password — the rings are separated by network, not by credential. Empty means the playbooks fall back to the root password and say so."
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

variable "windows_admin_username" {
  description = "Written into the consolidated secret as winrm_username. There are no Windows hosts in this estate, so it exists only to keep the secret's key set identical to the other deployments'."
  type        = string
  sensitive   = true
  default     = ""
}
