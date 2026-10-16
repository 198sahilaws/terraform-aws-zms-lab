# ZMS AWS Lab — Modular, Secure Terraform Infrastructure

A highly modular, variable-driven Terraform stack that builds a secure, multi-AZ
AWS estate: a VPC with public / application / EKS / **management** subnet tiers,
high-availability NAT, optional Linux (SSH) and Windows (RDP) bastions — each
independently toggleable, and `deployments/adds` ships with the Linux one off —
private Linux and Windows
workloads, a Route 53 private zone, KMS-encrypted storage, and a dedicated
**Ansible control node** for push-based software management.

Every meaningful value is driven by an input variable with a documented default.
The stack is deployable with **only `terraform.tfvars` edits** — no source changes
are needed to customise names, tags, sizes, CIDRs, instances, or the control plane.

The estate is composed **once**, in `modules/estate/`, and consumed by four
interchangeable root modules under `deployments/` — `adds`, `web-app`, `custom`
and `multi-environment-ring-fencing` (that last one composes the sibling
`modules/estate-ringfenced/` instead). Pick the one that matches the lab you want
and run Terraform from that directory — see **[Deployments](#deployments)**.

---

## Table of contents

1. [Deployments](#deployments)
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
22. [Root input variables](#root-input-variables)
23. [Root outputs](#root-outputs)
24. [Per-module inputs](#per-module-inputs)
25. [Customisation recipes](#customisation-recipes)
26. [Bring-up & apply order](#bring-up--apply-order)
27. [Tear-down](#tear-down)
28. [Validation & known limitations](#validation--known-limitations)
29. [Troubleshooting](#troubleshooting)
30. [Running more than one deployment](#running-more-than-one-deployment)

---

## Deployments

Terraform is **not** run from the repository root. The estate is composed once in
`modules/estate/` and consumed by root modules under `deployments/`, each with
its own state file, its own `terraform.tfvars`, and its own generated `.pem`. Run
`terraform` from the deployment directory you want.

| Deployment | Machines | Bastion | Use it when |
|---|---|---|---|
| [`deployments/adds`](deployments/adds) | 1 forest-root DC + 1 additional writable DC + 1 RODC + 1 domain-joined client + 1 domain-joined SMB file server | Windows (RDP) | You want an Active Directory forest to test against |
| [`deployments/web-app`](deployments/web-app) | 1 Ubuntu web + 1 Ubuntu middleware + 1 Ubuntu DB + 1 Ubuntu client | Ubuntu (SSH) | You want a genuine three-tier Linux stack (web → middleware → db) |
| [`deployments/multi-environment-ring-fencing`](deployments/multi-environment-ring-fencing) | That same four-host stack replicated into 2–3 isolated rings (prod/uat/dev), plus one shared bastion and control node — 14 instances at three rings | Ubuntu (SSH), shared | You want to see environment isolation, and to prove it holds |
| [`deployments/custom`](deployments/custom) | Whatever you configure | Either, both, or neither | You want full control — this is the pre-split behaviour |

Every deployment also builds the shared infrastructure: VPC with four subnet
tiers, NAT, Route 53 private zone, KMS key, IAM, the consolidated Secrets Manager
secret, and the **Ansible control node**. `multi-environment-ring-fencing` is the
one exception to the subnet layout: it composes `modules/estate-ringfenced` and
`modules/network-ringfence`, which carve the VPC into a shared admin `/20` plus
one `/20` per ring instead of four tier-per-AZ subnets.

```bash
cd deployments/web-app
cp terraform.tfvars.example terraform.tfvars
$EDITOR terraform.tfvars          # at minimum: bastion_allowed_cidrs
terraform init && terraform apply
```

### Fixed vs. exposed

`adds`, `web-app` and `multi-environment-ring-fencing` **hardcode the estate's
shape** — the machine list, the role
of each machine, which bastion exists — and expose only what legitimately varies
per operator: region, CIDRs, AZs, admin CIDRs, instance sizes, credentials, and
the Ansible repo settings. That is the point of them: the shape is the
deployment's identity, and it is checked into git rather than living in an
un-versioned `terraform.tfvars`.

If you need a different shape, use `deployments/custom` — do not edit the fixed
ones. `custom` mirrors 73 of the estate module's 74 inputs — all but `base_name`,
which `modules/naming` composes — and adds five of its own (`name_prefix`,
`environment`, `project`, `owner`, `cost_center`) to feed that module: 78
variables in total. It is a drop-in replacement for the old repository root, so
an existing `terraform.tfvars` works there unchanged.

The mirror is **hand-maintained**. A new estate input has to be copied into
`deployments/custom/variables.tf` and threaded through its `main.tf` by hand or
it is simply unreachable from `custom`, with no error to tell you so. That is how
`servicedesk_db_password` was missed on its first pass: Ansible read a key
Terraform never wrote, the lookup resolved to `''`, and the app account quietly
shared the MySQL root password.

### Why two writable DCs need two different roles

`windows_server_roles` in the `adds` deployment is `["dc", "adc", "rodc",
"client", "fileshare"]`, not `["dc", "dc", ...]`. The Ansible playbook
`windows-adds.yml` runs `microsoft.ad.domain`, which **creates a forest**, against
every host in `role_dc` — so two hosts tagged `Role=dc` would each build their own
`alcor.co.in` rather than one joining the other. `role_adc` is promoted into the
**existing** forest by `windows-adc.yml` (`microsoft.ad.domain_controller`,
writable). Order matters: `dc` must be first, and the estate module enforces it.

The list is also **append-only**: `modules/compute-windows` keys its `for_each` on
`tostring(idx + 1)`, so an entry's position *is* the instance's identity.
`fileshare` therefore sits last, after `client`, rather than next to it — putting
it anywhere else would rename every host after the insertion point and Terraform
would destroy and recreate them.

That fifth host exists to give `playbooks/windows-share.yml` somewhere to land;
the Ansible repo's `scripts/converge.sh` has always run that play, and until now
no deployment provided a
`role_fileshare` Windows host for it. It is a plain domain member (no
`Domain_Controller` tag), so `windows-domain-join.yml` joins it first and the
share play then publishes `C:\Shares\data` read-only to `Authenticated Users` —
a principal that only means anything once the host is in the forest, which is why
the join has to come first. Read the path back with
`terraform output windows_fileshare_unc`. No security-group change was needed for
SMB: the Windows SG already admits every port from the whole VPC.

---

## Highlights

- **17 modules**, wired only through inputs/outputs — no module reaches into
  another's internals. `modules/estate/main.tf` composes 13 of them into the
  standard estate; the other four are `estate` itself, plus `naming`,
  `estate-ringfenced` and `network-ringfence`, which serve the ring-fenced
  variant.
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
   │  Windows  ◀── round-robin server counts across AZs ──▶ │
   └─────────────────────────┘ └─────────────────────────┘
   ┌─────────────────────────┐ ┌─────────────────────────┐
   │ Private EKS subnet AZ-a │ │ Private EKS subnet AZ-b │  tagged for future EKS
   └─────────────────────────┘ └─────────────────────────┘
   ┌─────────────────────────┐
   │ Management subnet AZ-a  │   single subnet (private, NAT egress)
   │  • ansible-control      │   secret names injected via user-data
   └─────────────────────────┘

   VPC endpoints: ssm, ssmmessages, ec2messages, ec2 (interface) + s3 (gateway)
   Route 53 private zone: A record per host — bastion, winbastion, amazon-N, ubuntu-N,
                          sles15-N/sles16-N, rhel8-N/rhel9-N/rhel10-N, win-N,
                          ansible-control, repo  (there is no "linux-" prefix)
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
     ├─ compute-windows ▶ Windows Server 2022, private, WinRM from control
     └─ dns ──────▶ private hosted zone + dynamic A records for every host
```

---

## Repository structure

```
.
├── deployments/                # ROOT MODULES — run terraform from one of these
│   ├── adds/                   #   AD forest: dc + adc + rodc + client + fileshare, Windows bastion
│   ├── web-app/                #   Ubuntu web + middleware + db + client, Ubuntu bastion
│   ├── multi-environment-ring-fencing/
│   │                           #   that stack x 2-3 isolated rings + shared admin plane
│   └── custom/                 #   every knob exposed (the pre-split root)
│       ├── main.tf             #   naming + estate call
│       ├── variables.tf        #   mirrors modules/estate/variables.tf + naming inputs
│       ├── outputs.tf          #   passthrough of the estate outputs
│       ├── providers.tf        #   AWS provider + default_tags
│       ├── versions.tf         #   required_version, providers, local backend
│       └── terraform.tfvars.example
├── control-repo/               # SEPARATE git repo (ZMS-AWS-Ansible-2), gitignored here
├── README.md
└── modules/
    ├── estate/                 # composes everything below into one estate
    │   ├── main.tf             #   KMS key, random suffix, all module wiring
    │   ├── variables.tf        #   the 74 estate inputs
    │   ├── outputs.tf          #   51 outputs
    │   └── templates/          #   connection-details.tftpl
    ├── estate-ringfenced/      # sibling of estate/: one compute-ubuntu per environment ring
    ├── naming/                 # standardised names + merged tags (locals only, no resources)
    ├── network/                # VPC, IGW, NAT GWs, 4 subnet tiers, route tables, VPC endpoints
    ├── network-ringfence/      # sibling of network/: shared /20 + one /20 per ring, /24 per tier
    ├── dns/                    # Route 53 private hosted zone + dynamic A records
    ├── keypair/                # TLS key pair + aws_key_pair + local .pem (+ optional SSM)
    ├── deployment/             # instance IAM role/profile (SSM core + optional S3 read)
    ├── secrets/                # one consolidated Secrets Manager secret (JSON)
    ├── ansible-control/        # private Ansible control node + cloud-init.yaml
    ├── bastion/                # Ubuntu bastion (SSH entry point)
    ├── bastion-windows/        # Windows bastion (RDP entry point)
    ├── compute-amazonlinux/    # Amazon Linux 2023 workloads
    ├── compute-ubuntu/         # Ubuntu 24.04 workloads
    ├── compute-sles/           # SLES 15 SP7 / 16 workloads
    ├── compute-rhel/           # RHEL 8 / 9 / 10 workloads
    └── compute-windows/        # Windows Server 2022 workloads (one AMI parameter)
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
| `keypair` | Generates an SSH key pair; writes the private key locally; repairs its file permissions; optional SSM mirror. | `tls_private_key`, `aws_key_pair`, `local_sensitive_file`, `terraform_data.key_permissions` (the `icacls`/`chmod` fix), optional `aws_ssm_parameter` |
| `deployment` | IAM instance profile for managed hosts: SSM core (+ scoped S3 read). | `aws_iam_role`, `aws_iam_role_policy_attachment`, optional `aws_iam_role_policy`, `aws_iam_instance_profile` |
| `secrets` | One consolidated Secrets Manager secret holding all nine credential keys (SSH key, WinRM account, DSRM, domain-join, and the three database passwords). | `aws_secretsmanager_secret`, optional `aws_secretsmanager_secret_version` |
| `ansible-control` | Private control node + IAM (EC2 inventory + secrets read + SSM core). Single root volume; the control repo lives at `/opt/control-repo`. | `aws_security_group`, `aws_iam_role`/policies/profile, `aws_instance` |
| `bastion` | Ubuntu jump host in a public subnet; the only public SSH ingress. | `aws_security_group`, `aws_instance`, `aws_eip` |
| `bastion-windows` | Optional Windows jump host in a public subnet; RDP entry point. Tagged `OS=bastion` so Ansible never targets it. | `aws_security_group`, `aws_instance`, `aws_eip` |
| `compute-amazonlinux` | Amazon Linux 2023 workloads, private. AMI via SSM public parameter. | `aws_security_group`, `aws_instance` (for_each); *data* `aws_ssm_parameter` |
| `compute-ubuntu` | Ubuntu 24.04 workloads, private. AMI via SSM public parameter; snap-aware SSM agent enable. The only compute module that accepts `trusted_cidrs`. | `aws_security_group`, `aws_instance` (for_each); *data* `aws_ssm_parameter` |
| `compute-sles` | Optional SLES 15 SP7 / 16 workloads, private. One pool per release; AMI by owner + name filter. | `aws_security_group`, `aws_instance` (for_each); *data* `aws_ami` (for_each) |
| `compute-rhel` | Optional RHEL 8 / 9 / 10 workloads, private. One pool per major; AMI by owner + name filter. | `aws_security_group`, `aws_instance` (for_each); *data* `aws_ami` (for_each) |
| `compute-windows` | Windows Server 2022 workloads (default AMI parameter; override for 2019), private, WinRM listener. | `aws_security_group`, `aws_instance` (for_each); *data* `aws_ssm_parameter` |
| `dns` | Route 53 private hosted zone + one A record per host. | `aws_route53_zone`, `aws_route53_record` (for_each) |
| `estate-ringfenced` | Sibling of `estate`, used only by `deployments/multi-environment-ring-fencing`. Instantiates `compute-ubuntu` once per environment ring. | `random_string`, KMS, and its own module wiring |
| `network-ringfence` | VPC for the ring-fenced estate: public + management + one `ring` subnet tier, with per-ring route tables. | `aws_vpc`, `aws_subnet` (public/management/ring), `aws_nat_gateway`, per-ring `aws_route_table`, `aws_vpc_endpoint` |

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
cd deployments/adds
cp terraform.tfvars.example terraform.tfvars
# Minimum edits:
#   bastion_allowed_cidrs  = ["YOUR.ADMIN.IP/32"]
#   windows_admin_password / dsrm_password   (or export TF_VAR_*)

# ...or a three-tier Ubuntu stack
cd deployments/web-app
cp terraform.tfvars.example terraform.tfvars
# Minimum edit:
#   bastion_allowed_cidrs  = ["YOUR.ADMIN.IP/32"]

# ...or full control
cd deployments/custom
cp terraform.tfvars.example terraform.tfvars
# The shape it ships with is a cheap smoke test and runs NEITHER demo app.
# Section 6b of that file has ready-made role lists for both — uncomment one.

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
That is what lets `adds`, `web-app` and `custom` be applied and destroyed without
touching one another — there is no shared state and no workspace juggling.

```bash
cd deployments/web-app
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
- **`tags`** = `merge(standard_tags, var.tags)` — the standard set is `Environment`,
  `Owner`, `Project`, `ManagedBy = "Terraform"`, `CostCenter`, each driven by its own
  variable; arbitrary user `tags` are merged on top.

Tags are applied **two ways** for full coverage:

1. Provider **`default_tags`** (in `providers.tf`) — applied automatically to every
   taggable resource.
2. Resource-level **`merge(var.tags, { Name = "..." })`** — adds per-resource `Name`,
   `Tier`, `OS`, `Role` tags.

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
  `deployments/multi-environment-ring-fencing`, which is the one deployment that
  fences its rings from each other.
- **Encryption.** All root and data EBS volumes are encrypted; a dedicated KMS key with
  rotation is created by default, or supply your own via `kms_key_id`.
- **IMDSv2 enforced** on every instance (`http_tokens = required`).
- **No public path for management.** Interface VPC endpoints (`ssm`, `ssmmessages`,
  `ec2messages`, `ec2`) plus the S3 gateway endpoint keep management traffic off the
  public internet; Session Manager works without open ports.
- **No secrets in code.** The Windows password and generated private key are
  `sensitive`; the password has no default; secret values live in Secrets Manager.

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

The EKS subnets carry `kubernetes.io/role/internal-elb = 1` (and the public subnets
`kubernetes.io/role/elb = 1`) for future cluster use. The **management** subnet is a
single subnet in the first AZ and hosts the Ansible control node.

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

---

## DNS

The `dns` module creates a **Route 53 private hosted zone** (`private_dns_zone_name`,
default `internal.example.local`) associated with the VPC, and one **A record per
host**, generated dynamically from a map so adding an instance auto-registers it.
Each compute module contributes its own prefix, so the record names are
`bastion`, `winbastion`, `amazon-<n>`, `ubuntu-<n>`, `sles15-<n>` / `sles16-<n>`,
`rhel8-<n>` / `rhel9-<n>` / `rhel10-<n>`, `win-<n>`, `ansible-control`, and a
stable `repo` alias — e.g. `ubuntu-1.internal.example.local`. **There is no
`linux-` prefix**; the per-distro prefix is what keeps the maps from colliding
when they are merged.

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

---

## Compute — Linux & Windows

Both compute modules launch into the private application subnets, with no public IPs,
IMDSv2 enforced, KMS-encrypted root volumes, and the SSM instance profile. AMIs resolve
from SSM public parameters.

### Servers, explicit roles & round-robin AZ placement

The estate is defined by its **role-list variables**, one per OS family (and one
per release pool for SLES and RHEL). Each list has **one entry per server** — list
length *is* the server count — and the value is that server's **role**. The only
length constraint any of them validates is a **maximum of 10**; an empty list is
valid everywhere and simply produces no servers of that kind. There is no minimum
of two, despite what the defaults might suggest. (The one exception is the
ring-fenced estate's `tiers` variable, which genuinely does require 1–10 entries
and validates that they are unique.)

Defaults differ between the **estate module** and the **`custom` root module**, which
is a frequent source of confusion — the table below gives both:

| Variable | OS | Default AMI | `modules/estate` default | `deployments/custom` default |
|---|---|---|---|---|
| `amazon_linux_server_roles` | Amazon Linux 2023 | `amazon_linux_ami_ssm_parameter` | `["db", "web"]` | `["db", "web"]` |
| `ubuntu_server_roles` | Ubuntu 24.04 | `ubuntu_ami_ssm_parameter` | `["db", "web"]` | `["db", "web"]` |
| `windows_server_roles` | Windows Server 2022 | `windows_ami_ssm_parameter` | `[]` — no Windows hosts unless a caller asks | `["dc", "web"]` |

Roles are **lowercase canonical values**. Linux accepts `db`, `web`, `middleware`,
`fileshare` and `client`; Windows accepts `dc`, `adc`, `rodc`, `web`, `fileshare`
and `client`. Each becomes the `Role` tag and therefore the **`role_<value>`**
Ansible inventory group (e.g. `Role=web` → group `role_web`), which is exactly
what the control repo's playbooks target (`role_dc`, `role_web`, `role_db`,
`role_middleware`, `role_fileshare`).

The group name is derived from the tag **verbatim**, so the casing is
load-bearing: `Role=Middleware` yields `role_Middleware`, which matches no
playbook and fails with a bare "no hosts matched".

Adding a role value means editing the allow-list in several places, not one, and
the count differs by OS. The child-module validation is the real gate — miss it
and `terraform plan` fails with a message that points at the module, not at your
tfvars.

A **Linux** role has to be added in seven files: `modules/estate/variables.tf`,
`modules/estate-ringfenced/variables.tf` (the `tiers` variable),
`deployments/custom/variables.tf` (a hand-maintained mirror), and each of
`modules/compute-{amazonlinux,ubuntu,sles,rhel}/variables.tf`. Because SLES
carries two releases and RHEL three, that is 22 separate `contains([...])`
conditions holding the identical list `["db", "web", "middleware", "fileshare",
"client"]`. Grep for that literal and change every hit.

A **Windows** role is easier: only `modules/estate/variables.tf` and
`deployments/custom/variables.tf` validate the values. `modules/compute-windows`
deliberately has no role allow-list — it checks only the ≤10 length and the
first-entry-must-be-`dc` rule — so an unrecognised Windows role is caught one
level up or not at all.

**The lists are append-only in practice.** `for_each` is keyed on the list index
and the subnet is `subnet_ids[idx % az_count]`, so inserting or reordering an
entry changes the name *and* the AZ of every server after it — which replaces
instances you did not intend to touch. In `deployments/web-app`, `middleware` is
therefore the 4th entry even though it sits between web and db logically, and in
`deployments/adds` the file server is the 5th entry even though it belongs beside
the client. Both look untidy on purpose.

(SLES and RHEL key on `"<pool>-<idx + 1>"` — `rhel9-1` — rather than a bare
index, because those families carry several releases side by side. Each release
is its own pool, so appending to `rhel9_server_roles` leaves `rhel8` and `rhel10`
alone. The append-only rule is the same within a pool.)

Each OS list is distributed across the chosen availability zones using **round robin**
by list order: server *i* lands in AZ `i % number_of_azs`. For example,
`windows_server_roles = ["dc", "web", "fileshare"]` with two AZs:

```
windows-1 (dc) → AZ-a    windows-2 (web) → AZ-b    windows-3 (fileshare) → AZ-a
```

Instances are named `<base>-<family>-<n><suffix>` — e.g. `zms-dev-amazonlinux-1-a1b2c3`,
`zms-dev-windows-2-a1b2c3`, `zms-dev-rhel9-1-a1b2c3`.

The EC2 `Name` tag, the output-map key and the DNS record are **not always the
same string**, which is the usual reason a `jq` lookup comes back `null`. SLES and
RHEL are the easy case — tag, key and record all use the pool form (`rhel9-1`).
The others diverge:

| Family | EC2 `Name` tag | Module output key | `linux_private_ips` key | DNS record |
|---|---|---|---|---|
| Amazon Linux | `…-amazonlinux-1-…` | `"1"` | `amazon-1` | `amazon-1` |
| Ubuntu | `…-ubuntu-1-…` | `"1"` | `ubuntu-1` | `ubuntu-1` |
| SLES / RHEL | `…-sles15-1-…`, `…-rhel9-1-…` | `sles15-1`, `rhel9-1` | same | same |
| Windows | `…-windows-1-…` | `"1"` | n/a | `win-1` |

Windows is the one to watch: three different spellings of the same host.

One exception to the name format above: `compute-ubuntu` takes a `name_by_role`
flag that renames instances to `<base>-<role><suffix>` instead of numbering them.
`estate-ringfenced` sets it, so in `deployments/multi-environment-ring-fencing`
hosts are named `zms-ringfence-prod-web-<suffix>` and their DNS records are
`<ring>-<tier>`. Nothing else in the repo turns it on.

The AZ count that drives
the round-robin is **derived, not configured**: each compute module computes
`az_count = length(var.subnet_ids)` internally, and the subnet list comes from
`availability_zones`. `az_count` is a root input only in
`deployments/multi-environment-ring-fencing`; on the estate path, widen
`availability_zones` and the spread follows.

**The workload security groups are not per-port, and there are no SG-to-SG
rules.** Each distro gets one SG whose single ingress rule is `from_port = 0`,
`to_port = 0`, `protocol = "-1"` — *everything* — sourced from CIDRs:
`[vpc_cidr]` for Amazon Linux, SLES, RHEL and Windows, and `[vpc_cidr] +
trusted_cidrs` for Ubuntu, the one family that takes extra ranges. Non-VPC
inbound is still dropped by the default deny, and the bastions are deliberately
*not* in these groups: they keep their own admin-CIDR-locked SGs.

The practical consequence, which is easy to get wrong in the other direction:
**a new application port never needs a Terraform change.** Service Desk moving to
`:8091`, the ZMS services on `:8001`–`:8003`, SMB `445` on the new AD file server
— all already reachable estate-wide the moment the process listens. It is a lab
posture, not a production one; do not copy it into something real.

First-boot `user_data` on Windows ensures the SSM agent, sets the local admin
account from `windows_admin_username`/`windows_admin_password`, and stands up a
WinRM HTTPS listener (self-signed cert).

Every instance carries the discovery tags **`OS`** (`linux`/`windows`), **`Role`** (the
lowercase value you assigned), and **`Environment`** (from the standard tag set).

Each OS family has its own on/off switch — `enable_amazon_linux_compute`,
`enable_ubuntu_compute`, `enable_windows_compute` (all default **true**), plus
`enable_sles_compute` and `enable_rhel_compute` (default **false**). When a toggle is
false the matching module is not created at all and its role list is ignored, so you
can leave the list populated and switch the family back on later. A role list may hold
**0–10** entries. The validation `error_message` talks about emptying the list only
when the family is disabled, but that is advice, not enforcement — the condition
itself is just `length(...) <= 10`, so an empty list on an *enabled* family plans
fine and simply builds nothing.

**The first `windows_server_roles` entry must be `"dc"`.** `windows-adds.yml` builds the
AD forest on the `role_dc` host and every later Windows play (additional DC, domain-join,
RODC, IIS, share, client) assumes that domain exists, so the forest-root DC is always
Windows instance 1. `["web", "dc"]` is rejected at plan time.

**Use `"adc"`, not a second `"dc"`, for an additional writable domain controller.**
`windows-adds.yml` runs `microsoft.ad.domain`, which CREATES a forest, against every
host in `role_dc` — two hosts tagged `Role=dc` therefore build two separate
`alcor.co.in` forests instead of one DC joining the other. `role_adc` is promoted into
the existing forest by `windows-adc.yml` (`microsoft.ad.domain_controller`, writable);
`role_rodc` is the read-only equivalent. Allowed Windows roles are
`dc`, `adc`, `rodc`, `fileshare`, `web`, `client`.

A Windows server whose role is **`dc`**, **`adc`** or **`rodc`** additionally carries
**`Domain_Controller = Enabled`**. Linux instances also carry a **`Distro`** tag
(`amazon` / `ubuntu` / `sles` / `rhel`) and an **`OSVersion`** tag for the multi-release
families — `Distro` drives the SSH login user in Ansible (`ubuntu` → `ubuntu`, all
others → `ec2-user`), since `Role` no longer encodes the OS flavor.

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
  "domain_join_username": "ALCOR\\joinadmin",
  "domain_join_password": "...",
  "mysql_root_password": "...",
  "samba_password": "...",
  "servicedesk_db_password": "..."
}
```

That is the **complete** list — nine keys, no more. It is worth reading it as a
contract rather than a sample, because the failure mode when the two sides
disagree is silent: **a key Ansible reads but Terraform never writes resolves to
the empty string**, so the play succeeds and the service comes up misconfigured.
`servicedesk_db_password` was added for exactly this reason when the Service Desk
app was split into three tiers.

**There is one secret for the whole estate** — no per-playbook secret IDs — but note how
Ansible reads it. `inventory/group_vars/all.yml` deliberately does *not* bind the
decrypted JSON to a global `ansible_credentials` dict, because that would put the SSH
private key and every password in scope for every play, where one stray `debug:` or
`-vvv` would dump the lot. Instead each play that needs a field looks up only that field,
inline at the point of use:

```yaml
"{{ (lookup('amazon.aws.aws_secret', ansible_secret_name, region=aws_region)
     | from_json).winrm_password }}"
```

Plays that need no credentials (the package baseline, most of the Linux app plays) never
touch the secret at all. `ssh_private_key` is mirrored from the generated key pair and
the WinRM fields from `windows_admin_username`/`windows_admin_password`; the rest are
driven by `terraform.tfvars` (`dsrm_password`, `domain_join_username`,
`domain_join_password`, `mysql_root_password`, `samba_password`,
`servicedesk_db_password`) and default to empty. `deployments/adds` deliberately
passes none of the database passwords and relies on those `""` defaults, which is
what keeps its plan clean. The secret **name** is fed to the control node at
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
  **management** subnet (private, no public IP), IMDSv2, KMS-encrypted root volume
  (`ansible_control_root_volume_size`, default 30 GiB — the control repo lives on it).
  Reach it via the bastion (admin SSH) or Session Manager (it carries
  `AmazonSSMManagedInstanceCore`).
- **Bootstrap is a retrying systemd timer, not a `runcmd`.** `cloud-init` writes
  `/usr/local/sbin/zms-control-bootstrap.sh` plus a `zms-control-bootstrap.timer` that
  re-runs it until it succeeds and then disables itself. The script installs
  ansible-core, clones `control_repo_url` to **`/opt/control-repo`**, installs the
  control repo's own `ansible-bootstrap` and `ansible-estate` systemd units, and starts
  them. This replaced a one-shot `runcmd`: cloud-init never retries, so a transient apt
  lock or an unready NAT route used to leave the node permanently empty with no recovery
  short of rebuilding it. Everything lands in `/var/log/zms-control-bootstrap.log`.
  An empty `control_repo_url` is a supported state — the script logs it and disables the
  timer.
- **Push model, not pull.** There is no `ansible-pull`. The two installed timers run
  `scripts/reconverge.sh` (self-converge: refresh the repo, write the SSH key, check the
  inventory) and `scripts/converge.sh` (push the whole estate), on the cadences defined
  by the control repo's own `.timer` units. `reconverge_minutes` is passed through to the
  node for use by that automation.
- **Dynamic inventory + secrets IAM.** A dedicated role grants `ec2:Describe*` (for the
  `amazon.aws.aws_ec2` inventory plugin) and `secretsmanager:GetSecretValue` scoped to
  exactly the single secret ARN — separate from the managed-hosts SSM profile. The
  secrets policy is attached only when the caller sets `attach_secrets_policy = true`
  (both estate modules do); the module default is `false` so a standalone control node
  with no secret still applies.
- **Build-time Secrets Manager handoff.** The one consolidated secret is created **before**
  the control node (`depends_on = [module.secrets]`), and Terraform injects its name, ARN,
  region and the estate's `Environment` tag into the node via `user-data`. `cloud-init`
  writes them to **`/etc/ansible/estate.env`** (`AWS_REGION`, `ANSIBLE_SECRET_NAME`,
  `ANSIBLE_SECRET_ARN`, `ANSIBLE_ESTATE`, `CONTROL_REPO_DIR`), which is the
  `EnvironmentFile` for both systemd units. There is no `/etc/ansible/secrets.env` and no
  `/etc/ansible/secret_vars.yml`. Playbooks resolve the secret at run time via an
  `amazon.aws.aws_secret` lookup keyed on `ANSIBLE_SECRET_NAME`, field by field — the
  whole JSON is deliberately never bound to a single `ansible_credentials` variable, so
  that a `-vvv` run or a failed task cannot dump every credential at once.
- **Push paths (no SG rules involved).** The control node reaches Linux hosts on
  **SSH/22** and Windows hosts on **WinRM HTTPS/5986** purely because every workload
  SG admits all ports from the VPC CIDR. Nothing is scoped to the control node's own
  SG, and no rule is added or removed when `enable_ansible_control` flips — turning
  the control node off removes the pusher, not a permission.
- **Discovery tags.** `OS`, `Role`, and `Environment` on every instance form the contract
  the dynamic inventory groups and `--limit` on.
- **Private DNS.** The control node registers two A records in the private hosted zone,
  `ansible-control.<zone>` and `repo.<zone>`, both pointing at the same private IP
  (`modules/estate/main.tf:44-47`). `repo` is a vestigial alias from when this node was
  meant to serve a package/Git mirror off a dedicated volume — nothing listens on it
  today. Use `ansible-control.<zone>`.

> Alternative: because the SSM endpoints/agent are present, you can run **Ansible over
> SSM** (`amazon.aws.aws_ssm` connection plugin) and skip open SSH/WinRM ports entirely.
> Set `enable_ansible_control = false` to omit the node, secrets, and push rules.

### Bring-up order for Ansible

1. `terraform apply` — creates the control node, the single consolidated secret and
   the IAM it needs. (There are no "push rules" to create: the workload SGs already
   admit the whole VPC CIDR.) With `populate_ansible_secret = true` (default) the secret JSON
   (SSH key + WinRM account) is written automatically — no out-of-band step needed. To
   rotate it later, `put-secret-value` the full JSON:

   ```bash
   aws secretsmanager put-secret-value \
     --secret-id "$(terraform output -raw ansible_secret_name)" \
     --secret-string '{"ssh_private_key":"...","winrm_username":"zmsadmin","winrm_password":"<pw>"}'
   ```

2. On the control node, the secret name/ARN, the region and this estate's
   `ANSIBLE_ESTATE` scope are already in `/etc/ansible/estate.env`. The control repo's
   `aws_ec2` inventory reads them from there; the SSH key and WinRM credential are
   fetched field by field from the single secret's JSON at run time.

---

## Connecting to instances

The generated private key is at `./<key_name>.pem`
(`terraform output -raw private_key_path`); the same key works for the bastion and all
Linux hosts. Bastion login user is `ubuntu`; Amazon Linux is `ec2-user`; Ubuntu is
`ubuntu`.

**SSH to a Linux host via the bastion:**

```bash
# NOTE: deployments/adds has no Linux bastion and therefore no bastion_public_ip
# output — it exposes windows_bastion_public_ip only. There, reach Linux hosts
# with `aws ssm start-session` instead of ProxyJump.
BASTION=$(terraform output -raw bastion_public_ip)
KEY=$(terraform output -raw private_key_path)
# These maps are keyed by POSITION in the role list, not by distro or hostname:
# linux_private_ips  -> amazon-1, ubuntu-1, sles15-1, rhel9-1, ...
# windows_private_ips -> "1", "2", "3", ...   (bare index; quote it in jq)
terraform output -json linux_private_ips | jq .      # look before you guess

LINUX_IP=$(terraform output -json linux_private_ips | jq -r '."amazon-1"')

ssh -i "$KEY" -o ProxyJump=ubuntu@"$BASTION" ec2-user@"$LINUX_IP"   # Amazon Linux
ssh -i "$KEY" -o ProxyJump=ubuntu@"$BASTION" ubuntu@"$LINUX_IP"     # Ubuntu
```

**RDP to a Windows host** (tunnel through the bastion, or use Session Manager):

```bash
# In deployments/adds: 1=dc, 2=adc, 3=rodc, 4=client, 5=fileshare.
WIN_IP=$(terraform output -json windows_private_ips | jq -r '."1"')

# Where a LINUX bastion exists (web-app, custom, ring-fencing), tunnel through it:
ssh -i "$KEY" -L 3389:"$WIN_IP":3389 ubuntu@"$BASTION"   # then RDP to localhost:3389

# deployments/adds sets enable_linux_bastion = false, so $BASTION does not exist
# there. RDP straight to the Windows bastion instead, then hop internally:
#   terraform output -raw windows_bastion_public_ip
# …or use Session Manager below, which works in every deployment.

# Session Manager port-forwarding (no bastion, no open ports):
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

To fix an existing key immediately, in **PowerShell** — this is the same identity
expression the module uses:

```powershell
$Me = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
icacls "<path>\<key_name>.pem" /inheritance:r /grant:r "$($Me):(R)"
```

Use `WindowsIdentity::GetCurrent().Name`, **not** `$env:USERNAME`. The former
yields a fully-qualified `DOMAIN\user` or `MACHINE\user`; the bare name fails to
resolve for some domain and Entra-joined accounts, and `icacls` then rejects the
grant. `/inheritance:r` strips the inherited `Authenticated Users` access;
`/grant:r` leaves read access for only you — which is what OpenSSH requires. On
Linux/macOS the equivalent is `chmod 600 <key_name>.pem`.

If `icacls` fails, the key is almost certainly on a filesystem with no NTFS ACLs —
Google Drive, OneDrive, Dropbox, a network share or a FAT/exFAT volume. The module
warns and exits 0 rather than failing the apply, because the estate is unaffected:
the control node reads the key from Secrets Manager, not from this file. Only
direct `ssh`/`scp` from your own machine breaks. The fix is to point
`private_key_path` at a local disk and re-apply.

---

## Root input variables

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
| `enable_nat_gateway` | bool | `true` | Create NAT GWs + private routes. |
| `single_nat_gateway` | bool | `false` | One shared NAT instead of per-AZ. |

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
| `amazon_linux_server_roles` | list(string) | `["db","web"]` | One entry per Amazon Linux server (**0–10**); lowercase role → `Role` tag → `role_<value>` group. |
| `ubuntu_server_roles` | list(string) | `["db","web"]` | One entry per Ubuntu server (**0–10**); lowercase role → `Role` tag / group. Allowed: `db`, `web`, `middleware`, `fileshare`, `client`. **Append only** — the index is the `for_each` key and the AZ selector. |
| `windows_server_roles` | list(string) | `["dc","web"]` *(root default; the estate module itself defaults to `[]`)* | One entry per Windows server (**0–10**); if non-empty the first entry must be `dc`. Allowed: `dc`, `adc` (additional writable DC), `rodc`, `fileshare`, `web`, `client`. `dc`/`adc`/`rodc` also get `Domain_Controller=Enabled`. |
| `amazon_linux_instance_type` | string | `t3.medium` | Size for all Amazon Linux servers. There is **no** single `linux_instance_type`; each family is sized separately. |
| `ubuntu_instance_type` | string | `t3.medium` | Size for all Ubuntu servers. |
| `sles_instance_type` | string | `t3.medium` | Size for all SLES servers (both the 15 and 16 pools). |
| `rhel_instance_type` | string | `t3.medium` | Size for all RHEL servers (all three pools). |
| `windows_instance_type` | string | `t3.medium` | Size for all Windows servers. `t3.medium` is the practical floor for Windows Server 2022 — smaller types boot but WinRM and the AD roles are painfully slow. |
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
| `ansible_control_root_volume_size` | number | `30` | Control node **root** volume (GiB). `/opt/control-repo` lives here. Renamed 2026-10-15 from `ansible_repo_volume_size`. |
| `control_repo_url` | string | `…/ZMS-AWS-Ansible-2.git` | Git URL the control node clones for its Ansible config (empty skips it). |
| `control_repo_branch` | string | `main` | Branch the control repo is cloned at and `reset --hard` to on every bootstrap run. |
| `reconverge_minutes` | number | `15` | Self-converge interval (minutes) for the control repo's own automation. Not `ansible-pull` — the node pushes. |
| `populate_ansible_secret` | bool | `true` | Write the consolidated secret JSON (SSH key + WinRM account) from Terraform. |

Each `*_server_roles` list has one entry per server, **0 to 10**. An empty list is
accepted whether or not the matching `enable_*_compute` toggle is `false` — the
validation only checks the upper bound, and the toggle wording lives in the
`error_message`, not the condition. With `N`
entries and `A` AZs, server `i` (0-indexed) is placed in AZ `i % A`. Assign roles
from the canonical sets — Linux `db`, `web`, `middleware`, `fileshare`, `client`;
Windows `dc`, `adc`, `rodc`, `fileshare`, `web`, `client` — so the `role_<value>`
groups match the control-repo playbooks.

---

## Root outputs

**Networking** — `vpc_id`, `vpc_cidr`, `availability_zones`, `public_subnet_ids`,
`public_subnet_cidrs`, `private_app_subnet_ids`, `private_app_subnet_cidrs`,
`private_eks_subnet_ids`, `private_eks_subnet_cidrs`, `management_subnet_ids`,
`management_subnet_cidrs`, `subnet_availability_zones`, `nat_gateway_ids`,
`nat_eip_ids`, `public_route_table_id`, `private_route_table_ids`, `vpc_endpoint_ids`.

**DNS** — `private_zone_id`, `private_record_fqdns`.

**Hosts** — `bastion_public_ip`, `bastion_public_dns`, `bastion_private_ip`,
`windows_bastion_public_ip`, `windows_bastion_private_ip`, then **one pair per
distro family**: `amazon_linux_instance_ids` / `amazon_linux_private_ips`,
`ubuntu_instance_ids` / `ubuntu_private_ips`, `sles_instance_ids` /
`sles_private_ips`, `rhel_instance_ids` / `rhel_private_ips`,
`windows_instance_ids` / `windows_private_ips` / `windows_public_ips`. Plus the
two roll-ups `all_host_private_ips` and `all_host_public_ips`, the AMI-resolution
outputs `sles_ami_ids` and `rhel_ami_ids`, and one merged convenience map,
`linux_private_ips`.

There is **no** `linux_instance_ids` and **no** `linux_public_ips` — `linux_private_ips`
is the only `linux_*` output, and it is a merge of the four families rather than a
module of its own. Workloads are private, so `windows_public_ips` and
`all_host_public_ips` come back empty except for the bastions.

Key shapes differ by family, which is what makes `jq` on these maps fiddly:

| Output | Key shape | Example |
| --- | --- | --- |
| `amazon_linux_private_ips`, `ubuntu_private_ips` | bare position | `"1"`, `"2"` |
| `sles_private_ips`, `rhel_private_ips` | `<pool>-<position>` | `"sles15-1"`, `"rhel9-1"` |
| `windows_private_ips` | bare position | `"1"`, `"5"` |
| `linux_private_ips` (merged) | `<family>-<position>` | `"amazon-1"`, `"ubuntu-1"`, `"sles15-1"`, `"rhel9-1"` |
| `all_host_private_ips` | named | `bastion`, `winbastion`, `ansible-control`, `amazon-1`, `ubuntu-1`, `rhel9-1`, `win-1` |

Note the Windows asymmetry: `windows_private_ips` keys on a bare `"1"`, but the
same host appears in `all_host_private_ips` as `win-1`.

`deployments/adds` adds one output of its own, `windows_fileshare_unc` — the
`\\<ip>\data` path of the share `windows-share.yml` publishes on Windows instance
5.

**Ansible control node** — `ansible_control_private_ip`, `ansible_control_instance_id`,
`ansible_control_security_group_id`, `ansible_control_fqdn`, `ansible_secret_arn`,
`ansible_secret_name`.

**Other** — `key_pair_name`, `private_key_path` (`sensitive`), `instance_profile_arn`,
`stack_suffix`, `connection_details_file`.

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
- **secrets** — all 14: `name_prefix`, `suffix`, `tags`, `ssh_private_key`,
  `winrm_username`, `winrm_password`, `dsrm_password`, `domain_join_username`,
  `domain_join_password`, `mysql_root_password`, `servicedesk_db_password`,
  `samba_password`, `set_secret`, `recovery_window_in_days`. `estate` passes 13 of
  them; `recovery_window_in_days` is left at the module default.
- **ansible-control** — all 19: `name_prefix`, `suffix`, `tags`, `vpc_id`, `vpc_cidr`,
  `subnet_id`, `key_name`, `ami_ssm_parameter`, `instance_type`, `root_volume_size`,
  `kms_key_id`, `attach_secrets_policy`, `aws_region`,
  `secret_arn`, `secret_name`, `estate_tag`, `control_repo_url`,
  `control_repo_branch`, `reconverge_minutes`. `attach_secrets_policy` defaults to
  `false` in the module so a standalone control node with no `secret_arn` still
  applies; both estate modules pass `true` explicitly. No `bastion_security_group_id` —
  it ingresses on `vpc_cidr` like everything else. `estate_tag` is the important
  one: it becomes `ANSIBLE_ESTATE` in `/etc/ansible/estate.env` and is what stops
  this control node discovering another deployment's instances.
- **bastion** — `name_prefix`, `suffix`, `tags`, `vpc_id`, `vpc_cidr`, `subnet_id`,
  `key_name`, `ami_ssm_parameter`, `instance_type`, `root_volume_size`, `kms_key_id`,
  `iam_instance_profile`, `bastion_allowed_cidrs`, `associate_eip`.
- **compute-amazonlinux** — `name_prefix`, `suffix`, `tags`, `vpc_id`, `vpc_cidr`,
  `subnet_ids`, `key_name`, `iam_instance_profile`, `kms_key_id`, `instance_type`,
  `root_volume_size`, `amazon_linux_server_roles`, `ami_ssm_parameter`.
- **compute-ubuntu** — `name_prefix`, `suffix`, `tags`, `vpc_id`, `vpc_cidr`,
  `trusted_cidrs`, `name_by_role`, `subnet_ids`, `key_name`, `iam_instance_profile`,
  `kms_key_id`, `instance_type`, `root_volume_size`, `ubuntu_server_roles`,
  `ami_ssm_parameter`. `trusted_cidrs` is unique to this module — no other compute
  family accepts extra source ranges.
- **compute-sles** — `name_prefix`, `suffix`, `tags`, `vpc_id`, `vpc_cidr`,
  `subnet_ids`, `key_name`, `iam_instance_profile`, `kms_key_id`, `instance_type`,
  `root_volume_size`, `sles15_server_roles`, `sles16_server_roles`,
  `sles_ami_owners`, `sles15_ami_name_filter`, `sles16_ami_name_filter`,
  `sles15_ami_id`, `sles16_ami_id`.
- **compute-rhel** — `name_prefix`, `suffix`, `tags`, `vpc_id`, `vpc_cidr`,
  `subnet_ids`, `key_name`, `iam_instance_profile`, `kms_key_id`, `instance_type`,
  `root_volume_size`, `aws_region`, `rhel8_server_roles`, `rhel9_server_roles`,
  `rhel10_server_roles`, `rhel_ami_owners`, `rhel{8,9,10}_ami_name_filter`,
  `rhel{8,9,10}_ami_id`.
- **compute-windows** — `name_prefix`, `suffix`, `tags`, `vpc_id`, `vpc_cidr`,
  `subnet_ids`, `iam_instance_profile`, `kms_key_id`, `windows_admin_username`,
  `windows_admin_password`, `instance_type`, `root_volume_size`,
  `windows_server_roles`, `windows_ami_ssm_parameter`. It takes **no**
  `bastion_security_group_id` or `control_security_group_id` — like every other
  compute module it scopes ingress by `vpc_cidr` alone.
- **dns** — `name_prefix`, `suffix`, `tags`, `vpc_id`, `zone_name`, `force_destroy`,
  `instance_records`, `record_ttl`. `force_destroy` is surfaced at the root as
  `private_dns_force_destroy`.

---

## Customisation recipes

| Goal | Edit in `terraform.tfvars` |
|---|---|
| Rename everything | `name_prefix`, `environment` |
| Retag everything | `tags`, `owner`, `project`, `cost_center` |
| Change network size/layout | `vpc_cidr`, `*_subnet_cidrs`, `availability_zones` |
| Cheaper non-prod networking | `single_nat_gateway = true` |
| Add/remove servers + assign roles | `amazon_linux_server_roles`, `ubuntu_server_roles`, `windows_server_roles` (list entry per server) |
| Resize servers / pick AMIs | `amazon_linux_instance_type`, `ubuntu_instance_type`, `sles_instance_type`, `rhel_instance_type`, `windows_instance_type`, `*_ami_ssm_parameter` |
| Spread servers over more AZs | `availability_zones` (round-robin follows automatically; `az_count` is **not** a root input here — the compute modules derive it as `length(subnet_ids)`) |
| Lock down / open SSH source | `bastion_allowed_cidrs` |
| Disable the Ansible control node | `enable_ansible_control = false` |
| Auto-pull Ansible content | `control_repo_url`, `control_repo_branch`, `reconverge_minutes` |
| Give Ansible artifact access | `artifact_bucket` (scoped S3 read on instances) |

### Running a demo application from `custom`

The shape `deployments/custom/terraform.tfvars.example` ships with is a **smoke
test**: it proves the estate builds and the inventory populates, and it runs
neither demo app. That failure is silent, which is the trap. Both applications
resolve their peers as a role group intersected with a distro group —

```
groups['role_db'] | intersect(groups['distro_ubuntu']) | first
```

— so a missing role is not an error, it is an empty list. The play skips with
"Could not match supplied host pattern", converge stays green, and nothing is
deployed. If you expected an app and got silence, this is why.

**Section 6b of that tfvars example** carries two ready-made, commented-out role
lists. Uncomment one and comment out the active lines in section 6:

| Recipe | Lists | Result |
|---|---|---|
| A — Service Desk | `ubuntu_server_roles = ["web", "middleware", "db", "client"]`, every other family off | The three-tier app from `deployments/web-app`. Also set `servicedesk_db_password` (section 11) or `sdapp` silently falls back to the MySQL root password |
| B — ZMS microservices | `ubuntu = ["web"]`, `amazon = ["web","db"]`, `sles15 = ["web","db"]`, `rhel9 = ["web","db"]` | The four-distro lab: every service crosses a distro boundary to reach its database. Cannot run on fewer distros — disable one and the services crossing it skip |

Both recipes turn Windows off, but `windows_admin_password` is still required: it
has no default, and Terraform validates variables whether or not anything
consumes them.

---

## Bring-up & apply order

0. `cd deployments/<adds|web-app|multi-environment-ring-fencing|custom>` —
   Terraform is never run from the repository root.
1. `cp terraform.tfvars.example terraform.tfvars` and set `bastion_allowed_cidrs`
   (+ `windows_admin_password` and `dsrm_password` for `adds` or a Windows-enabled
   `custom`).
2. `terraform init`
3. `terraform apply` — VPC, subnets (incl. management), NAT, endpoints, bastion,
   compute, IAM, KMS, key pair, secrets containers, Ansible control node, DNS.
4. (Optional) Rotate the consolidated secret JSON later via `aws secretsmanager put-secret-value` — it's populated by Terraform on apply by default.
5. Configure Ansible on the control node (dynamic inventory on `tag:OS`/`tag:Role`;
   fetch credentials from Secrets Manager at run time).

---

## Tear-down

```bash
cd deployments/<the one you applied>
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
  `ansible-control`; `network`/`keypair`/`deployment` → `compute-*`; the compute
  modules and both bastions → `dns`. Note that `compute-*` does **not** depend on
  `ansible-control` — it used to, when the control node's SG was referenced in
  workload ingress rules, but those rules no longer exist, so the control node and
  the workloads are built in parallel. The provider's `default_tags` references only
  the resourceless `naming` module, so there is no provider-on-resource dependency.

---

## Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| `apply` fails on `bastion_allowed_cidrs` | Required with ≥1 CIDR; set your admin `/32` (or `0.0.0.0/0` to allow any source). |
| `apply` fails on `windows_admin_password` | Required with no default; set it or export `TF_VAR_windows_admin_password`. |
| Can't reach a private host | Connect through the bastion (`ProxyJump`) or Session Manager; private hosts have no public IP by design. |
| WinRM auth fails from Ansible | Read the consolidated secret and confirm the WinRM keys actually hold values. Terraform populates them by default (`populate_ansible_secret = true`); if you set it `false`, the container exists but the JSON is empty and Ansible resolves the credentials to `''` rather than erroring. There is no SG rule to check — 5986 is already open from the whole VPC CIDR. |
| Ansible inventory empty | Confirm the control node role has `ec2:Describe*` and instances carry `OS`/`Role` tags. |
| Two applies clobber state | Local backend has no locking — run Terraform from one place only. |
| Ansible converging the wrong estate's hosts | Two deployments share an account+region and the control node predates the `ANSIBLE_ESTATE` filter. Give each deployment a distinct `environment` and rebuild the control node — see [Running more than one deployment](#running-more-than-one-deployment). |
| Second DC built its own forest | It was tagged `Role=dc`. Use `"adc"` for an additional writable DC — see [Compute](#compute--linux--windows). |
| `random_suffix_length` error | Must be between 5 and 7. |

---

## Running more than one deployment

The four deployments are independent stacks — separate state, separate VPC,
separate key pair, separate Secrets Manager secret, separate Ansible control
node. Two things need attention if you run more than one at the same time.

### 1. Give each one a distinct `environment`

`environment` is the second segment of every resource name **and** the value of
the `Environment` tag. The four defaults already differ — `adds`, `webapp`, `dev`
and `ringfence` — so just do not set them all to the same string.

In `multi-environment-ring-fencing`, note that `environment` is the *estate's*
identity, not one of its PROD/UAT/DEV rings; the rings are set in `environments`
and carry an `AppEnv` tag instead.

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

The defaults are `10.0.0.0/16` (custom), `10.90.0.0/16`
(multi-environment-ring-fencing), `10.191.0.0/16` (web-app) and `10.192.0.0/16`
(adds). They only strictly need to differ if you intend to peer them, but keeping
them distinct costs nothing and avoids a surprise later.

Each deployment is a *complete* estate, so running all four means four VPCs,
four control nodes, four KMS keys and four sets of NAT gateways. The three fixed
deployments default to `single_nat_gateway = true` for that reason; `custom`
keeps the HA default of one NAT per AZ. NAT gateways dominate the standing cost
of an idle lab — destroy what you are not using.

`multi-environment-ring-fencing` is the expensive one by instance count: 14
hosts at three rings against 6 for `web-app`. Drop to two rings, or set
`instance_type` per ring, if it is only going to sit idle.
