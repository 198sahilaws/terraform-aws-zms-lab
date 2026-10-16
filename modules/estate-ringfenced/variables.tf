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
  description = "Ordered list of tiers built in EVERY ring. A tier name is simultaneously the subnet's Tier tag, the instance's Role tag, and therefore the role_<value> Ansible group — so the values must be real Linux roles. Order matters twice over: it is the subnet order and the instance order, and those two have to agree for role N to land in tier N's subnet. Append-only, like the subnet list it drives."
  type        = list(string)
  default     = ["web", "middleware", "db", "client"]

  validation {
    condition     = length(var.tiers) > 0 && length(var.tiers) <= 10
    error_message = "tiers must contain between 1 and 10 entries (the compute module caps a pool at 10 hosts)."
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
  description = "CIDRs permitted to SSH to the shared bastion. Set to your admin IP(s); a /32 where possible. 0.0.0.0/0 is permitted (e.g. roaming users) but exposes SSH to the whole internet."
  type        = list(string)
  # NO DEFAULT, matching modules/estate. The `default = []` this replaced meant
  # a direct consumer of this module could apply a complete estate whose only
  # way in — the single shared bastion — admitted nobody, and find out after
  # fourteen instances were running. The deployment layer already validated
  # this; the module did not, so the two disagreed.

  validation {
    condition     = length(var.bastion_allowed_cidrs) > 0
    error_message = "Set bastion_allowed_cidrs to at least one CIDR (use a specific admin /32 where possible)."
  }
}

#############################
# Sizing
#############################

variable "ubuntu_instance_type" {
  description = "Default instance type for ring hosts; overridable per ring via environments[].instance_type."
  type        = string
  default     = "t3.medium"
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

# RENAMED 2026-10-15 from `ansible_repo_volume_size`, which sized a separate
# EBS volume that was attached at /dev/sdf and never formatted or mounted. The
# control repo has always lived on the ROOT volume at /opt/control-repo, so
# this now sizes the thing it actually needs to size.
variable "ansible_control_root_volume_size" {
  description = "Size in GiB of the control node's root EBS volume. This is where /opt/control-repo lives."
  type        = number
  default     = 30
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
  description = "Length of the random lowercase-alphanumeric suffix appended to every resource name (5-7)."
  type        = number
  default     = 6

  # Bound matches modules/estate. Below 5 the suffix stops being a reliable
  # collision guard between two estates in one account; above 7 the composed
  # names start running into per-resource name limits.
  validation {
    condition     = var.random_suffix_length >= 5 && var.random_suffix_length <= 7
    error_message = "random_suffix_length must be between 5 and 7."
  }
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
  # Default aligned with modules/estate 2026-10-15. It was "", so a direct
  # consumer of this module got a control node that cloned nothing, installed
  # no timers and converged no rings — a silent no-op, since an empty URL is a
  # SUPPORTED state (the bootstrap script logs it and disables its own retry
  # timer). The ring-fencing deployment always passed a URL, so this only ever
  # bit someone calling the module directly.
  description = "Git URL the control node clones for its Ansible push config. Empty skips the clone/reconverge automation."
  type        = string
  default     = "https://github.com/198sahilaws/ZMS-AWS-Ansible-2.git"
}

variable "control_repo_branch" {
  description = "Branch the control repo is cloned at and reset --hard to on every bootstrap run."
  type        = string
  default     = "main"
}

variable "reconverge_minutes" {
  description = "Self-converge interval in minutes, injected into the control node for the control repo's own reconverge automation. Not ansible-pull: the control node PUSHES to the rings."
  type        = number
  default     = 15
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
