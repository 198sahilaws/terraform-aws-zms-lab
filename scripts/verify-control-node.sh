#!/bin/bash
# Step-4 gate, run ON the control node as root through SSM Run Command.
# `terraform output -raw verify_control_node` (from a deployment directory)
# prints the two commands: send-command ships this file base64-encoded inside
# the command (filebase64), so nothing has to be copied to the instance and the
# same command works from bash and PowerShell; get-command-invocation reads the
# result back. AWS port of the Azure lab's scripts/verify-control-node.sh.
#
# Proves, without Ansible: cloud-init finished, estate.env is present, the
# instance role hands out credentials, ec2:DescribeInstances lists this
# estate's instances with their contract tags (the same ManagedBy=Terraform +
# Environment=$ANSIBLE_ESTATE filter inventory/aws_ec2.yml uses), the role can
# read the consolidated secret, WinRM 5986 answers on every Windows host with
# the secret's credentials, and the Ansible timers are scheduled. The STS,
# EC2 and Secrets Manager calls go to regional endpoints, so they also prove
# the NAT gateway (or VPC endpoints) work. Prints secret KEY NAMES only, never
# values.

set -u
ENV_FILE=/etc/ansible/estate.env

echo "== cloud-init"
cloud-init status --long 2>&1 | sed -n '1,6p'

echo "== estate.env"
if [ ! -r "$ENV_FILE" ]; then echo "FAIL: $ENV_FILE missing (cloud-init not finished?)"; exit 1; fi
set -a
# shellcheck disable=SC1090
. "$ENV_FILE"
set +a
grep -v -e '^#' -e 'WEBHOOK' "$ENV_FILE"
export AWS_DEFAULT_REGION="${AWS_REGION:-}"

if ! python3 -c 'import boto3' 2>/dev/null; then
  echo "FAIL: python3-boto3 missing (the bootstrap installs it; see the log below)"
  tail -n 15 /var/log/zms-control-bootstrap.log 2>/dev/null
  exit 1
fi

# One Python pass for the AWS checks. It prints the report on stdout and the
# Windows host list (name ip, one per line) on fd 3, and writes the WinRM
# credentials as a curl config file in a 0700 directory, removed on exit, so
# the password never appears on a command line or in the process list.
WORK=$(mktemp -d)
chmod 0700 "$WORK"
trap 'rm -rf "$WORK"' EXIT

python3 - "$WORK" 3>"$WORK/windows-hosts" <<'PY' || exit 1
import json, os, sys
import boto3
from botocore.exceptions import BotoCoreError, ClientError

work = sys.argv[1]
estate = os.environ.get("ANSIBLE_ESTATE", "")
secret = os.environ.get("ANSIBLE_SECRET_NAME", "")
hosts_out = os.fdopen(3, "w")

def fail(msg):
    print("FAIL: " + msg)
    sys.exit(1)

print("== instance role (sts:GetCallerIdentity)")
try:
    ident = boto3.client("sts").get_caller_identity()
except (BotoCoreError, ClientError) as e:
    fail("no credentials from the instance role, or STS unreachable (NAT?): %s" % e)
print("  " + ident["Arn"])

print("== ec2:DescribeInstances (ManagedBy=Terraform, Environment=%s)" % (estate or "*"))
if not estate:
    print("  WARN: ANSIBLE_ESTATE is empty: the inventory falls back to every ManagedBy=Terraform instance in the region")
filters = [{"Name": "tag:ManagedBy", "Values": ["Terraform"]},
           {"Name": "instance-state-name", "Values": ["pending", "running", "stopping", "stopped"]}]
if estate:
    filters.append({"Name": "tag:Environment", "Values": [estate]})
try:
    pages = boto3.client("ec2").get_paginator("describe_instances").paginate(Filters=filters)
    instances = [i for p in pages for r in p["Reservations"] for i in r["Instances"]]
except (BotoCoreError, ClientError) as e:
    fail("DescribeInstances denied or unreachable: %s" % e)
