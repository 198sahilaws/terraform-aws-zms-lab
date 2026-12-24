# ZMS AWS Lab — Modular, Secure Terraform Infrastructure

A highly modular, variable-driven Terraform stack that builds a secure, multi-AZ
AWS estate: a VPC with public / application / EKS / **management** subnet tiers,
high-availability NAT, a single bastion SSH entry point, private Linux and Windows
workloads, a Route 53 private zone, KMS-encrypted storage, and a dedicated
**Ansible control node** for push-based software management.

Every meaningful value is driven by an input variable with a documented default.
Every example is deployable with **only `terraform.tfvars` edits** — names, tags,
sizes, CIDRs, distros and the control plane. A different machine list is one edit
to the host maps in a copy of an example's `main.tf`.

The estate is composed **once**, in `modules/estate/`, and consumed by four
interchangeable root modules under `examples/`, the same four as the Azure lab. Pick the one that matches the
lab you want and run Terraform from that directory — see
**[Examples](#examples)**.

---

## Table of contents

1. [Examples](#examples)
2. [Highlights](#highlights)
3. [Architecture](#architecture)
4. [Repository structure](#repository-structure)
5. [Module reference](#module-reference)
6. [Design principles](#design-principles)
7. [Prerequisites](#prerequisites)
8. [Quick start](#quick-start)
9. [State backend](#state-backend)
10. [Naming & tagging](#naming--tagging)
11. [Random stack suffix](#random-stack-suffix)
12. [Security model](#security-model)
13. [Networking](#networking)
14. [DNS](#dns)
15. [Key management](#key-management)
16. [Bastion](#bastion)
17. [Compute — Linux & Windows](#compute--linux--windows)
18. [Instance IAM / SSM](#instance-iam--ssm)
19. [Secrets](#secrets)
20. [Ansible control node & software management](#ansible-control-node--software-management)
21. [Connecting to instances](#connecting-to-instances)
22. [Estate input variables](#estate-input-variables)
23. [Estate outputs](#estate-outputs)
24. [Per-module inputs](#per-module-inputs)
25. [Building your own shape](#building-your-own-shape)
26. [Bring-up & apply order](#bring-up--apply-order)
27. [Tear-down](#tear-down)
28. [Validation & known limitations](#validation--known-limitations)
29. [Troubleshooting](#troubleshooting)
30. [Running more than one deployment](#running-more-than-one-deployment)

---

## Examples

Terraform is **not** run from the repository root. The estate is composed once in
`modules/estate/` and consumed by root modules under `examples/`, each with
its own state file, its own `terraform.tfvars`, and its own generated `.pem`. Run
`terraform` from the deployment directory you want.

| Deployment | Machines | Bastion | Use it when |
|---|---|---|---|
| [`examples/adds`](examples/adds) | 1 forest-root DC + 1 additional writable DC + 1 RODC + 1 domain-joined client + 1 domain-joined SMB file server | Windows (RDP) | You want an Active Directory forest to test against |
| [`examples/web-app`](examples/web-app) | 1 Ubuntu web + 1 Ubuntu middleware + 1 Ubuntu DB + 1 Ubuntu client; the client and the control node each in a subnet of their own | Ubuntu (SSH) | You want a genuine three-tier Linux stack (web → middleware → db) |
| [`examples/multi-environment-ring-fencing`](examples/multi-environment-ring-fencing) | That same four-host stack replicated into 2–3 isolated rings (prod/uat/dev), each tier on the distro `tier_os` gives it (Ubuntu by default, the same in every ring), plus one shared bastion and control node — 14 instances at three rings | Ubuntu (SSH), shared | You want to see environment isolation, and to prove it holds |
| [`examples/web-app-adds`](examples/web-app-adds) | The `web-app` stack on Amazon Linux, Ubuntu, RHEL or SLES (one distro for all four tiers, or per tier) + a forest-root DC + an RODC; client, DCs and control node each in a subnet of their own | Windows (RDP) in the example tfvars; `bastion_type` picks linux, windows, both or none | You want the Service Desk and an AD forest together, or a tier on another distro |

Every deployment also builds the shared infrastructure: VPC with four subnet
tiers, NAT, Route 53 private zone, KMS key, IAM, the consolidated Secrets Manager
secret, and the **Ansible control node**. `web-app` and `web-app-adds` add three
private subnets of their own (`extra_subnets`): `client` (the client), `infra` (the
DCs in web-app-adds; empty in web-app) and `ansible-management` (the control node),
as in the Azure lab; see [Extra subnets](#extra-subnets). `multi-environment-ring-fencing` is the
one exception to the subnet layout: it composes `modules/estate-ringfenced` and
`modules/network-ringfence`, which carve the VPC into a shared admin `/20` plus
one `/20` per ring instead of four tier-per-AZ subnets.

```bash
cd examples/web-app
cp terraform.tfvars.example terraform.tfvars
$EDITOR terraform.tfvars          # at minimum: bastion_allowed_cidrs
cp secrets.auto.tfvars.example secrets.auto.tfvars
$EDITOR secrets.auto.tfvars       # the passwords it lists
terraform init && terraform apply
```

### Fixed vs. exposed

Every example **hardcodes the estate's shape** — the machine list, the role
of each machine, which bastion exists — and expose only what legitimately varies
per operator: region, CIDRs, AZs, admin CIDRs, instance sizes, credentials, and
the Ansible repo settings. That is the point of them: the shape is the
deployment's identity, and it is checked into git rather than living in an
un-versioned `terraform.tfvars`.

If you need a different shape, copy the closest example to a new directory under
`examples/` and edit its host maps: the estate module takes any `linux_hosts` /
`windows_hosts` (see [Building your own shape](#building-your-own-shape)). There
is no catch-all deployment any more. `examples/custom`, which mirrored every
estate input by hand, was removed, as the Azure lab removed its own: a mirror
that silently drops any input nobody remembered to copy is worse than editing
one explicit `main.tf`.

### Why two writable DCs need two different roles

`windows_hosts` in the `adds` deployment holds `dc`, `adc`, `rodc`, `client` and
`share` (role `fileshare`), the same keys as the Azure lab's adds example, with
one `dc` and one `adc` rather than two `dc`s. The Ansible playbook
`windows-adds.yml` runs `microsoft.ad.domain`, which **creates a forest**, against
every host in `role_dc` — so two hosts tagged `Role=dc` would each build their own
`safemarch.local` rather than one joining the other. `role_adc` is promoted into the
**existing** forest by `windows-adc.yml` (`microsoft.ad.domain_controller`,
writable). The estate module rejects a second `dc` (and a second `adc` or `rodc`).

The three DCs have **fixed private IPs**, `.10`, `.11` and `.12` of their subnets
(`terraform output domain_controller_ips`); see
[Fixed domain-controller IPs](#fixed-domain-controller-ips).

The `share` host exists to give `playbooks/windows-share.yml` somewhere to land;
`converge.sh` has always run that play, and until now no deployment provided a
`role_fileshare` Windows host for it. It is a plain domain member (no
`Domain_Controller` tag), so `windows-domain-join.yml` joins it first and the
share play then publishes `C:\Shares\data` read-only to `Authenticated Users` —
a principal that only means anything once the host is in the forest, which is why
the join has to come first. Read the path back with
`terraform output windows_fileshare_unc`. No security-group change was needed for
SMB: the Windows SG already admits every port from the whole VPC.

---

## Highlights

- **10 composable modules**, wired only through inputs/outputs — no module reaches
  into another's internals.
- **Four subnet tiers per AZ**: public, private application, private EKS (future
  use), and a dedicated **management** tier that hosts the Ansible control node.
- **Private by default**: workloads have no public IPs; the bastion is the only
  internet-facing SSH entry point, locked to an admin CIDR allow-list.
- **Defence in depth at the edge**: IMDSv2 enforced, KMS-encrypted EBS,
  least-privilege IAM, and SSM/EC2/S3 VPC endpoints keeping management traffic
  off the public internet. Note that this stops at the VPC boundary — see
  [Compute](#compute--linux--windows) for the deliberately flat east-west
  security-group posture inside it.
- **Consistent naming & tagging** from a single source of truth, plus a random
  alphanumeric suffix appended to every resource name for global uniqueness.
- **Ansible-ready**: a private control node with EC2-inventory + Secrets Manager
  IAM, a WinRM listener bootstrap on Windows, and a discovery tag contract
  (`OS` / `Role` / `Environment`).
- **Local state backend** — no S3/DynamoDB required to get started.

---

## Architecture

```
                          Internet
                             │
                        ┌────┴────┐
                        │   IGW   │
                        └────┬────┘
        ┌────────────────────┼────────────────────┐
        │  Public subnet AZ-a │  Public subnet AZ-b │   map_public_ip configurable
        │   ┌──────────┐ NATa │        NATb         │   SSH 22 ← admin CIDR only
        │   │ Bastion  │      │                     │
        └───┴────┬─────┴──────┴──────────┬──────────┘
                 │ SSH                    │ SSH / RDP
   ┌─────────────┴───────────┐ ┌──────────┴──────────────┐
   │ Private app subnet AZ-a │ │ Private app subnet AZ-b │  no public IPs
   │  Amazon Linux / Ubuntu  │ │  Amazon Linux / Ubuntu  │  IMDSv2, encrypted EBS
   │  Windows  ◀── each host in its zone (or hashed AZ) ──▶ │
   └─────────────────────────┘ └─────────────────────────┘
   ┌─────────────────────────┐ ┌─────────────────────────┐
   │ Private EKS subnet AZ-a │ │ Private EKS subnet AZ-b │  tagged for future EKS
   └─────────────────────────┘ └─────────────────────────┘
   ┌─────────────────────────┐
   │ Management subnet AZ-a  │   single subnet (private, NAT egress)
   │  • ansible-control      │   secret names injected via user-data
   └─────────────────────────┘

   VPC endpoints: ssm, ssmmessages, ec2messages, ec2 (interface) + s3 (gateway)
   Route 53 private zone: A record per host — bastion, winbastion, ansible-control,
                          repo, and every linux_hosts / windows_hosts key
                          (none in examples/adds: the DCs are its DNS)
```

Management push paths. These are **not** SG-to-SG rules — the repo contains no
`aws_security_group_rule` resources at all. Each workload SG simply admits every
port from the VPC CIDR, so the control node reaches its targets the same way any
other in-VPC host would:

```
   ansible-control ──SSH/22──────▶ Linux workloads    (inside the VPC CIDR)
   ansible-control ──WinRM/5986──▶ Windows workloads  (inside the VPC CIDR)
   bastion ─────────SSH/22───────▶ ansible-control    (admin access)
```

Module composition (values flow only through inputs/outputs):

```
root ── naming ──▶ base_name + merged tags (single source of truth)
     ├─ network ──▶ VPC, IGW, 2× NAT, public/app/eks/management subnets, route tables, VPC endpoints
     ├─ keypair ──▶ TLS key pair + aws_key_pair + local .pem (bastion + all Linux hosts)
     ├─ deployment ▶ instance IAM role/profile (SSM core for Session Manager access)
     ├─ secrets ──▶ one consolidated Secrets Manager secret (JSON: SSH key + WinRM account)
     ├─ ansible-control ▶ control node in the management subnet: SG, IAM, instance
     ├─ bastion ──▶ Ubuntu jump host in a public subnet (only SSH ingress)
     ├─ bastion-windows ▶ optional Windows jump host in a public subnet (RDP)
     ├─ compute-amazonlinux ▶ Amazon Linux 2023, private
     ├─ compute-ubuntu ▶ Ubuntu 24.04, private
     ├─ compute-sles ▶ optional SLES 15 SP7 / 16, private
     ├─ compute-rhel ▶ optional RHEL 8 / 9 / 10, private
     ├─ compute-windows ▶ Windows 2019 + 2022, private, WinRM from control
     └─ dns ──────▶ private hosted zone + dynamic A records for every host
```

---

## Repository structure

```
.
├── examples/                # ROOT MODULES — run terraform from one of these
│   ├── adds/                   #   AD forest: dc + adc + rodc + client + fileshare, Windows bastion
│   ├── web-app/                #   Ubuntu web + middleware + db + client, Ubuntu bastion
│   ├── multi-environment-ring-fencing/
│   │                           #   that stack x 2-3 isolated rings + shared admin plane
│   └── web-app-adds/           #   that stack on any distro + dc + rodc, extra subnets
│       ├── main.tf             #   naming + estate call (the fixed shape)
│       ├── variables.tf        #   operator inputs: distro, sizes, CIDRs, forest
│       ├── outputs.tf          #   estate outputs + AD checks + quick_reference
│       ├── providers.tf        #   AWS provider + default_tags
│       ├── versions.tf         #   required_version, providers, local backend
│       ├── terraform.tfvars.example     # shape, sizes, CIDRs -- no passwords
│       └── secrets.auto.tfvars.example  # the passwords (copy to secrets.auto.tfvars)
├── scripts/
│   └── verify-control-node.sh  # control-node gate, sent via SSM (output verify_control_node)
├── control-repo/               # SEPARATE git repo (ansible-aws-zms-lab), gitignored here
├── README.md
└── modules/
    ├── estate/                 # composes everything below into one estate
    │   ├── main.tf             #   KMS key, random suffix, all module wiring
    │   ├── variables.tf        #   the 70 estate inputs
    │   ├── outputs.tf          #   56 outputs
    │   └── templates/          #   connection-details.tftpl
    ├── estate-ringfenced/      # sibling of estate/: per ring, one compute module per distro tier_os uses
    ├── naming/                 # standardised names + merged tags (locals only, no resources)
    ├── network/                # VPC, IGW, NAT GWs, 4 subnet tiers + extra_subnets, route tables, VPC endpoints
    ├── network-ringfence/      # sibling of network/: shared /20 + one /20 per ring, /24 per tier
    ├── dns/                    # Route 53 private hosted zone + dynamic A records
    ├── keypair/                # TLS key pair + aws_key_pair + local .pem (+ optional SSM)
    ├── deployment/             # instance IAM role/profile (SSM core + optional S3 read)
    ├── secrets/                # one consolidated Secrets Manager secret (JSON)
    ├── windows-credential/     # Windows admin password secret + Windows-only instance role
    ├── ansible-control/        # private Ansible control node + cloud-init.yaml
    ├── bastion/                # Ubuntu bastion (SSH entry point)
    ├── bastion-windows/        # Windows bastion (RDP entry point)
    ├── compute-amazonlinux/    # Amazon Linux 2023 workloads
    ├── compute-ubuntu/         # Ubuntu 24.04 workloads
    ├── compute-sles/           # SLES 15 SP7 / 16 workloads
    ├── compute-rhel/           # RHEL 8 / 9 / 10 workloads
    └── compute-windows/        # Windows Server 2019 + 2022 workloads
```

**`modules/naming` is called from the root, not from `modules/estate`.** Each
deployment's `providers.tf` needs the merged tag map for `default_tags`, and a
provider configuration must not depend on an output of a module it is itself
configuring. The root therefore resolves naming and passes `base_name` + `tags`
down into the estate.

---

## Module reference

| Module | Purpose | Key resources |
|---|---|---|
| `estate` | Composes every module below into one complete estate. Owns the random suffix and the optional KMS key. Declares no provider and no backend — that is the root's job. | `random_string`, `aws_kms_key`/`aws_kms_alias`, `local_file`, and the 13 module calls |
| `naming` | Single source of truth for names + merged tags. No AWS resources. Called from each ROOT, not from `estate`. | locals only (`base_name`, `tags`) |
| `network` | VPC, internet gateway, per-AZ NAT, four subnet tiers, route tables, VPC endpoints. | `aws_vpc`, `aws_internet_gateway`, `aws_subnet` ×4 tiers, `aws_eip`/`aws_nat_gateway`, `aws_route_table`/`aws_route`, `aws_vpc_endpoint` (interface + s3), endpoint SG |
| `keypair` | Generates an SSH key pair; writes the private key locally; optional SSM mirror. | `tls_private_key`, `aws_key_pair`, `local_sensitive_file`, optional `aws_ssm_parameter` |
| `deployment` | IAM instance profile for managed hosts: SSM core (+ scoped S3 read). | `aws_iam_role`, `aws_iam_role_policy_attachment`, optional `aws_iam_role_policy`, `aws_iam_instance_profile` |
| `secrets` | One consolidated Secrets Manager secret (JSON: SSH key + WinRM account). | `aws_secretsmanager_secret`, optional `aws_secretsmanager_secret_version` |
| `ansible-control` | Private control node + IAM (EC2 inventory + secrets read + SSM core). | `aws_security_group`, `aws_iam_role`/policies/profile, `aws_instance` |
| `bastion` | Ubuntu jump host in a public subnet; the only public SSH ingress. | `aws_security_group`, `aws_instance`, `aws_eip` |
| `bastion-windows` | Optional Windows jump host in a public subnet; RDP entry point. Tagged `OS=bastion` so Ansible never targets it. | `aws_security_group`, `aws_instance`, `aws_eip` |
| `compute-amazonlinux` | Amazon Linux 2023 workloads, private. AMI via SSM public parameter. | `aws_security_group`, `aws_instance` (for_each), `aws_ssm_parameter` |
| `compute-ubuntu` | Ubuntu 24.04 workloads, private. AMI via SSM public parameter; snap-aware SSM agent enable. | `aws_security_group`, `aws_instance` (for_each), `aws_ssm_parameter` |
| `compute-sles` | Optional SLES 15 SP7 / 16 workloads, private. One pool per release; AMI by owner + name filter. | `aws_security_group`, `aws_instance` (for_each), `aws_ami` (for_each) |
| `compute-rhel` | Optional RHEL 8 / 9 / 10 workloads, private. One pool per major; AMI by owner + name filter. | `aws_security_group`, `aws_instance` (for_each), `aws_ami` (for_each) |
| `compute-windows` | Windows Server 2019 + 2022 workloads, private, WinRM listener. | `aws_security_group`, `aws_instance` (for_each) |
| `dns` | Route 53 private hosted zone + one A record per host. | `aws_route53_zone`, `aws_route53_record` (for_each) |

---

## Design principles

1. **Modularity** — every concern is an independent module; composition happens
   only at the root via explicit inputs/outputs.
2. **Variable-driven** — no magic strings. CIDRs derive from `vpc_cidr` via
   `cidrsubnet()`; AMIs resolve at plan time from SSM public parameters (region- and
   account-agnostic); sizes, counts, and names are all variables.
3. **Custom naming** — one convention, `{prefix}-{environment}-{component}-{suffix}`,
   produced centrally and overridable from one place.
4. **Consistent multi-tagging** — a standard tag set plus arbitrary user tags, applied
   both via the provider `default_tags` block and per-resource `Name`/role merges.
5. **Security first at the perimeter** — private by default, least-privilege IAM,
   IMDSv2, KMS encryption, VPC endpoints, secrets out of code/state. East-west
   traffic inside the VPC is deliberately unrestricted; see
   [Compute](#compute--linux--windows).
6. **Clean versions & state** — pinned `required_version` and provider versions; a
   local backend that needs no external infrastructure.

---

## Prerequisites

- **Terraform** `>= 1.5`
- **Providers** (pinned in `versions.tf`): `hashicorp/aws ~> 5.0`,
  `hashicorp/tls ~> 4.0`, `hashicorp/local ~> 2.4`, `hashicorp/random ~> 3.6`
- **AWS credentials** with permission to create VPC, EC2, IAM, KMS, Route 53,
  Secrets Manager, and SSM resources
- No hardcoded account IDs, regions, or AMI IDs — the region is a variable and AMIs
  resolve from SSM public parameters.

---

## Quick start

Choose a deployment and run Terraform **from that directory**.

```bash
# An Active Directory forest (2 writable DCs + RODC + client + file server)
cd examples/adds
cp terraform.tfvars.example terraform.tfvars
cp secrets.auto.tfvars.example secrets.auto.tfvars
# Minimum edits:
#   terraform.tfvars:     bastion_allowed_cidrs  = ["YOUR.ADMIN.IP/32"]
#   secrets.auto.tfvars:  windows_admin_password, dsrm_password   (or export TF_VAR_*)

# ...or a three-tier Ubuntu stack
cd examples/web-app
cp terraform.tfvars.example terraform.tfvars
cp secrets.auto.tfvars.example secrets.auto.tfvars
# Minimum edits:
#   terraform.tfvars:     bastion_allowed_cidrs  = ["YOUR.ADMIN.IP/32"]
#   secrets.auto.tfvars:  mysql_root_password, servicedesk_db_password

# ...or the Service Desk on the distro of your choice plus an AD forest
cd examples/web-app-adds
cp terraform.tfvars.example terraform.tfvars        # section 4: linux_distro / tier_os
cp secrets.auto.tfvars.example secrets.auto.tfvars
# Minimum edits:
#   terraform.tfvars:     bastion_allowed_cidrs  = ["YOUR.ADMIN.IP/32"]
#   secrets.auto.tfvars:  windows_admin_password, dsrm_password,
#                         mysql_root_password, servicedesk_db_password

terraform init
terraform plan
terraform apply
```

After apply, the consolidated Ansible credentials secret is already populated —
see [Ansible control node](#ansible-control-node--software-management). The
generated `connection-details.txt` and the `.pem` land in the deployment
directory you applied from.

---

## State backend

State is stored on the **local filesystem** (`backend "local"` in each
deployment's `versions.tf`, path `terraform.tfstate`). No bucket or lock table is
required.

**Each deployment has its own independent state file**, in its own directory.
That is what lets `adds`, `web-app`, `web-app-adds` and the ring fence be applied and destroyed without
touching one another — there is no shared state and no workspace juggling.

```bash
cd examples/web-app
terraform init                                   # uses ./terraform.tfstate
terraform init -backend-config="path=/secure/loc/terraform.tfstate"   # relocate
```

Operational notes for local state:

- The state file contains resource metadata — including the generated **private
  key** and **secret ARNs** — in plaintext. Restrict its permissions, keep it out of
  Git (the provided `.gitignore` does this), and rely on full-disk encryption.
- There is **no locking** — never run `apply` from two places against the same state.
- Back it up. Losing it orphans the resources Terraform created.

---

## Naming & tagging

The `naming` module is the single source of truth. It produces:

- **`base_name`** = `lower("{name_prefix}-{environment}")`, e.g. `zms-dev`.
- **`tags`** = `merge(standard_tags, var.tags, { ManagedBy = "Terraform" })` — the
  standard set is `Environment`, `Owner`, `Project`, `ManagedBy = "Terraform"`,
  `CostCenter`, each driven by its own variable; arbitrary user `tags` are merged on
  top, except `ManagedBy`, which the inventory filters on and nothing can override.

### Tag contract (identical to the Azure lab)

These keys and values are shared with `zms-azure-terraform-lab`, so the two Ansible
repos build the same inventory groups (`os_*`, `distro_*`, `osver_*`, `role_*`,
`env_*`, `appenv_*`) from them. Contract tags are merged **last** on every instance,
so neither `var.tags` nor anything else can change them.

| Host | Tags |
|---|---|
| Every resource | `Environment`, `Owner`, `Project`, `ManagedBy=Terraform`, `CostCenter` |
| Linux workload | `OS=linux`, `Distro=ubuntu\|rhel\|sles\|amazon`, `Role`, `OSVersion` (rhel 8/9/10, sles 15/16) |
| Windows workload | `OS=windows`, `Role`, `Domain_Controller=Enabled` (dc/adc/rodc), `ADDomain` + `ADNetBIOS` (when `publish_ad_domain`) |
| Ansible control node | `OS=linux`, `Role=ansible-control` (no `Distro`) |
| Linux bastion | `Role=bastion` (no `OS`) |
| Windows bastion | `OS=bastion`, `Role=bastion` |
| Ring-fencing | `AppEnv=<ring>` on ring hosts, `AppEnv=shared` on the control node and bastion |
| Subnets | `Tier=public\|private-app\|private-k8s\|management`, or the `extra_subnets` name (`client`, `infra`, `ansible-management` in web-app-adds; ring tiers in ring-fencing) |

AWS-only differences: `Name` (how EC2 shows a resource name; Azure keeps it in the
resource itself), `Distro=amazon` (no Azure counterpart) and the EKS subnet-discovery
tags. `examples/adds` and `examples/web-app-adds` set `publish_ad_domain = true`, so
their Windows hosts carry `ADDomain` / `ADNetBIOS` from `ad_domain_name` (default
`safemarch.local`) and `ad_netbios_name` (default: derived, `SAFEMARCH`).

Tags are applied **two ways** for full coverage:

1. Provider **`default_tags`** (in `providers.tf`) — applied automatically to every
   taggable resource.
2. Resource-level **`merge(var.tags, { Name = "...", ... })`** — adds the per-resource
   `Name` and the contract tags above.

To rename or retag the whole estate, change `name_prefix`, `environment`, or `tags`
in `terraform.tfvars` — nothing else.

---

## Random stack suffix

A `random_string` resource generates a lowercase-alphanumeric string of length
`random_suffix_length` (5–7, default 6, e.g. `a3f9k2`) and it is **appended to the
end of every resource name**, completing the `{prefix}-{environment}-{component}-{suffix}`
convention — `zms-dev-vpc-a3f9k2`, `zms-dev-ansible-control-a3f9k2`, etc. It is
exposed as the `stack_suffix` output. DNS zone names and instance hostnames stay
functional and are **not** suffixed (only resource names / `Name` tags are).

---

## Security model

- **Private by default.** Linux, Windows, and the Ansible control node have no public
  IPs and live in private subnets.
- **Single SSH entry point.** Only the bastion is internet-facing; its SSH ingress is
  locked to `bastion_allowed_cidrs`. A variable validation **requires at least one
  CIDR**; `0.0.0.0/0` is permitted (for roaming users) but exposes SSH to the internet,
  so a specific admin `/32` is strongly preferred.
- **Flat east-west, hard north-south.** This is the one place the lab is *not*
  least-privilege, and it is deliberate. Every workload SG admits all ports from
  the VPC CIDR, so any host can reach any other on any port; what the SGs stop is
  traffic from outside the VPC, which is dropped by the default deny. The upside
  is that a new application port never needs a Terraform change; the cost is no
  internal segmentation. If you want to see segmentation enforced, use
  `examples/multi-environment-ring-fencing`, which is the one deployment that
  fences its rings from each other.
- **Encryption.** All root and data EBS volumes are encrypted; a dedicated KMS key with
  rotation is created by default, or supply your own via `kms_key_id`.
- **IMDSv2 enforced** on every instance (`http_tokens = required`).
- **No public path for management.** Interface VPC endpoints (`ssm`, `ssmmessages`,
  `ec2messages`, `ec2`) plus the S3 gateway endpoint keep management traffic off the
  public internet; Session Manager works without open ports.
- **No secrets in code.** The Windows password and generated private key are
  `sensitive`; the password has no default; secret values live in Secrets Manager.
  `terraform plan` rejects a weak `windows_admin_password` (fewer than 8
  characters, fewer than 3 character classes, or containing the user name)
  whenever the estate has Windows hosts or the Windows bastion.

### Windows admin password

On Azure the platform creates the Windows local admin from the VM's
`admin_password`, so the password is never in custom data. EC2 has no such
setting, and the Windows first-boot scripts used to carry the password inline,
readable by anyone in the account with `ec2:DescribeInstanceAttribute` and by
any process on the host. Now (`modules/windows-credential`):

- a Secrets Manager secret holds **only** the admin password (output
  `windows_admin_secret_arn`), not the consolidated Ansible secret;
- the Windows workloads and the Windows bastion get their **own instance role**:
  SSM core, read of that one secret, and the artifact bucket if set. The Linux
  hosts keep the shared role, which cannot read it;
- the first-boot script reads the password with `Get-SECSecretValue` (AWS Tools
  for PowerShell ship on the Amazon Windows AMIs), retrying for up to five
  minutes while the role's credentials appear, and never writes it to the
  transcript.

On an existing estate the change stops and starts every Windows instance once
(new `user_data`) and swaps its instance profile in place. The script runs at
first boot only, so existing accounts are untouched; a rebuilt host reads the
secret.

### Changing the Windows admin password later

`terraform apply` with a new `windows_admin_password` updates both secrets but
**no running host**: the first-boot script never runs again. Ansible then logs
in with the new password, every Windows host rejects it, and every Windows play
fails. Push the change with the old password still working:

1. `terraform apply` (updates the secrets).
2. On the Ansible control node, run `playbooks/windows-reset-admin.yml` with the
   **old** password as the connection password, domain controllers first. The
   exact commands are in the Ansible repo's README, "Changing the Windows admin
   password".
3. The Windows bastion is in the inventory as `os_bastion`, not `os_windows`,
   so the reset playbook does not reach it. Change its password by hand over
   RDP, or replace it so first boot reads the secret. Until then
   `flow-bastion.yml`, which logs in with the secret's (new) password, is
   rejected there.

A host rebuilt after step 1 (`-replace`, or a new host) picks up the new
password at first boot and needs nothing else.

---

## Networking

### Subnet tiers

Four tiers, one subnet per AZ (two AZs by default). CIDRs derive from `vpc_cidr` via
`cidrsubnet(vpc_cidr, 8, offset)` unless overridden:

| Tier | Variable | Count | Default offset | Example (`10.0.0.0/16`) | Public IP | Routing |
|---|---|---|---|---|---|---|
| Public | `public_subnet_cidrs` | one per AZ | `i` | `10.0.0.0/24`, `10.0.1.0/24` | configurable | IGW |
| Private app | `private_app_subnet_cidrs` | one per AZ | `i+10` | `10.0.10.0/24`, `10.0.11.0/24` | none | NAT |
| Private EKS | `private_eks_subnet_cidrs` | one per AZ | `i+20` | `10.0.20.0/24`, `10.0.21.0/24` | none | NAT |
| Management | `management_subnet_cidrs` | **single (first AZ)** | `i+30` | `10.0.30.0/24` | none | NAT |

`terraform plan` fails before anything is created if a pinned CIDR lies outside
`vpc_cidr` or overlaps another subnet (preconditions on the VPC, naming both
subnets); `modules/network-ringfence` runs the same checks over the shared
subnets and every ring's subnets, which catches a ring `cidr` that collides with
the shared block or another ring.

The EKS subnets carry `kubernetes.io/role/internal-elb = 1` (and the public subnets
`kubernetes.io/role/elb = 1`) for future cluster use. The **management** subnet is a
single subnet in the first AZ and hosts the Ansible control node unless the estate
sets `control_subnet`.

### Extra subnets

`extra_subnets` adds private subnets beyond the four tiers, keyed by name, the same
input as the Azure lab's estate. Each is **one subnet per AZ**, like private-app,
routed through that AZ's NAT gateway and tagged `Tier=<name>`. Give each entry
either an `offset` (the first AZ's /24; AZ n gets offset + n - 1) or `cidrs` (one
per AZ):

```hcl
extra_subnets = {
  client               = { offset = 40 }   # 10.x.40.0/24, 10.x.41.0/24
  infra                = { offset = 50 }
  "ansible-management" = { offset = 60 }
}
windows_subnet = "infra"              # every Windows host; DCs take .10/.11/.12 there
control_subnet = "ansible-management" # the control node (first AZ)
```

A Linux host lands in one through its `subnet` field. The plan fails before
anything is built if a name is unknown, a block overlaps another subnet or lies
outside the VPC, or `cidrs` does not list one block per AZ. The workload security
groups admit the whole VPC CIDR, so a host in an extra subnet reaches, and is
reached from, every other host exactly as before. `examples/web-app` and
`examples/web-app-adds` use the three subnets above (web-app keeps `infra` empty);
`adds` and the ring fence use none.

**Moving an existing `web-app` estate to this layout replaces two instances**: the
client (it moves into the `client` subnet of the same AZ) and the Ansible control
node (into `ansible-management`). Nothing addresses either by IP: the client finds
the web tier through the inventory, and the control node is reached through SSM or
the bastion, so the next converge rebuilds both from scratch. web, middleware and
db, and their data, are untouched.

### Routing & outbound connectivity

- **Public subnets** share one route table with `0.0.0.0/0` → **Internet Gateway**.
- **Private subnets** (app, EKS, and management) each use a **per-AZ** route table with
  `0.0.0.0/0` → **AZ-local NAT gateway**, giving every private host — including the
  control node — outbound access with no inbound exposure. With
  `single_nat_gateway = true`, all private route tables point at one shared NAT.
- The **S3 gateway endpoint** is attached to the public and all private route tables.

### NAT & endpoints

- **2 NAT gateways** (one per AZ) by default, each with its own EIP; toggle to a single
  shared NAT with `single_nat_gateway`, or disable with `enable_nat_gateway`.
- **Interface VPC endpoints** for `ssm`, `ssmmessages`, `ec2messages`, `ec2` (default
  `interface_endpoints`), guarded by an endpoint SG allowing 443 from the VPC CIDR, with
  private DNS enabled. **S3 gateway endpoint** controlled by `enable_s3_gateway_endpoint`.

**`enable_nat_gateway = false` leaves the estate unable to build itself.** The
endpoints above cover Session Manager only. Everything else the hosts fetch at
first boot or converge goes out through NAT:

- **Windows hosts** read the admin password from Secrets Manager at first boot,
  and there is no `secretsmanager` endpoint by default. The script retries for
  five minutes, then gives up: the admin account is never created and WinRM
  rejects Ansible. First boot never runs again, so adding NAT afterwards does
  not fix those hosts; replace them (`terraform apply -replace=...`) once NAT is
  back.
- **The Ansible control node** installs apt packages, the Ansible PPA, pip
  packages and Galaxy collections, and clones the control repo. Its bootstrap
  retries every few minutes, so it recovers by itself once NAT exists.
- **Linux hosts** install packages from their distro repositories during
  converge, so those plays fail until NAT exists.

Turn NAT off only for a network-only test. Adding `secretsmanager` to
`interface_endpoints` fixes the Windows first boot alone; the other two still
need the internet.

---

## DNS

The `dns` module creates a **Route 53 private hosted zone** (`private_dns_zone_name`,
default `internal.example.local`) associated with the VPC, and one **A record per
host**, generated dynamically from a map so adding an instance auto-registers it.
Each host's record is its host key (as in the Azure lab), so the record names are
`bastion`, `winbastion`, `ansible-control`, a stable `repo` alias, and every key in
`linux_hosts` and `windows_hosts` — e.g. `web.internal.example.local`. Keys are
unique across both maps (checked at plan time), which is what keeps the merged
record map from colliding. The ring-fenced estate names its records
`<ring>-<tier>` (`prod-web`).

`private_dns_zone_name = ""` creates **no zone and no records**, as in the Azure lab.
`examples/adds` defaults to that: its domain controllers are the forest's DNS, and a
Route 53 zone named like the forest (it used to be `alcor.co.in`) would answer for
that name instead of them for anything that asks the VPC resolver. `terraform plan`
warns (check `dns_zone_vs_ad_forest`) if a zone and the forest share a name in an
estate with a `dc`. Moving an existing `adds` estate to the new default deletes its
zone and records.

**Default AD forest: `safemarch.local`** (NetBIOS `SAFEMARCH`), as in the Azure lab,
in `examples/adds`, `examples/web-app-adds`, the estate module and the Ansible fallback.
The lab built `alcor.co.in` before. To keep an existing forest, set
`ad_domain_name = "alcor.co.in"` in that estate's `terraform.tfvars`; otherwise the
next apply retags the Windows hosts and Ansible builds `safemarch.local`.

---

## Key management

The `keypair` module generates an SSH key pair (`tls_private_key`, RSA 4096 by
default), registers the public key (`aws_key_pair`), and writes the private key to
`./<key_name>.pem` (mode `0600`). The same key authorises the bastion and all Linux
hosts. The private key is also exposed as a `sensitive` output and can be mirrored to
SSM (`store_private_key_in_ssm`) and/or to Secrets Manager (via the `secrets` module).

---

## Bastion

A single Ubuntu 24.04 jump host (`bastion_instance_type`, default `t3.micro`) in a
public subnet with an Elastic IP. SSH (22) ingress is restricted to
`bastion_allowed_cidrs`; egress is open so it can reach private hosts and package
mirrors. IMDSv2 enforced, root volume encrypted (KMS), SSM instance profile attached.
It is the jump host into the private estate (Linux SSH, Windows RDP, control-node SSH).
It also admits SSH from the Ansible control node's security group, so the flow tests
(`playbooks/flow-bastion.yml` in the Ansible repo) can originate F5/F6 from it.

The optional **Windows bastion** (`enable_windows_bastion`) takes RDP from
`bastion_allowed_cidrs`. With `windows_bastion_winrm` (default true, as in the Azure
lab) its first-boot script also stands up a WinRM HTTPS listener on 5986, reachable
only from the control node's security group, for the same flow tests. It is tagged
`OS=bastion`, so no configuration play ever targets it. Turning the setting on or off
changes `user_data`, which AWS applies by stopping and starting the bastion; the
script runs at first boot only, so an existing bastion gets the listener when it is
rebuilt.

---

## Compute — Linux & Windows

Both compute modules launch into the private application subnets, with no public IPs,
IMDSv2 enforced, KMS-encrypted root volumes, and the SSM instance profile. AMIs resolve
from SSM public parameters.

### Servers, host keys & AZ placement

The estate is defined by **two host maps**, the same shape as the Azure lab:
`linux_hosts` and `windows_hosts`. Each entry is **one server**, and its **key is
the server's name**: its Terraform identity, its `Name` tag
(`<prefix>-<environment>-<key>-<suffix>`) and its DNS record. Keys never shift, so
adding, removing or reordering one server touches only that server.

```hcl
linux_hosts = {
  web    = { distro = "ubuntu", role = "web" }
  db     = { distro = "ubuntu", role = "db", size = "t3.large" }
  rh-app = { distro = "rhel", os_version = "9", role = "web", zone = "2" }
}
windows_hosts = {
  dc   = { role = "dc" }
  adc  = { role = "adc" }
  file = { role = "fileshare" }
}
```

| Field | Linux | Windows | Meaning |
|---|---|---|---|
| `distro` | required | — | `amazon`, `ubuntu`, `rhel`, `sles`: the `Distro` tag, and which compute module builds the host |
| `os_version` | rhel `8`/`9`/`10`, sles `15`/`16` (required); omit for amazon/ubuntu | — | `OSVersion` tag and AMI pool; Amazon Linux and Ubuntu take their release from `*_ami_ssm_parameter` |
| `role` | `db`, `web`, `middleware`, `fileshare`, `client` | `dc`, `adc`, `rodc`, `fileshare`, `web`, `client` | `Role` tag → `role_<value>` Ansible group |
| `size` | optional | optional | instance type; default `<distro>_instance_type` / `windows_instance_type` |
| `zone` | optional | optional | `"1"`..`"n"`, the n-th AZ of the estate. Unset: a stable hash of the key picks the AZ |
| `private_ip` | optional | optional (DCs always fixed) | fixed private IP inside the host's subnet |
| `subnet` | `private-app` (default), `private-k8s`, `management`, `public`, or an `extra_subnets` name | `windows_subnet` (default `private-app`) for every Windows host | subnet tier |
| `tags` | optional | optional | extra tags; the contract tags always win |

Key rules, enforced at plan time: Linux keys 1-23 characters, Windows keys 1-8 (as
in the Azure lab, where the key is also the computer name); lowercase letters,
digits and hyphens; unique across both maps; `bastion`, `winbastion`,
`ansible-control` and `repo` are reserved for the estate's own DNS records. A
distro with no host is not deployed at all (there are no `enable_*` switches);
`linux_hosts = {}` and `windows_hosts = {}` build an estate of bastions and the
control node only.

Inside the estate the hosts are routed by `distro` to the existing
`modules/compute-{amazonlinux,ubuntu,rhel,sles}` modules and to
`modules/compute-windows`. The Azure lab has one `compute-linux` module; the
**input** is the same in both labs, which is what parity needs.

**Placement depends only on the host itself.** The old role lists round-robined
servers across AZs by list position, so inserting an entry moved every later
server to a different AZ (and replaced it). Now a host's AZ is its `zone`, or a
stable hash of its key when `zone` is unset, and no other host can change it.
Set `zone` when you care which AZ a host lands in (the fixed examples set it on
every host, reproducing where the old layout had put them).

Roles are **lowercase canonical values**, and the group name is derived from the
tag **verbatim**, so the casing is load-bearing: `Role=Middleware` yields
`role_Middleware`, which matches no playbook and fails with a bare "no hosts
matched".

Adding a **Linux** role means editing the allow-list in six files, one
`contains([...])` each: `modules/estate/variables.tf`,
`modules/estate-ringfenced/variables.tf` (the `tiers` variable), and each of
`modules/compute-{amazonlinux,ubuntu,sles,rhel}/variables.tf`. Grep for the
literal `["db", "web", "middleware", "fileshare", "client"]` and change every
hit. A **Windows** role is in two: `modules/estate/variables.tf` and
`modules/compute-windows/variables.tf`.

**Moving an estate built with the old role lists.** The fixed examples (`adds`,
`web-app`, `multi-environment-ring-fencing`) ship `moved` blocks, so their first
plan after the switch shows "has moved to" lines and in-place renames (Name tags,
DNS records) instead of replacements; `adds` additionally replaces its three DCs
to give them fixed IPs (below). An estate built from the removed
`examples/custom` has keys of its own, so Terraform cannot work out the mapping:
rebuild it from an example, or `terraform state mv` each instance to its new key
and set `zone` to the AZ it is in now.

**The workload security groups are not per-port, and there are no SG-to-SG
rules.** Each distro gets one SG whose single ingress rule is `from_port = 0`,
`to_port = 0`, `protocol = "-1"` — *everything* — sourced from CIDRs:
`[vpc_cidr] + trusted_cidrs` for Amazon Linux, Ubuntu, SLES and RHEL (`trusted_cidrs`
is empty everywhere except the ring fence, which narrows `vpc_cidr` to one ring and
re-admits the shared admin plane through it), and `[vpc_cidr]` for Windows. Non-VPC
inbound is still dropped by the default deny, and the bastions are deliberately
*not* in these groups: they keep their own admin-CIDR-locked SGs.

The practical consequence, which is easy to get wrong in the other direction:
**a new application port never needs a Terraform change.** Service Desk moving to
`:8091`, the ZMS services on `:8001`–`:8003`, SMB `445` on the new AD file server
— all already reachable estate-wide the moment the process listens. It is a lab
posture, not a production one; do not copy it into something real.

First-boot `user_data` on Windows ensures the SSM agent, creates the local admin
account `windows_admin_username`, and stands up a WinRM HTTPS listener
(self-signed cert). The **password is not in user-data**: see
[Windows admin password](#windows-admin-password).

Every instance carries the discovery tags **`OS`** (`linux`/`windows`), **`Role`** (the
lowercase value you assigned), and **`Environment`** (from the standard tag set).

**Exactly one Windows host may have role `"dc"`.** `windows-adds.yml` builds the
AD forest on the `role_dc` host and every later Windows play (additional DC,
domain-join, RODC, IIS, share, client) assumes that domain exists; a second `dc`
is rejected at plan time.

**Use `"adc"`, not a second `"dc"`, for an additional writable domain controller.**
`windows-adds.yml` runs `microsoft.ad.domain`, which CREATES a forest, against every
host in `role_dc` — two hosts tagged `Role=dc` therefore build two separate
`safemarch.local` forests instead of one DC joining the other. `role_adc` is promoted into
the existing forest by `windows-adc.yml` (`microsoft.ad.domain_controller`, writable);
`role_rodc` is the read-only equivalent. Allowed Windows roles are
`dc`, `adc`, `rodc`, `fileshare`, `web`, `client`.

A Windows server whose role is **`dc`**, **`adc`** or **`rodc`** additionally carries
**`Domain_Controller = Enabled`**. Linux instances also carry a **`Distro`** tag
(`amazon` / `ubuntu` / `sles` / `rhel`) and an **`OSVersion`** tag for the multi-release
families — `Distro` drives the SSH login user in Ansible (`ubuntu` → `ubuntu`, all
others → `ec2-user`), since `Role` no longer encodes the OS flavor.


### Fixed domain-controller IPs

`dc`, `adc` and `rodc` always get a fixed private IP, as in the Azure lab and as
Microsoft recommends for domain controllers: the host's own `private_ip`, or host
number `dc_ip_host_numbers[role]` in its subnet (default `.10`, `.11`, `.12`), the
`windows_subnet` of its AZ (private-app unless the example sets it; `infra` in
web-app-adds).
Read them back with `terraform output domain_controller_ips` (and
`dc_private_ip` for the forest root).

Why it matters here: the estate tracks the latest Windows AMI, so every new
Windows AMI replaces the DCs on the next apply. Before, a replaced DC came back on
a new DHCP address and every domain member, still pointing its DNS at the old
one, lost the domain. Now a replaced DC comes back on the same address. The **AD
data does not survive** a replacement: a replaced forest root is a new, empty
forest, and the members must rejoin.

To make sure AWS never hands a DC's address to another instance first, the estate
creates an **explicit subnet CIDR reservation** (`aws_ec2_subnet_cidr_reservation`)
for each `/29` that holds a default DC address (`.8`-`.15` with the default host
numbers). AWS never auto-assigns an address from an explicit reservation, and
every compute module waits for the reservations before launching. A host that
sets its own `private_ip` gets no reservation, so pick an address inside one or
accept that AWS may have assigned it already; the plan fails if a `private_ip`
lies outside the host's subnet.

Moving an existing estate to fixed DC IPs replaces its DCs (AWS cannot change an
instance's primary private IP in place). A reservation can be created over
addresses already in use; if a non-DC instance already holds `.10`-`.12` in a DC
subnet, the DC launch fails with "address in use" until that instance is moved or
rebuilt. Check first with
`aws ec2 describe-network-interfaces --filters Name=subnet-id,Values=<subnet> --query 'NetworkInterfaces[].PrivateIpAddress'`.

---

## Instance IAM / SSM

The `deployment` module provisions the IAM role + instance profile attached to all
managed hosts. It grants `AmazonSSMManagedInstanceCore` (Session Manager, Run Command)
and, when `artifact_bucket` is set, a scoped read-only S3 policy for that bucket. This
keeps hosts reachable via Session Manager with no open ports, independent of Ansible.

---

## Secrets

The `secrets` module creates **one consolidated Secrets Manager secret per deployment**
(`<base>/ansible-credentials-<suffix>`) whose value is a JSON document holding all
Ansible credentials:

```json
{
  "ssh_private_key": "<PEM>",
  "winrm_username": "...",
  "winrm_password": "...",
  "dsrm_password": "...",
  "domain_join_username": "SAFEMARCH\\joinadmin",
  "domain_join_password": "...",
  "mysql_root_password": "..."
}
```

**Every Ansible playbook reads this one secret** (via `ansible_credentials.<key>`) — no
per-playbook secret IDs. `ssh_private_key` is mirrored from the generated key pair and
the WinRM fields from `windows_admin_username`/`windows_admin_password`; the rest are
driven by `secrets.auto.tfvars` (`dsrm_password`, `domain_join_username`,
`domain_join_password`, `mysql_root_password`, `servicedesk_db_password`,
`samba_password`) and default to empty.

**Passwords live in `secrets.auto.tfvars`, not `terraform.tfvars`.** Each example
ships a `secrets.auto.tfvars.example` that lists only the passwords that deployment
uses and what each is for; copy it to `secrets.auto.tfvars` (git-ignored, loaded
automatically as `*.auto.tfvars`) or export `TF_VAR_<name>` instead. That keeps
`terraform.tfvars` free of secrets, so it can be shared or diffed safely. Same
layout as the Azure lab.

`domain_join_username` / `domain_join_password` are **optional**: left empty, the
AD plays join and promote with the Windows admin account, which the forest root DC
carries into the domain and makes a Domain Admin. Name a different account in
this forest (for example `zsroot`) and `windows-adds.yml` creates it with
`domain_join_password`, as a Domain Admin and Enterprise Admin; an account of
another domain must already exist there. `terraform plan` warns (check `domain_join_matches_admin_password`) when
`domain_join_username` names the admin account but `domain_join_password` differs
from `windows_admin_password` -- that combination makes every join fail. The secret **name** is fed to the control node at
deploy time via the injected `ANSIBLE_SECRET_NAME`. `populate_ansible_secret` (default
`true`) writes the value; set it `false` to create an empty container and set the JSON
out of band. `recovery_window_in_days` (default 7) controls delete behaviour.

---

## Ansible control node & software management

Software install/config is handled **out of band by Ansible**, not by Terraform.
Terraform stands up the infrastructure and makes hosts reachable; Ansible owns day-2
package and configuration management. This stack provisions a dedicated control node
plus everything a push-based flow needs (`enable_ansible_control`, default `true`):

- **Control node (`modules/ansible-control`).** An Ubuntu host in the dedicated
  **management** subnet (private, no public IP), IMDSv2, KMS-encrypted root. It holds
  no state worth keeping: the repo is cloned to `/opt/control-repo` on the root disk and
  the SSH key comes from Secrets Manager, so replacing the node is safe. `cloud-init`
  installs ansible-core and, if `control_repo_url` is set, clones the repo and enables
  two timers: the estate push every `reconverge_minutes` (default 60) and the node's own
  refresh at half that (minimum 5), set through systemd drop-ins as in the Azure lab.
  Reach it via the bastion (admin SSH) or Session Manager
  (it carries `AmazonSSMManagedInstanceCore`).
- **Dynamic inventory + secrets IAM.** A dedicated role grants `ec2:Describe*` (for the
  `amazon.aws.aws_ec2` inventory plugin) and `secretsmanager:GetSecretValue` scoped to
  exactly the single secret ARN — separate from the managed-hosts SSM profile.
- **Build-time Secrets Manager handoff.** The one consolidated secret is created **before**
  the control node (`depends_on = [module.secrets]`), and Terraform injects its name/ARN +
  region into the node via `user-data`. `cloud-init` writes `/etc/ansible/secrets.env`
  (shell-sourceable) and `/etc/ansible/secret_vars.yml` (an Ansible vars file), so playbooks
  resolve the secret with no hardcoded IDs — e.g. `ansible-playbook -e @/etc/ansible/secret_vars.yml …`.
  This deliberately couples the control node's provisioning to those secret values (a
  legitimate cross-machine handoff, since Terraform builds the consumer).
- **Push paths (no SG rules involved).** The control node reaches Linux hosts on
  **SSH/22** and Windows hosts on **WinRM HTTPS/5986** purely because every workload
  SG admits all ports from the VPC CIDR. Nothing is scoped to the control node's own
  SG, and no rule is added or removed when `enable_ansible_control` flips — turning
  the control node off removes the pusher, not a permission.
- **Discovery tags.** `OS`, `Role`, and `Environment` on every instance form the contract
  the dynamic inventory groups and `--limit` on.
- **Private DNS.** The control node registers `ansible-control.<zone>` and a `repo.<zone>`
  alias in the private hosted zone.

> Alternative: because the SSM endpoints/agent are present, you can run **Ansible over
> SSM** (`amazon.aws.aws_ssm` connection plugin) and skip open SSH/WinRM ports entirely.
> Set `enable_ansible_control = false` to omit the node, secrets, and push rules.

### Bring-up order for Ansible

1. `terraform apply` — creates the control node, the single consolidated secret, IAM,
   and push rules. With `populate_ansible_secret = true` (default) the secret JSON
   (SSH key + WinRM account) is written automatically — no out-of-band step needed. To
   rotate it later, `put-secret-value` the full JSON:

   ```bash
   aws secretsmanager put-secret-value \
     --secret-id "$(terraform output -raw ansible_secret_name)" \
     --secret-string '{"ssh_private_key":"...","winrm_username":"zmsadmin","winrm_password":"<pw>"}'
   ```

2. On the control node, the secret name/ARN, the region and the estate's
   `Environment` tag are already in `/etc/ansible/estate.env` (0640 root). The
   Ansible repo's `aws_ec2` inventory filters on them, and the SSH key and WinRM
   credential are read from the single secret's JSON at run time. For a manual run,
   use `sudo /opt/control-repo/scripts/estate-shell.sh`, which loads that file and
   drops to `ubuntu`.

3. Check the control node from your workstation, without logging in:

   ```bash
   terraform output -raw verify_control_node
   ```

   prints two commands. The first sends `scripts/verify-control-node.sh` through
   SSM Run Command (base64-encoded inside the command, so nothing is copied to the
   instance) and prints a CommandId; the second, run with that id about a minute
   later, prints the report: cloud-init status, `estate.env`, the instance role,
   every instance the inventory will see with its contract tags, the secret's key
   names (never values), a WinRM 5986 NTLM check of every Windows host with the
   secret's credentials, and the Ansible timers. The last line is `PASS`. Same
   gate as the Azure lab's `verify_control_node`.

---

## Connecting to instances

The generated private key is at `./<key_name>.pem`
(`terraform output -raw private_key_path`); the same key works for the bastion and all
Linux hosts. Bastion login user is `ubuntu`; Amazon Linux is `ec2-user`; Ubuntu is
`ubuntu`.

**SSH to a Linux host via the bastion:**

```bash
BASTION=$(terraform output -raw bastion_public_ip)
KEY=$(terraform output -raw private_key_path)
# These maps are keyed by host key (the keys of linux_hosts / windows_hosts):
terraform output -json linux_private_ips | jq .      # e.g. { "al-db": "10.0.10.37", ... }

LINUX_IP=$(terraform output -json linux_private_ips | jq -r '."al-db"')

ssh -i "$KEY" -o ProxyJump=ubuntu@"$BASTION" ec2-user@"$LINUX_IP"   # Amazon Linux
ssh -i "$KEY" -o ProxyJump=ubuntu@"$BASTION" ubuntu@"$LINUX_IP"     # Ubuntu
```

**RDP to a Windows host** (tunnel through the bastion, or use Session Manager):

```bash
# In examples/adds: 1=dc, 2=adc, 3=rodc, 4=client, 5=fileshare.
WIN_IP=$(terraform output -json windows_private_ips | jq -r '."1"')
ssh -i "$KEY" -L 3389:"$WIN_IP":3389 ubuntu@"$BASTION"   # then RDP to localhost:3389

# Or Session Manager port-forwarding (no bastion, no open ports):
WIN_ID=$(terraform output -json windows_instance_ids | jq -r '."1"')
aws ssm start-session --target "$WIN_ID" \
  --document-name AWS-StartPortForwardingSession \
  --parameters '{"portNumber":["3389"],"localPortNumber":["3389"]}'
```

**Reach the Ansible control node** (private) via the bastion or Session Manager:

```bash
CTRL_IP=$(terraform output -raw ansible_control_private_ip)
ssh -i "$KEY" -o ProxyJump=ubuntu@"$BASTION" ubuntu@"$CTRL_IP"

CTRL_ID=$(terraform output -raw ansible_control_instance_id)
aws ssm start-session --target "$CTRL_ID"
```

### Troubleshooting: SSH key permissions on Windows

If `ssh` rejects the generated `.pem` with **"UNPROTECTED PRIVATE KEY FILE!"** /
**"permissions are too open"** / *"Bad permissions … NT AUTHORITY\Authenticated
Users"*, the key file's Windows ACL is too broad. Unix `0600` mode bits (what
`local_sensitive_file` sets) are ignored on Windows — OpenSSH enforces ACLs instead.

Terraform now repairs this automatically: the keypair module runs
`terraform_data.key_permissions`, which resets the key's ACL after writing it
(`icacls` on Windows, `chmod` on Linux/macOS). It runs on every `terraform apply`
and re-runs whenever the key is regenerated.

To fix an existing key immediately (same command Terraform runs), in **PowerShell**:

```powershell
icacls "<path>\<key_name>.pem" /inheritance:r /grant:r "$($env:USERNAME):(R)"
```

`/inheritance:r` strips the inherited `Authenticated Users` access; `/grant:r`
leaves read access for only the current user — which is exactly what OpenSSH
requires. On Linux/macOS the equivalent is `chmod 600 <key_name>.pem`.

---

## Estate input variables

The inputs of `modules/estate`, which every example except the ring fence calls
(the naming rows are `modules/naming`'s). An example exposes only some of them as
its own variables and fixes the rest in its `main.tf`; a new example of your own
can pass any of them.

### Naming & tagging

| Variable | Type | Default | Description |
|---|---|---|---|
| `name_prefix` | string | `zms` | First name segment. |
| `environment` | string | `dev` | Second segment + `Environment` tag. |
| `project` | string | `zms-aws-lab` | `Project` tag. |
| `owner` | string | `platform-team` | `Owner` tag. |
| `cost_center` | string | `engineering` | `CostCenter` tag. |
| `tags` | map(string) | `{}` | Arbitrary extra tags. |
| `random_suffix_length` | number | `6` | Random name suffix length (5–7). |

### Region & networking

| Variable | Type | Default | Description |
|---|---|---|---|
| `aws_region` | string | `eu-west-3` | Region. |
| `vpc_cidr` | string | `10.0.0.0/16` | VPC CIDR. |
| `availability_zones` | list(string) | `[]` | Explicit AZs; empty = first two. |
| `public_subnet_cidrs` | list(string) | `[]` | Override public CIDRs. |
| `private_app_subnet_cidrs` | list(string) | `[]` | Override app CIDRs. |
| `private_eks_subnet_cidrs` | list(string) | `[]` | Override EKS CIDRs. |
| `management_subnet_cidrs` | list(string) | `[]` | Override management CIDRs. |
| `map_public_ip_on_launch` | bool | `true` | Public subnet auto-IP. |
| `enable_nat_gateway` | bool | `true` | Create NAT GWs + private routes. `false` breaks Windows first boot and every package install; see [NAT & endpoints](#nat--endpoints). |
| `single_nat_gateway` | bool | `false` | One shared NAT instead of per-AZ (every example sets `true`). |
| `extra_subnets` | map(object) | `{}` | Private subnets beyond the tiers, `{ name = { offset = n } }` or `{ cidrs = [...] }`; see [Extra subnets](#extra-subnets). |
| `windows_subnet` | string | `private-app` | Subnet of every Windows host (a tier or `extra_subnets` name). |
| `control_subnet` | string | `management` | Subnet of the Ansible control node (a tier or `extra_subnets` name). |

### DNS, keys, encryption

| Variable | Type | Default | Description |
|---|---|---|---|
| `private_dns_zone_name` | string | `internal.example.local` | Private hosted zone. |
| `key_pair_name` | string | `""` | Key pair name; empty = `{base}-key-{suffix}`. |
| `store_private_key_in_ssm` | bool | `false` | Mirror private key to SSM SecureString. |
| `create_kms_key` | bool | `true` | Create a dedicated EBS KMS key. |
| `kms_key_id` | string | `null` | BYO KMS key when `create_kms_key = false`. |

### Bastion & compute

| Variable | Type | Default | Description |
|---|---|---|---|
| `bastion_instance_type` | string | `t3.micro` | Bastion size. |
| `bastion_allowed_cidrs` | list(string) | — (**required**) | SSH source CIDRs (≥1); `0.0.0.0/0` allowed but discouraged. |
| `windows_bastion_winrm` | bool | `true` | WinRM HTTPS (5986) on the Windows bastion, from the control node only, for the flow tests. |
| `linux_hosts` | map(object) | `{}` | Linux servers keyed by host key; see [Servers, host keys & AZ placement](#servers-host-keys--az-placement). |
| `windows_hosts` | map(object) | `{}` | Windows servers keyed by host key (≤8 characters); exactly one `dc`, at most one `adc` and one `rodc`. |
| `dc_ip_host_numbers` | map(number) | `{dc=10, adc=11, rodc=12}` | Host number of each DC's fixed IP in its subnet; see [Fixed domain-controller IPs](#fixed-domain-controller-ips). |
| `amazon_linux_instance_type` | string | `t3.medium` | Default size for `amazon` hosts without `size`. There is **no** single `linux_instance_type`; each family has its own default. |
| `ubuntu_instance_type` | string | `t3.medium` | Default size for `ubuntu` hosts. |
| `sles_instance_type` | string | `t3.medium` | Default size for `sles` hosts (15 and 16). |
| `rhel_instance_type` | string | `t3.medium` | Default size for `rhel` hosts (8, 9, 10). |
| `windows_instance_type` | string | `t3.medium` | Default size for Windows hosts. |
| `amazon_linux_ami_ssm_parameter` | string | AL2023 SSM param | Amazon Linux AMI source. |
| `ubuntu_ami_ssm_parameter` | string | Ubuntu 24.04 SSM param | Ubuntu AMI source. |
| `windows_ami_ssm_parameter` | string | Windows 2022 SSM param | Windows AMI source. |
| `windows_admin_username` | string (sensitive) | `zmsadmin` | Local admin account. |
| `windows_admin_password` | string (sensitive) | — (**required**) | Local admin password. |

### Software management & Ansible control node

| Variable | Type | Default | Description |
|---|---|---|---|
| `artifact_bucket` | string | `""` | Optional S3 artifact bucket (scoped read). |
| `enable_ansible_control` | bool | `true` | Create control node, secrets, push paths. |
| `ansible_control_instance_type` | string | `t3.medium` | Control node size. |
| `control_repo_url` | string | `…/zms-pm-specialist/ansible-aws-zms-lab.git` | Git URL the control node clones for its Ansible config (empty skips it). |
| `control_repo_branch` | string | `main` | Branch the control node tracks. |
| `reconverge_minutes` | number | `60` | Estate converge interval in minutes (15-1440); the node's own refresh runs at half. Changing it rebuilds the control node. |
| `populate_ansible_secret` | bool | `true` | Write the consolidated secret JSON (SSH key + WinRM account) from Terraform. |

Each `linux_hosts` / `windows_hosts` entry is one server, keyed by its name. A
host lands in AZ `zone` (`"1"`..`"n"`), or in an AZ picked by a stable hash of its
key. Assign roles from the canonical sets — Linux `db`, `web`, `middleware`,
`fileshare`, `client`; Windows `dc`, `adc`, `rodc`, `fileshare`, `web`, `client` —
so the `role_<value>` groups match the control-repo playbooks.

---

## Estate outputs

**Networking** — `vpc_id`, `vpc_cidr`, `availability_zones`, `public_subnet_ids`,
`public_subnet_cidrs`, `private_app_subnet_ids`, `private_app_subnet_cidrs`,
`private_eks_subnet_ids`, `private_eks_subnet_cidrs`, `management_subnet_ids`,
`management_subnet_cidrs`, `extra_subnet_ids`, `extra_subnet_cidrs`,
`subnet_availability_zones`, `nat_gateway_ids`,
`nat_eip_ids`, `public_route_table_id`, `private_route_table_ids`, `vpc_endpoint_ids`.

**DNS** — `private_zone_id`, `private_record_fqdns`.

**Hosts** (public **and** private IPs) — `bastion_public_ip`, `bastion_public_dns`,
`bastion_private_ip`, `linux_instance_ids`, `linux_private_ips`, `linux_public_ips`,
`windows_instance_ids`, `windows_private_ips`, `windows_public_ips`,
`all_host_private_ips`, `all_host_public_ips`. (Workloads are private, so their
public-IP maps are empty — only the bastion has a public IP.) Every map is keyed
by host key; `all_host_private_ips` adds `bastion`, `winbastion` and the control
node. `dc_private_ip` and `domain_controller_ips` give the fixed DC addresses.

`examples/adds` adds one output of its own, `windows_fileshare_unc` — the
`\\<ip>\data` path of the share `windows-share.yml` publishes on the `share` host.
`examples/web-app-adds` adds `linux_os` (the distro each tier resolved to),
`subnet_cidrs`, `ad_domain`, `domain_controllers`, `verify_ad` (an SSM Run Command
that lists the DCs as AD sees them) and, as in the Azure lab, `quick_reference`
plus one output per value in it (`web_private_ip`, `db_private_ip`, ...).

**Ansible control node** — `ansible_control_private_ip`, `ansible_control_instance_id`,
`ansible_control_security_group_id`, `ansible_control_fqdn`, `ansible_secret_arn`,
`ansible_secret_name`. Every example also has `verify_control_node` (see
[Bring-up order for Ansible](#bring-up-order-for-ansible)).

**Other** — `key_pair_name`, `private_key_path` (`sensitive`), `instance_profile_arn`,
`stack_suffix`.

---

## Per-module inputs

A condensed view of each module's variables (root passes these via the wiring in
`main.tf`):

- **naming** — `name_prefix`, `environment`, `project`, `owner`, `cost_center`, `tags`.
- **network** — `name_prefix`, `suffix`, `tags`, `aws_region`, `vpc_cidr`,
  `availability_zones`, `az_count`, `public_subnet_cidrs`, `private_app_subnet_cidrs`,
  `private_eks_subnet_cidrs`, `management_subnet_cidrs`, `map_public_ip_on_launch`,
  `enable_nat_gateway`, `single_nat_gateway`, `eks_subnet_tags`, `interface_endpoints`,
  `enable_s3_gateway_endpoint`.
- **keypair** — `name_prefix`, `suffix`, `key_name`, `tags`, `algorithm`, `rsa_bits`,
  `private_key_path`, `store_in_ssm`.
- **deployment** — `name_prefix`, `suffix`, `tags`, `artifact_bucket`.
- **secrets** — `name_prefix`, `suffix`, `tags`, `ssh_private_key`, `winrm_username`,
  `winrm_password`, `set_secret`, `recovery_window_in_days`.
- **ansible-control** — `name_prefix`, `suffix`, `tags`, `vpc_id`, `vpc_cidr`,
  `subnet_id`, `bastion_security_group_id`, `key_name`, `ami_ssm_parameter`,
  `instance_type`, `root_volume_size`, `kms_key_id`, `aws_region`,
  `attach_secrets_policy`, `secret_arn`, `secret_name`, `control_repo_url`,
  `control_repo_branch`, `reconverge_minutes`.
- **bastion** — `name_prefix`, `suffix`, `tags`, `vpc_id`, `vpc_cidr`, `subnet_id`,
  `key_name`, `ami_ssm_parameter`, `instance_type`, `root_volume_size`, `kms_key_id`,
  `iam_instance_profile`, `bastion_allowed_cidrs`, `associate_eip`,
  `ssh_source_security_group_ids`.
- **compute-amazonlinux** — `name_prefix`, `suffix`, `tags`, `vpc_id`, `vpc_cidr`,
  `trusted_cidrs`, `key_name`, `iam_instance_profile`, `kms_key_id`, `instance_type`,
  `root_volume_size`, `hosts`, `ami_ssm_parameter`.
- **compute-ubuntu** — `name_prefix`, `suffix`, `tags`, `vpc_id`, `vpc_cidr`,
  `trusted_cidrs`, `key_name`, `iam_instance_profile`, `kms_key_id`, `instance_type`,
  `root_volume_size`, `hosts`, `ami_ssm_parameter`.
- **compute-sles** — `name_prefix`, `suffix`, `tags`, `vpc_id`, `vpc_cidr`,
  `trusted_cidrs`, `key_name`, `iam_instance_profile`, `kms_key_id`, `instance_type`,
  `root_volume_size`, `hosts`, `sles_ami_owners`, `sles15_ami_name_filter`, `sles16_ami_name_filter`,
  `sles15_ami_id`, `sles16_ami_id`.
- **compute-rhel** — `name_prefix`, `suffix`, `tags`, `vpc_id`, `vpc_cidr`,
  `trusted_cidrs`, `key_name`, `iam_instance_profile`, `kms_key_id`, `instance_type`,
  `root_volume_size`, `aws_region`, `hosts`, `rhel_ami_owners`, `rhel{8,9,10}_ami_name_filter`,
  `rhel{8,9,10}_ami_id`.
- **compute-windows** — `name_prefix`, `suffix`, `tags`, `vpc_id`, `vpc_cidr`,
  `iam_instance_profile`, `kms_key_id`, `instance_type`, `root_volume_size`,
  `hosts`, `windows_ami_ssm_parameter`, `windows_admin_username`,
  `windows_admin_password`, `ad_domain_name`, `ad_netbios_name`.
- **bastion-windows** — `name_prefix`, `suffix`, `tags`, `vpc_id`, `subnet_id`,
  `ami_ssm_parameter`, `instance_type`, `root_volume_size`, `kms_key_id`,
  `iam_instance_profile`, `admin_username`, `admin_password`, `bastion_allowed_cidrs`,
  `associate_eip`, `bootstrap_winrm`, `winrm_source_security_group_ids`.
- **dns** — `name_prefix`, `suffix`, `tags`, `vpc_id`, `zone_name`, `instance_records`,
  `record_ttl`.

---

## Building your own shape

Copy the example closest to what you want, give it its own `environment` and
`vpc_cidr` (see [Running more than one deployment](#running-more-than-one-deployment)),
and edit the estate call in its `main.tf`. These are estate inputs; the examples
expose some of them as variables and fix the rest:

| Goal | Estate input |
|---|---|
| Rename everything | `name_prefix`, `environment` (to `modules/naming`) |
| Retag everything | `tags`, `owner`, `project`, `cost_center` |
| Change network size/layout | `vpc_cidr`, `*_subnet_cidrs`, `availability_zones`, `extra_subnets` |
| Cheaper non-prod networking | `single_nat_gateway = true` |
| Add/remove servers + assign roles | `linux_hosts`, `windows_hosts` (one entry per server, keyed by its name) |
| Place hosts in their own subnets | a Linux host's `subnet`, `windows_subnet`, `control_subnet` |
| Resize servers / pick AMIs | `amazon_linux_instance_type`, `ubuntu_instance_type`, `sles_instance_type`, `rhel_instance_type`, `windows_instance_type`, a host's `size`, `*_ami_ssm_parameter` |
| Spread servers over more AZs | `availability_zones`, then a host's `zone` (unset: a stable hash of the key picks the AZ) |
| Lock down / open SSH source | `bastion_allowed_cidrs` |
| Disable the Ansible control node | `enable_ansible_control = false` |
| Ansible automation (clone + timers) | `control_repo_url`, `control_repo_branch`, `reconverge_minutes` |
| Give Ansible artifact access | `artifact_bucket` (scoped S3 read on instances) |

**The Service Desk needs all four of its roles.** The app resolves each peer as a
role group intersected with `os_linux` —

```
groups['role_db'] | intersect(groups['os_linux']) | first
```

— so a missing role is not an error, it is an empty list. An estate without a
`middleware` host skips the whole app ("no hosts matched", or the plays end early),
converge stays green, and nothing is deployed. Give it `web`, `middleware`, `db`
and `client` hosts on any distro (`examples/web-app-adds` shows the map), and set
`servicedesk_db_password` or `sdapp` falls back to the MySQL root password.

---

## Bring-up & apply order

0. `cd examples/<adds|web-app|web-app-adds|multi-environment-ring-fencing>` —
   Terraform is never run from the repository root.
1. `cp terraform.tfvars.example terraform.tfvars` and set `bastion_allowed_cidrs`;
   `cp secrets.auto.tfvars.example secrets.auto.tfvars` and fill in the passwords it
   lists (`windows_admin_password` and `dsrm_password` for `adds` and
   `web-app-adds`; the database passwords for the Service Desk examples).
2. `terraform init`
3. `terraform apply` — VPC, subnets (incl. management), NAT, endpoints, bastion,
   compute, IAM, KMS, key pair, secrets containers, Ansible control node, DNS.
4. (Optional) Rotate the consolidated secret JSON later via `aws secretsmanager put-secret-value` — it's populated by Terraform on apply by default.
5. Configure Ansible on the control node (dynamic inventory on `tag:OS`/`tag:Role`;
   fetch credentials from Secrets Manager at run time).

---

## Tear-down

```bash
cd examples/<the one you applied>
terraform destroy
```

Notes:

- Destroy each deployment from **its own** directory. They share no state, so
  destroying one leaves the others untouched.

- Secrets Manager honours `recovery_window_in_days` (default 7) — secrets enter a
  recovery window rather than deleting immediately. Set it to `0` (in the `secrets`
  module input) for instant deletion in throwaway labs.
- The generated `*.pem` private key remains on disk (ignored by Git); remove it
  manually if no longer needed.
- Local state is not deleted by `destroy`; keep or archive `terraform.tfstate`.

---

## Validation & known limitations

- The code is written to canonical `terraform fmt` style and passes structural
  validation (HCL syntax, cross-module references, required inputs, no duplicate
  definitions, acyclic module graph).
- A full `terraform validate` requires downloading provider schemas from the Terraform
  registry. In an air-gapped or registry-blocked environment, run `init`/`validate`
  where the registry (or a private provider mirror via
  `provider_installation { filesystem_mirror { … } }`) is reachable.
- The module dependency graph is acyclic: `random_string` and `naming` feed `network`,
  `keypair`, and `deployment`; `keypair` → `secrets`; `network`/`bastion`/`secrets` →
  `ansible-control`; `ansible-control` → `compute-*`; everything → `dns`. The provider's
  `default_tags` references only the resourceless `naming` module, so there is no
  provider-on-resource dependency.

---

## Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| `apply` fails on `bastion_allowed_cidrs` | Required with ≥1 CIDR; set your admin `/32` (or `0.0.0.0/0` to allow any source). |
| `apply` fails on `windows_admin_password` | Required with no default; set it in `secrets.auto.tfvars` or export `TF_VAR_windows_admin_password`. |
| `plan` fails with "Subnets outside vpc_cidr" / "Overlapping subnets" | A pinned subnet CIDR (or a ring's `cidr`) is outside the VPC or collides with another subnet; the message names both. Fix the CIDR -- nothing has been created yet. |
| `plan` warns `domain_join_matches_admin_password` | `domain_join_username` names the Windows admin account with a different password. Empty both `domain_join_*` (recommended) or make the passwords match. |
| Can't reach a private host | Connect through the bastion (`ProxyJump`) or Session Manager; private hosts have no public IP by design. |
| WinRM auth fails from Ansible | Read the consolidated secret and confirm the WinRM keys actually hold values. Terraform populates them by default (`populate_ansible_secret = true`); if you set it `false`, the container exists but the JSON is empty and Ansible resolves the credentials to `''` rather than erroring. There is no SG rule to check — 5986 is already open from the whole VPC CIDR. |
| Ansible inventory empty | Confirm the control node role has `ec2:Describe*` and instances carry `OS`/`Role` tags. |
| Two applies clobber state | Local backend has no locking — run Terraform from one place only. |
| Ansible converging the wrong estate's hosts | Two deployments share an account+region and the control node predates the `ANSIBLE_ESTATE` filter. Give each deployment a distinct `environment` and rebuild the control node — see [Running more than one deployment](#running-more-than-one-deployment). |
| Second DC built its own forest | It was tagged `Role=dc`. Use `"adc"` for an additional writable DC — see [Compute](#compute--linux--windows). |
| `random_suffix_length` error | Must be between 5 and 7. |
```

---

## Running more than one deployment

The three deployments are independent stacks — separate state, separate VPC,
separate key pair, separate Secrets Manager secret, separate Ansible control
node. Two things need attention if you run more than one at the same time.

### 1. Give each one a distinct `environment`

`environment` is the second segment of every resource name **and** the value of
the `Environment` tag. The defaults already differ (`adds`, `webapp`, `dev`), so
just do not set them all to the same string.

That tag is what keeps the Ansible control nodes apart. The dynamic inventory
(`control-repo/inventory/aws_ec2.yml`) filters on it:

```yaml
filters:
  instance-state-name: running
  tag:ManagedBy: Terraform
  tag:Environment: "{{ lookup('ansible.builtin.env', 'ANSIBLE_ESTATE') | default('*', true) }}"
```

`ANSIBLE_ESTATE` is written into `/etc/ansible/estate.env` by the control node's
cloud-init, from this deployment's `Environment` tag. Without it a control node
discovers **every** `ManagedBy=Terraform` instance in the account and region —
and `windows-domain-join.yml` (which targets `os_windows`) would try to join
another estate's machines to its forest.

The `'*'` fallback is deliberate. An EC2 tag filter accepts wildcards, so a
control node built before this variable existed keeps its old behaviour instead
of matching nothing and silently reporting an empty inventory. **A control node
picks the isolation up only when it is rebuilt** — cloud-init runs at first boot.

### 2. Non-overlapping CIDRs, and the cost

The defaults are `10.90.0.0/16` (multi-environment-ring-fencing),
`10.191.0.0/16` (web-app), `10.192.0.0/16` (adds) and `10.193.0.0/16`
(web-app-adds), as in the Azure lab. They only strictly need to differ if you intend to peer them, but keeping
them distinct costs nothing and avoids a surprise later.

Each deployment is a *complete* estate, so running all four means four VPCs,
four control nodes, four KMS keys and four sets of NAT gateways. Every example
defaults to `single_nat_gateway = true` for that reason (the estate module's own
default is the HA one NAT per AZ). NAT gateways dominate the standing cost
of an idle lab — destroy what you are not using.

`multi-environment-ring-fencing` is the expensive one by instance count: 14
hosts at three rings against 6 for `web-app`. Drop to two rings, or set
`instance_type` per ring, if it is only going to sit idle.
