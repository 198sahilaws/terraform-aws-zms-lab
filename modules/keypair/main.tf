locals {
  sfx           = var.suffix == "" ? "" : "-${var.suffix}"
  key_name      = var.key_name != "" ? var.key_name : "${var.name_prefix}-key${local.sfx}"
  key_dir       = var.private_key_path != "" ? var.private_key_path : path.root
  pem_file_path = "${local.key_dir}/${local.key_name}.pem"
}

# Generate a fresh SSH key pair. This single key pair is used to reach the
# bastion and all Linux hosts.
resource "tls_private_key" "this" {
  algorithm = var.algorithm
  rsa_bits  = var.algorithm == "RSA" ? var.rsa_bits : null
}

resource "aws_key_pair" "this" {
  key_name   = local.key_name
  public_key = tls_private_key.this.public_key_openssh

  tags = merge(var.tags, { Name = local.key_name })
}

# Write the private key locally for immediate use. On Linux/macOS file_permission
# sets the mode directly (0600). On Windows this Unix mode is IGNORED — the file
# inherits the directory ACL (which includes "Authenticated Users"), so OpenSSH
# refuses the key ("permissions are too open"). terraform_data.key_permissions
# below repairs the Windows ACL so the file works everywhere.
resource "local_sensitive_file" "private_key" {
  content         = tls_private_key.this.private_key_pem
  filename        = local.pem_file_path
  file_permission = "0600"
}

locals {
  # Detect Windows without an external data source: pathexpand("~") returns a
  # drive-letter path ("C:\Users\...") on Windows but a "/..." path on Unix.
  is_windows   = substr(pathexpand("~"), 0, 1) != "/"
  key_abs_path = abspath(local_sensitive_file.private_key.filename)
  key_win_path = replace(local.key_abs_path, "/", "\\")

  # Windows: strip inherited ACEs and grant read to ONLY the current user.
  #
  # NON-FATAL BY DESIGN. icacls exits 1 with "The parameter is incorrect" on any
  # filesystem that does not implement NTFS ACLs:
  #     G:\My Drive\...     Google Drive
  #     OneDrive / Dropbox virtual mounts
  #     \\server\share      SMB/UNC paths
  #     FAT32 / exFAT       USB volumes
  # That is a property of WHERE the file was written, not a broken build. The
  # key pair already exists in AWS, and the Ansible control node reads its copy
  # of the key from Secrets Manager — never from this file. Aborting the apply
  # would throw away a working estate over a local convenience file, so this
  # warns and exits 0 instead.
  #
  # The identity comes from WindowsIdentity::GetCurrent().Name, which yields a
  # fully-qualified "DOMAIN\user" (or "MACHINE\user"). $env:USERNAME is the bare
  # name and fails to resolve for some domain/AzureAD accounts.
  fix_perms_ps = <<-PS
    $ErrorActionPreference = 'Continue'
    $KeyPath = '${local.key_win_path}'
    $Me      = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $Grant   = $Me + ':(R)'
    icacls $KeyPath /inheritance:r /grant:r $Grant 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
      Write-Host ''
      Write-Host 'WARNING: could not restrict permissions on the SSH private key.'
      Write-Host ('  key: ' + $KeyPath)
      Write-Host '  This location does not support NTFS permissions (Google Drive,'
      Write-Host '  OneDrive/Dropbox, a network share, or a FAT/exFAT volume).'
      Write-Host ''
      Write-Host '  The estate is UNAFFECTED. The Ansible control node loads this'
      Write-Host '  key from Secrets Manager, not from this file. Only direct'
      Write-Host '  ssh/scp from THIS machine is affected, because OpenSSH refuses'
      Write-Host '  a key whose permissions it considers too open.'
      Write-Host ''
      Write-Host '  To fix, write the key to a local disk instead - set this in'
      Write-Host '  terraform.tfvars and re-apply:'
      Write-Host '    private_key_path = "C:/Users/<you>/.ssh"'
      Write-Host ''
    }
    exit 0
  PS

  # Unix: re-assert 0600 (already set above; belt-and-suspenders). Tolerant for
  # the same reason — a key on an exFAT stick or an SMB mount cannot be chmod'd.
  fix_perms_sh = <<-SH
    chmod 600 '${local.key_abs_path}' 2>/dev/null || \
      echo "WARNING: could not chmod 600 '${local.key_abs_path}' - this filesystem does not support Unix permissions. Set private_key_path to a local directory if you need to ssh from this machine."
    exit 0
  SH
}

# Repair the private key's on-disk permissions so SSH accepts it on every OS.
# Re-runs whenever the key file is (re)generated.
resource "terraform_data" "key_permissions" {
  triggers_replace = [local_sensitive_file.private_key.id]

  provisioner "local-exec" {
    interpreter = local.is_windows ? ["PowerShell", "-NoProfile", "-Command"] : ["/bin/sh", "-c"]
    command     = local.is_windows ? local.fix_perms_ps : local.fix_perms_sh
  }
}

# Optionally mirror the key into SSM Parameter Store (SecureString).
resource "aws_ssm_parameter" "private_key" {
  count = var.store_in_ssm ? 1 : 0

  name        = "/${var.name_prefix}/ssh/private-key${local.sfx}"
  description = "Private SSH key for ${local.key_name}"
  type        = "SecureString"
  value       = tls_private_key.this.private_key_pem

  tags = merge(var.tags, { Name = "${local.key_name}-ssm" })
}
