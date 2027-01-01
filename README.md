# Production SaaS on AWS — Terraform reference

![Terraform](https://img.shields.io/badge/Terraform-1.11+-7B42BC?logo=terraform&logoColor=white)
![AWS](https://img.shields.io/badge/AWS-ECS%20Fargate%20%C2%B7%20RDS%20%C2%B7%20ALB-FF9900?logo=amazonaws&logoColor=white)
![CI](https://img.shields.io/badge/CI-GitHub%20Actions-2088FF?logo=githubactions&logoColor=white)
![License](https://img.shields.io/badge/license-MIT-lightgrey)

A **complete, opinionated reference** for running a containerized web app in
production on AWS — the whole thing an engineer wires up for a real SaaS, as
readable Terraform you can `apply` in your own account. Networking, container
platform, database, load balancer, CI/CD, secrets, autoscaling, and
observability — plus an **honest monthly cost breakdown** (see [docs/COST.md](docs/COST.md)).

Not "hello world," not a 3,000-star framework — a **real, end-to-end estate**
you can read top-to-bottom and learn the actual job from.

---

## Architecture

```
                 Internet
                    │  HTTP/HTTPS
                    ▼
        ┌───────────────────────┐        public subnets (2 AZ)
        │  Application Load      │◄───────────────────────────────
        │  Balancer (+ ACM TLS)  │
        └───────────┬───────────┘
                    │  forward :8000
                    ▼
        ┌───────────────────────┐        private subnets (2 AZ)
        │  ECS Fargate service   │  ──►  autoscaling (CPU target 60%, 2→6 tasks)
        │  (containerized app)   │
        └───────────┬───────────┘
                    │  postgres :5432 (SG-locked)
                    ▼
        ┌───────────────────────┐
        │  RDS PostgreSQL 16     │  encrypted, 7-day backups, private
        └───────────────────────┘

  ECR ── image registry (scan-on-push, keep-last-10)
  SSM Parameter Store ── DB creds as SecureString → injected into tasks
  CloudWatch ── logs + dashboard + alarms → SNS (encrypted) → email / Slack / pager
  IAM ── least-privilege task & execution roles
```

Every box is Terraform in [`terraform/`](terraform/). The app in [`app/`](app/)
is a tiny FastAPI service — deliberately minimal, because the point is the
infrastructure around it.

## What this demonstrates

- **Cloud-native compute** — ECS Fargate (no servers to manage), rolling deploys,
  target-tracking **autoscaling**.
- **Real networking** — VPC across 2 AZs, public/private subnet split, the app and
  database with **no public exposure**, security groups chained ALB → ECS → RDS.
- **Managed data** — RDS PostgreSQL, encrypted, automated backups, private.
- **Secrets done right** — generated in Terraform, stored as **SSM SecureString**,
  injected into containers at runtime — never in code, image, or task definition.
- **CI/CD** — GitHub Actions: `terraform validate` and `test`, app tests and a smoke test
  of the image on every PR; on merge the same checks again, then build → ECR → **roll
  ECS** (OIDC, no long-lived keys). Deploy **skips safely** until creds are configured.
- **Observability** — CloudWatch log group, a one-screen dashboard, and alarms
  that reach a person through an encrypted SNS topic: app 5xx, the ALB's own 5xx,
  no healthy task (fires with zero traffic), p95 latency, ECS CPU and
  memory, and RDS CPU, memory and storage. The Postgres log goes to CloudWatch too, with
  every statement slower than `db_slow_query_ms` (500 ms).
- **Cost-awareness** — a transparent [cost breakdown](docs/COST.md) and how to cut it.

## Quick start

```bash
cd terraform
terraform init
terraform apply                      # creates the estate (ECR empty for now)

# build & push the app image to the ECR repo Terraform just made
cd ../app
aws ecr get-login-password --region eu-central-1 \
  | docker login --username AWS --password-stdin "$(cd ../terraform && terraform output -raw ecr_repository_url | cut -d/ -f1)"
# linux/amd64 is what the tasks run on; an Apple Silicon Mac builds arm64 without it
docker build --platform linux/amd64 -t "$(cd ../terraform && terraform output -raw ecr_repository_url):latest" .
docker push "$(cd ../terraform && terraform output -raw ecr_repository_url):latest"

cd ../terraform
# The first deployment found no image and stopped (the circuit breaker has nothing to roll back to),
# so start a new one now that the image exists.
aws ecs update-service --cluster prod-saas-prod --service prod-saas-prod --force-new-deployment
terraform output app_url             # open it once the service is stable
```

From then on, deploys can go through GitHub Actions. By default no repository may deploy into your
account; name yours in `github_repository` and apply again:

```bash
# what GitHub calls your repository in its OIDC tokens, without the leading "repo:"
gh api repos/OWNER/REPO/actions/oidc/customization/sub --jq .sub_claim_prefix
terraform apply -var github_repository="OWNER/REPO"   # that value
```

It is `owner/name` for older repositories and `owner@id/name@id` for those created, renamed or
transferred after 15 July 2026; AWS compares it exactly, so the wrong form fails to assume the role.
Keep the variable in a `terraform.tfvars` file, or the next apply without it removes the role. If the
account already has GitHub's OIDC provider, also set `create_github_oidc_provider = false`.

Then set the `github_deploy_role_arn` output as the repository secret `AWS_ROLE_ARN`, and every merge
to `main` that changes `app/` ships a new image. `deploy.yml` has the region and the names fixed at
the top (`eu-central-1`, `prod-saas-prod`): change them there if you change `region`, `project` or
`environment`.

TLS is optional: set `-var certificate_arn=<acm-arn>` and the ALB serves HTTPS and
redirects HTTP→HTTPS. Then point the certificate's domain at the `alb_dns_name` output (a CNAME or a
Route 53 alias) and open that domain. Without it the app is on plain HTTP at `app_url`, fine for a demo.

**Tear down:** `terraform destroy`, which also deletes the images in ECR and keeps no database
snapshot; `db_protect = true` keeps both and has to be turned off first. See
[docs/COST.md](docs/COST.md) — the NAT gateway and ALB bill by the hour whether or not you get traffic.

## Repo layout

```
prod-saas-aws/
├── terraform/     # the estate: network · ecs · rds · alb · ecr · iam · secrets · observability
├── app/           # sample FastAPI app + Dockerfile + test
├── .github/       # CI (validate + test) and CD (CI → build → ECR → roll ECS)
└── docs/          # ARCHITECTURE · DECISIONS · COST
```

## Docs

- [Architecture](docs/ARCHITECTURE.md) — request path, layers, why this shape
- [Decisions](docs/DECISIONS.md) — Fargate vs EC2, single NAT, secrets, TLS…
- [Cost](docs/COST.md) — honest ~monthly breakdown + how to make it cheaper

## Not production-hardened out of the box

This is a **reference** — clear over maximal. Before real production, turn on:

- `db_multi_az` and `db_protect` (a standby in a second AZ; deletion protection on RDS and the ALB, and a final snapshot);
- `db_backup_retention_days`, `db_backup_window` and `db_maintenance_window` to match your recovery point and quiet hours;
- `log_retention_days` for how long logs must be kept where you operate;
- `enable_waf` for AWS WAF in front of the ALB, with its blocked requests logged to CloudWatch (`aws-waf-logs-…`);
- `enable_alb_access_logs` for one line per request in S3 (who called what, and how slowly), kept 30 days;
- `enable_container_insights` for network, storage and task metrics beyond CPU and memory (about $11.50 a month);
- `alarm_email` so the alarms reach someone (or subscribe Slack or a pager to the `alarm_topic_arn` output);
- remote state in S3 with `use_lockfile` (see [Decisions](docs/DECISIONS.md));
- per-environment workspaces.

`terraform test` (mocked providers, no AWS account) checks what each switch does.

## License

MIT — clone, read, adapt, learn from it.
