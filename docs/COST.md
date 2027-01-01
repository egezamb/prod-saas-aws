# Cost — honest monthly estimate

What the default configuration costs in `eu-central-1`, on demand, before tax and
free tiers. The unit prices come from [AWS's public price
files](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/using-the-aws-price-list-bulk-api.html),
read on 28 December 2026; a month is 730 hours. Prices vary by region and change
over time, so check them again before you rely on the total.

| Component | Default | Arithmetic | Monthly (USD) |
|---|---|---|---:|
| **NAT gateway** | 1 | $0.052/h × 730 | **37.96** |
| **RDS PostgreSQL** | `db.t4g.micro`, 20 GB gp3, single-AZ | $0.019/h × 730 + 20 GB × $0.137 | **16.61** |
| **ECS Fargate** (x86) | 2 tasks × 0.25 vCPU / 0.5 GB | 2 × (0.25 × $0.04656 + 0.5 × $0.00511) × 730 | **20.72** |
| **Application Load Balancer** | 1 | $0.027/h × 730 | **19.71** |
| **Public IPv4 addresses** | 3: one for the NAT gateway, one per AZ for the ALB | 3 × $0.005/h × 730 | **10.95** |
| **KMS key** for the alarm topic | 1 | $1 per key | **1.00** |
| **CloudWatch alarms** | 11: 9 here, 2 that target tracking creates | 11 × $0.10 | **1.10** |
| **Fixed total** | | | **108.05** |
| **Usage** (estimate, light traffic) | | see below | **~1–3** |
| **Total** | | | **≈ $110 / month** |

Usage is an estimate; these are the prices behind it:

- NAT gateway: $0.052 per GB, on top of the hours.
- ALB: $0.008 per LCU-hour. Near zero when idle, $5.84 a month for one LCU used
  around the clock.
- CloudWatch Logs: $0.63 per GB taken in.
- ECR: $0.10 per GB-month. Ten images of this app are about 0.6 GB.

SSM standard parameters, the dashboard (the first three in an account) and the
first 1,000 alarm emails a month are free. The first ten alarms in an account are
free too, so the alarm line may drop to $0.10 for you; `requests_per_target` adds two
more. Under load, Fargate grows with the
tasks: $10.36 each, so $62 at the default `max_count` of 6.

## What the switches add

| Switch | Arithmetic | Monthly (USD) |
|---|---|---:|
| `db_multi_az = true` | $0.037/h × 730 + 20 GB × $0.274, instead of 16.61 | **+15.88** |
| `enable_container_insights = true` | about 38 metrics × $0.30, plus some 0.2 GB of logs | **~11.50** (estimate) |
| `enable_waf = true` | web ACL $5 + 4 rules × $1 | **9.00** + $0.60 per million requests |
| `enable_alb_access_logs = true` | S3 at $0.0245 per GB-month, 30 days kept; delivery is free | **cents** (estimate) |

The metric count is the one in AWS's own [pricing
example](https://aws.amazon.com/cloudwatch/pricing/): 13 per cluster, 15 per service
and 10 per task family. WAF logs only blocked requests, so its log costs cents
unless the site is under attack.

## The honest takeaway

**$68.62 of the $108.05 is the NAT gateway, the ALB and their public IPs: a fixed
hourly cost, before you serve a single request.** That's the price of the "textbook
production" shape. If you're running a demo or a tiny SaaS, you don't need to pay it.

## How to make it much cheaper

| Change | Saves per month | Trade-off |
|---|---:|---|
| **Drop the NAT gateway**: run the tasks in public subnets with a public IP each | **~$34** | 41.61 for the NAT gateway and its IP, less 2 × 3.65 for the tasks' IPs. Only the security group stands between the tasks and the internet. |
| **Replace the ALB** with Caddy on a `t4g.nano` | **~$20** | 27.01 for the ALB and its IPs, less 7.15 for the instance and its IP (and a little for its disk). You manage the box; one box, no managed LB features. |
| **Fargate Spot** for the service | up to ~$14 (estimate) | AWS says up to 70% off; the Spot price moves. Tasks can be reclaimed, fine for stateless web tiers. |
| **`desired_count = 1`** for a dev stack | **~$10** | No spare task when one fails, or its AZ does. |

**VPC endpoints are not a way to save here.** Without a NAT gateway the tasks need
interface endpoints for `ecr.api`, `ecr.dkr`, `logs` and `ssm`. In two AZs that is
4 × 2 × $0.012/h × 730 = **$70.08**, against $41.61 for the NAT gateway and its IP,
and the tasks lose the rest of the internet. They are worth it for isolation, not for
the bill. Only the S3 gateway endpoint is free: it takes the image layers, which ECR
serves from S3, off the NAT gateway's per-GB charge.

No NAT gateway, Fargate Spot and one task come to about **$52 a month**, most of it
the ALB with its IPs ($27) and RDS ($17). Without the ALB as well it is about $32.

> A big reason to show this file: knowing *where the money goes* and how to cut it
> is a real part of the DevOps job, not an afterthought.
