# Architecture

## Request path

1. A client hits the **ALB** on 80/443 (public subnets, 2 AZs).
2. If a TLS cert is configured, 80 redirects to 443; the listener forwards to the
   **target group** on the container port.
3. The target group routes to healthy **ECS Fargate** tasks (private subnets),
   registered by IP. Health is the app's `/health` endpoint. The app takes the
   client's IP and scheme from the ALB's `X-Forwarded-*` headers, which it trusts
   only from inside the VPC (`FORWARDED_ALLOW_IPS`), and keeps idle connections
   open longer than the ALB does (75 s against 60 s).
4. **RDS PostgreSQL** accepts connections on 5432 from the ECS security group
   only, and has no public access. The tasks get its address and credentials in
   `DATABASE_URL`. The sample app only reports that the variable is set: it has no
   Postgres driver and opens no connection, that part is your app's.
5. Outbound traffic from tasks (image pulls, external APIs) leaves through the
   **NAT gateway**.

## Layers

| Layer | Resource | Where |
|---|---|---|
| Edge | Application Load Balancer + listeners | public subnets |
| Compute | ECS Fargate service + task definition + autoscaling | private subnets |
| Data | RDS PostgreSQL + subnet group | private subnets |
| Registry | ECR (scan-on-push, lifecycle keep-10) | regional |
| Secrets | SSM Parameter Store (SecureString) | regional |
| Identity | IAM execution role (pull + logs + SSM read) & task role | — |
| Telemetry | CloudWatch logs, dashboard, alarms | regional |

## Security groups (the chain)

```
Internet ──(80/443)──► alb-sg ──(:8000)──► ecs-sg ──(:5432)──► rds-sg
```

Each tier only accepts traffic from the tier in front of it — no security group
is open to `0.0.0.0/0` except the ALB.

## Deploy flow (CI/CD)

- **PR** → `terraform fmt/validate/test`, tflint, trivy, app tests, and the built
  image run read-only and asked for `/health` (CI).
- **Merge to main** (app changes) → the same CI jobs, and only if they pass:
  build the image, push it to ECR tagged with the commit SHA (tags are
  immutable), register a task definition revision with only the image changed,
  point the service at it, and wait until the service is stable. Rolling back is
  pointing the service at an earlier revision.
- **Credentials:** GitHub OIDC into the `github-deploy` role from `github.tf`,
  created when `github_repository` names a repository (output
  `github_deploy_role_arn` → repository secret `AWS_ROLE_ARN`). Only `main` of
  that repository can assume it, and it can only push to this ECR
  repository, register task definitions and roll this service. No static AWS
  keys. The workflow skips cleanly while `AWS_ROLE_ARN` isn't set.

## HA and scaling posture

- **2 AZs** for the network and target group; ECS spreads tasks across them.
- **Autoscaling** 2→6 tasks on CPU (`desired_count` → `max_count`).
- RDS is **single-AZ by default** (cost) — set `db_multi_az = true` for real HA.
