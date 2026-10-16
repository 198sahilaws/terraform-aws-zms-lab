locals {
  sfx = var.suffix == "" ? "" : "-${var.suffix}"
}

# Resolve the Windows bastion AMI region-agnostically from an SSM public parameter.
data "aws_ssm_parameter" "ami" {
  name = var.ami_ssm_parameter
}

# Internet-facing RDP entry point for the Windows estate. Ingress 3389 is locked
# to admin CIDRs; optional SSH (22) for RDP-less admin tooling.
resource "aws_security_group" "bastion" {
  name        = "${var.name_prefix}-winbastion-sg${local.sfx}"
  description = "Windows bastion: RDP in from admin CIDRs only, egress into the VPC"
  vpc_id      = var.vpc_id

  ingress {
    description = "RDP from approved admin CIDRs"
    from_port   = 3389
    to_port     = 3389
    protocol    = "tcp"
    cidr_blocks = var.bastion_allowed_cidrs
  }

  egress {
    description = "All egress (reach private hosts, SSM endpoints, Windows Update)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.tags, { Name = "${var.name_prefix}-winbastion-sg${local.sfx}" })
}

resource "aws_instance" "bastion" {
  ami                         = data.aws_ssm_parameter.ami.value
  instance_type               = var.instance_type
  subnet_id                   = var.subnet_id
  vpc_security_group_ids      = [aws_security_group.bastion.id]
  iam_instance_profile        = var.iam_instance_profile
  associate_public_ip_address = true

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
    tags        = merge(var.tags, { Name = "${var.name_prefix}-winbastion-root${local.sfx}" })
  }

  # First-boot: ensure the SSM agent runs, set the local admin account, and make
  # sure RDP is enabled. No WinRM listener — this host is for human RDP only and
  # is deliberately NOT managed by Ansible.
  #
  # Structure mirrors modules/compute-windows (see the long note there):
  #   * the admin account is configured FIRST and wrapped in try/catch, because
  #     if this script dies early RDP may still answer while the account the
  #     operator was told to use does not exist;
  #   * Administrators membership is re-asserted on BOTH paths — it used to run
  #     only when the account was created, so an existing non-admin account
  #     stayed unusable;
  #   * passwords are single-quoted PowerShell literals, so a password
  #     containing $ ` or " no longer corrupts the script;
  #   * Start-Transcript leaves evidence when it does go wrong.
  user_data = <<-POWERSHELL
    <powershell>
    Start-Transcript -Path "C:\Windows\Temp\winbastion-bootstrap.log" -Append
    $ErrorActionPreference = "Continue"

    # --- 1. Local admin account (FIRST: most critical) --------------------------
    $User = '${var.admin_username}'
    $Pass = ConvertTo-SecureString '${var.admin_password}' -AsPlainText -Force
    try {
      if (Get-LocalUser -Name $User -ErrorAction SilentlyContinue) {
        Write-Output "Account $User exists - resetting password"
        Set-LocalUser -Name $User -Password $Pass -PasswordNeverExpires $true
      } else {
        Write-Output "Creating account $User"
        New-LocalUser -Name $User -Password $Pass -PasswordNeverExpires -AccountNeverExpires
      }
      Enable-LocalUser -Name $User
      if (-not (Get-LocalGroupMember -Group 'Administrators' -Member $User -ErrorAction SilentlyContinue)) {
        Add-LocalGroupMember -Group 'Administrators' -Member $User
      }
      Write-Output "Local admin account ready: $User"
    } catch {
      Write-Output "ERROR configuring local admin account: $($_.Exception.Message)"
    }

    # --- 2. SSM agent (Session Manager access; non-fatal) -----------------------
    try {
      Set-Service -Name AmazonSSMAgent -StartupType Automatic
      Start-Service AmazonSSMAgent
    } catch { Write-Output "ERROR starting SSM agent: $($_.Exception.Message)" }

    # --- 3. RDP ------------------------------------------------------------------
    try {
      Set-ItemProperty -Path 'HKLM:\System\CurrentControlSet\Control\Terminal Server' -Name 'fDenyTSConnections' -Value 0
      Enable-NetFirewallRule -DisplayGroup "Remote Desktop"
    } catch { Write-Output "ERROR enabling RDP: $($_.Exception.Message)" }

    # --- 4. Self-verification -----------------------------------------------------
    Write-Output "=== BOOTSTRAP VERIFICATION ==="
    Get-LocalUser -Name $User | Format-List Name,Enabled,PasswordExpires
    Get-LocalGroupMember -Group 'Administrators' | Format-Table Name
    Write-Output "=== END VERIFICATION ==="

    Stop-Transcript
    </powershell>
    <persist>false</persist>
  POWERSHELL

  # EC2Launch runs the script above ONCE (`<persist>false</persist>`). Without
  # this flag, editing it — or changing admin_username/admin_password, which are
  # interpolated into it — only rewrites the attribute, and the running host
  # keeps the old account. This host holds no state, so replacement is safe;
  # note it changes the public IP unless associate_eip = true.
  user_data_replace_on_change = true

  # Role=bastion and OS=bastion (NOT os=windows) so the Ansible aws_ec2 inventory
  # never places this host in os_windows / role_* and never targets it.
  tags = merge(var.tags, {
    Name = "${var.name_prefix}-winbastion${local.sfx}"
    Role = "bastion"
    OS   = "bastion"
  })

  lifecycle {
    # `ami` comes from an SSM public parameter that is re-read on every plan and
    # is ForceNew. Microsoft republishes it every Patch Tuesday, so without this
    # an unrelated apply proposes rebuilding the jump host (and, without an EIP,
    # changing its public address). Re-imaging is now deliberate:
    #   terraform apply -replace='module.estate.module.bastion_windows[0].aws_instance.bastion'
    ignore_changes = [ami]
  }
}

resource "aws_eip" "bastion" {
  count    = var.associate_eip ? 1 : 0
  instance = aws_instance.bastion.id
  domain   = "vpc"

  tags = merge(var.tags, { Name = "${var.name_prefix}-winbastion-eip${local.sfx}" })
}
