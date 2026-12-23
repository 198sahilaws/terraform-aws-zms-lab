locals {
  sfx      = var.suffix == "" ? "" : "-${var.suffix}"
  az_count = length(var.subnet_ids)

  # One instance per role entry, round-robining across AZ subnets: server i lands
  # in subnet_ids[i % az_count]. Role is the (lowercase) value the operator
  # assigned -> Role tag -> role_<value> inventory group. A dc/adc/rodc role
  # additionally gets Domain_Controller=Enabled.
  instances = {
    for idx, role in var.windows_server_roles : tostring(idx + 1) => {
      subnet_index = idx % local.az_count
      role         = role
      # Every flavour of domain controller: the forest-root DC, an ADDITIONAL
      # writable DC ("adc"), and a read-only DC.
      is_dc = contains(["dc", "adc", "rodc"], role)
    }
  }

  # First-boot PowerShell: ensure the SSM agent is running, set the local admin
  # account, and stand up a WinRM HTTPS listener on 5986 so the host is
  # immediately manageable by Ansible (ntlm transport over TLS).
  # IMPORTANT: this script must NEVER abort before the local admin account exists.
  # EC2Launch v2 on Windows Server 2016+ stands up its OWN WinRM HTTPS listener on
  # 5986, so if this script dies early the port still answers while the account is
  # missing — Ansible then fails with the misleading
  #   "ntlm: the specified credentials were rejected by the server"
  # on every fresh deploy. The previous version set $ErrorActionPreference="Stop"
  # globally, so a single hiccup (e.g. the SSM service already in a transitional
  # state) silently skipped account creation. Each stage is now wrapped in
  # try/catch, the account is created FIRST, and errors are logged, not fatal.
  # The script itself is winrm-bootstrap.ps1.tftpl next to this file, a plain
  # PowerShell file an editor can highlight and a reviewer can diff (as in the
  # Azure lab's compute module). It renders byte-for-byte to what the inline
  # heredoc it replaced produced, so moving it changed no instance's user_data.
  # Keep it that way: any byte changed in the template (including line endings,
  # which .gitattributes pins to LF) changes user_data on EVERY Windows instance,
  # and AWS stops and starts each one to apply it.
  user_data = templatefile("${path.module}/winrm-bootstrap.ps1.tftpl", {
    admin_username = var.windows_admin_username
    admin_password = var.windows_admin_password
  })
}

# Resolve the Windows AMI region-agnostically from its SSM parameter.
data "aws_ssm_parameter" "ami" {
  name = var.windows_ami_ssm_parameter
}

# Windows workloads accept RDP from the bastion/VPC and WinRM from the control SG.
resource "aws_security_group" "windows" {
  name        = "${var.name_prefix}-windows-sg${local.sfx}"
  description = "Windows workloads: all inbound from the VPC, all outbound"
  vpc_id      = var.vpc_id

  # Allow ALL inbound from within the VPC (every subnet range): RDP, WinRM (5986)
  # from the control node, AD/DNS host-to-host, etc. — without per-port rules.
  # Non-VPC inbound is dropped by the default deny. The bastions are NOT in this
  # group (they keep their own admin-CIDR-locked SGs), so they are excluded.
  ingress {
    description = "All inbound from within the VPC"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    description = "All outbound to anywhere"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.tags, { Name = "${var.name_prefix}-windows-sg${local.sfx}" })
}

resource "aws_instance" "windows" {
  for_each = local.instances

  ami                    = data.aws_ssm_parameter.ami.value
  instance_type          = var.instance_type
  subnet_id              = var.subnet_ids[each.value.subnet_index]
  vpc_security_group_ids = [aws_security_group.windows.id]
  iam_instance_profile   = var.iam_instance_profile
  user_data              = local.user_data

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_size = var.root_volume_size
    volume_type = "gp3"
    encrypted   = true
    kms_key_id  = var.kms_key_id
    tags        = merge(var.tags, { Name = "${var.name_prefix}-windows-${each.key}-root${local.sfx}" })
  }

  tags = merge(
    var.tags,
    {
      Name = "${var.name_prefix}-windows-${each.key}${local.sfx}"
      OS   = "windows"
      Role = each.value.role
    },
    # A "dc"-role Windows server is also flagged as the domain controller.
    each.value.is_dc ? { Domain_Controller = "Enabled" } : {},
    # The forest the Ansible AD plays build or join (inventory/group_vars/
    # os_windows.yml reads these). Only set when the deployment publishes a
    # domain; without them the plays fall back to alcor.co.in / ALCOR. Same
    # tags, same rule as the Azure lab's compute-windows.
    { for tk, tv in { ADDomain = var.ad_domain_name, ADNetBIOS = var.ad_netbios_name } : tk => tv if tv != "" },
  )
}
