locals {
  sfx = var.suffix == "" ? "" : "-${var.suffix}"

  # Appended to the first-boot script when bootstrap_winrm is true. Empty when
  # false, which renders the script byte-for-byte as it was before WinRM
  # support existed. (Kept out of the user_data heredoc: a %{ if } directive
  # inside an indented heredoc defeats its indentation stripping.)
  winrm_block  = var.bootstrap_winrm ? "\n${trimsuffix(local.winrm_script, "\n")}" : ""
  winrm_script = <<-POWERSHELL
    # WinRM over HTTPS (5986), NTLM, as on the Windows workloads. Local accounts
    # need LocalAccountTokenFilterPolicy for remote admin over NTLM.
    try {
      New-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' `
        -Name 'LocalAccountTokenFilterPolicy' -Value 1 -PropertyType DWord -Force | Out-Null
      Enable-PSRemoting -Force -SkipNetworkProfileCheck
      Set-Service -Name WinRM -StartupType Automatic
      $cert = New-SelfSignedCertificate -DnsName $env:COMPUTERNAME -CertStoreLocation Cert:\LocalMachine\My
      Get-ChildItem WSMan:\localhost\Listener | Where-Object { $_.Keys -contains "Transport=HTTPS" } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
      New-Item -Path WSMan:\localhost\Listener -Transport HTTPS -Address * -CertificateThumbPrint $cert.Thumbprint -Force
      Set-Item -Path WSMan:\localhost\Service\Auth\Negotiate -Value $true
      Set-Item -Path WSMan:\localhost\Service\AllowUnencrypted -Value $false
      New-NetFirewallRule -DisplayName "WinRM HTTPS 5986" -Direction Inbound -LocalPort 5986 -Protocol TCP -Action Allow -ErrorAction SilentlyContinue
      Restart-Service WinRM
      Write-Output "WinRM HTTPS listener ready"
    } catch {
      Write-Output "ERROR configuring WinRM: $($_.Exception.Message)"
    }
  POWERSHELL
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

  # WinRM from the Ansible control node only, for the flow tests
  # (playbooks/flow-bastion.yml runs F5/F6/N6 FROM this host). Same rule as the
  # Azure lab's "Ansible -> Bastion 5986".
  dynamic "ingress" {
    for_each = var.bootstrap_winrm && length(var.winrm_source_security_group_ids) > 0 ? [1] : []
    content {
      description     = "WinRM HTTPS from the Ansible control node (flow tests)"
      from_port       = 5986
      to_port         = 5986
      protocol        = "tcp"
      security_groups = var.winrm_source_security_group_ids
    }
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

  # First-boot: ensure the SSM agent runs, set the local admin account, make
  # sure RDP is enabled and, with bootstrap_winrm (default true, as in the Azure
  # lab), stand up a WinRM HTTPS listener on 5986. Ansible never CONFIGURES this
  # host (OS=bastion keeps it out of os_windows and every role_* group); the
  # listener exists only so playbooks/flow-bastion.yml can originate the F5/F6
  # flows from the bastion. Changing bootstrap_winrm changes user_data, which
  # AWS applies by stopping and starting the bastion (no replacement); the
  # script runs at first boot only (<persist>false</persist>), so an existing
  # bastion gets the listener when it is rebuilt or by running the same lines
  # by hand.
  #
  # The user name is a single-quoted PowerShell literal (a single quote in the
  # value is doubled). The password is not in user-data at all: the script
  # reads it from Secrets Manager (decision D5), so $ ` " in it are harmless.
  # The account is (re)added to Administrators on both paths: previously only a
  # newly created account was, so an existing non-admin account stayed unusable.
  user_data = <<-POWERSHELL
    <powershell>
    Start-Transcript -Path "C:\Windows\Temp\winbastion-bootstrap.log" -Append
    $ErrorActionPreference = "Continue"
    Set-Service -Name AmazonSSMAgent -StartupType Automatic
    Start-Service AmazonSSMAgent
    $User = '${replace(var.admin_username, "'", "''")}'
    # The password is NOT in this script (decision D5): it is read at first
    # boot from the secret that holds only the Windows admin password, with
    # this instance's role (modules/windows-credential). Never written to the
    # transcript.
    $Pass = $null
    for ($i = 1; $i -le 30 -and -not $Pass; $i++) {
      try {
        $Pass = ConvertTo-SecureString ((Get-SECSecretValue -SecretId '${var.admin_secret_id}' -Region '${var.aws_region}' -ErrorAction Stop).SecretString) -AsPlainText -Force
      } catch {
        Write-Output "Waiting for the admin password secret (attempt $i of 30): $($_.Exception.Message)"
        Start-Sleep -Seconds 10
      }
    }
    try {
      if (Get-LocalUser -Name $User -ErrorAction SilentlyContinue) {
        Set-LocalUser -Name $User -Password $Pass -PasswordNeverExpires $true
      } else {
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
    Set-ItemProperty -Path 'HKLM:\System\CurrentControlSet\Control\Terminal Server' -Name 'fDenyTSConnections' -Value 0
    Enable-NetFirewallRule -DisplayGroup "Remote Desktop"${local.winrm_block}
    </powershell>
    <persist>false</persist>
  POWERSHELL

  # Role=bastion and OS=bastion (NOT os=windows) so the Ansible aws_ec2 inventory
  # never places this host in os_windows / role_* and no configuration play
  # targets it; only the flow tests reach it, through group os_bastion.
  tags = merge(var.tags, {
    Name = "${var.name_prefix}-winbastion${local.sfx}"
    Role = "bastion"
    OS   = "bastion"
  })
}

resource "aws_eip" "bastion" {
  count    = var.associate_eip ? 1 : 0
  instance = aws_instance.bastion.id
  domain   = "vpc"

  tags = merge(var.tags, { Name = "${var.name_prefix}-winbastion-eip${local.sfx}" })
}
