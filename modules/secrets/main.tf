locals {
  sfx = var.suffix == "" ? "" : "-${var.suffix}"
}

# One consolidated secret per deployment holding ALL Ansible credentials as a JSON
# document, so every playbook reads a single secret:
#   { ssh_private_key, winrm_username, winrm_password, dsrm_password,
#     domain_join_username, domain_join_password, mysql_root_password,
#     servicedesk_db_password, samba_password }
# SSH is mirrored from the generated key and WinRM from the Windows admin inputs;
# the rest are driven by terraform.tfvars (empty by default).
#
# KEEP THIS LIST AND THE ANSIBLE CONSUMERS IN STEP. Every key here is read by
# name on the Ansible side via `(lookup('amazon.aws.aws_secret', ...) | from_json).<key>`.
# A key that Ansible reads but Terraform never writes does not error — it
# resolves to an empty string and silently takes whatever fallback the playbook
# defines. That is exactly how servicedesk_db_password went missing for as long
# as it did: the Service Desk app account quietly shared the MySQL root
# password. If you add a consumer, add the producer here in the same change.
resource "aws_secretsmanager_secret" "ansible" {
  name        = "${var.name_prefix}/ansible-credentials${local.sfx}"
  description = "Consolidated Ansible credentials (SSH private key + WinRM account)"

  recovery_window_in_days = var.recovery_window_in_days

  tags = merge(var.tags, { Name = "${var.name_prefix}-ansible-credentials${local.sfx}" })
}

resource "aws_secretsmanager_secret_version" "ansible" {
  count = var.set_secret ? 1 : 0

  secret_id = aws_secretsmanager_secret.ansible.id
  secret_string = jsonencode({
    ssh_private_key      = var.ssh_private_key
    winrm_username       = var.winrm_username
    winrm_password       = var.winrm_password
    dsrm_password        = var.dsrm_password
    domain_join_username = var.domain_join_username
    domain_join_password = var.domain_join_password
    mysql_root_password  = var.mysql_root_password
    samba_password       = var.samba_password

    # Read by playbooks/servicedesk-db.yml (creates the account) and
    # playbooks/servicedesk-middleware.yml (connects with it). Both fall back to
    # mysql_root_password when this is empty, so an unset value degrades to the
    # old behaviour rather than breaking the converge.
    servicedesk_db_password = var.servicedesk_db_password
  })
}