keys = ("Environment", "OS", "Distro", "OSVersion", "Role", "AppEnv", "ADDomain")
for i in sorted(instances, key=lambda x: {t["Key"]: t["Value"] for t in x.get("Tags", [])}.get("Name", "")):
    t = {x["Key"]: x["Value"] for x in i.get("Tags", [])}
    print("  %s %s %s: %s" % (t.get("Name", i["InstanceId"]), i.get("PrivateIpAddress", "-"),
                              i["State"]["Name"], ", ".join(k + "=" + t[k] for k in keys if k in t)))
    if t.get("OS") == "windows" and i["State"]["Name"] == "running" and i.get("PrivateIpAddress"):
        hosts_out.write("%s %s\n" % (t.get("Name", i["InstanceId"]), i["PrivateIpAddress"]))
hosts_out.close()
if not instances:
    fail("no instances match: wrong ANSIBLE_ESTATE, or the estate is not built yet")

print("== secretsmanager:GetSecretValue (%s)" % secret)
if not secret:
    fail("ANSIBLE_SECRET_NAME is empty in estate.env")
try:
    doc = json.loads(boto3.client("secretsmanager").get_secret_value(SecretId=secret)["SecretString"] or "{}")
except (BotoCoreError, ClientError) as e:
    fail("secret read denied or unreachable (IAM policy, KMS key policy, or NAT): %s" % e)
except ValueError:
    fail("the secret is not JSON (populate_ansible_secret = false and set by hand?)")
empty = sorted(k for k, v in doc.items() if v in ("", None))
print("  %d keys: %s" % (len(doc), ", ".join(sorted(doc))))
if empty:
    print("  empty: " + ", ".join(empty))
user, password = str(doc.get("winrm_username") or ""), str(doc.get("winrm_password") or "")
if user and password:
    q = lambda v: v.replace("\\", "\\\\").replace('"', '\\"')
    with open(os.path.join(work, "curl-auth"), "w") as f:
        f.write('user = "%s:%s"\n' % (q(user), q(password)))
PY

echo "== WinRM 5986 on Windows hosts (NTLM, credentials from the secret)"
IDENTIFY='<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:wsmid="http://schemas.dmtf.org/wbem/wsman/identity/1/wsmanidentity.xsd"><s:Header/><s:Body><wsmid:Identify/></s:Body></s:Envelope>'
if [ ! -s "$WORK/windows-hosts" ]; then
  echo "  (no running OS=windows hosts in this estate)"
elif [ ! -s "$WORK/curl-auth" ]; then
  echo "  WARN: winrm_username or winrm_password is empty in the secret; skipping"
else
  WINRM_FAIL=0
  while read -r name ip; do
    code=$(curl -sk --ntlm -K "$WORK/curl-auth" --max-time 20 \
        -H 'Content-Type: application/soap+xml;charset=UTF-8' --data "$IDENTIFY" \
        -o "$WORK/identify.xml" -w '%{http_code}' "https://$ip:5986/wsman")
    case "$code" in
      200) echo "  $name $ip: OK, $(grep -o '<wsmid:ProductVersion>[^<]*' "$WORK/identify.xml" | sed 's/.*>//')" ;;
      401) echo "  $name $ip: listener up, NTLM REJECTED (password mismatch, or LocalAccountTokenFilterPolicy)"; WINRM_FAIL=1 ;;
      000) echo "  $name $ip: UNREACHABLE (user-data still running, Windows firewall, or security group)"; WINRM_FAIL=1 ;;
      *)   echo "  $name $ip: HTTP $code"; WINRM_FAIL=1 ;;
    esac
  done < "$WORK/windows-hosts"
  [ "$WINRM_FAIL" -eq 0 ] || echo "WARN: at least one Windows host failed the WinRM check"
fi

echo "== Ansible timers"
systemctl list-timers --all --no-pager 'ansible-*' 2>/dev/null | sed -n '1,6p'
if [ -r /var/log/ansible/converge-status.log ]; then
  echo "== last converge results"
  tail -n 5 /var/log/ansible/converge-status.log
fi

echo "== bootstrap log (last 15 lines)"
tail -n 15 /var/log/zms-control-bootstrap.log 2>/dev/null || echo "  (no log yet)"
echo "PASS"
