variable "project" {
  type        = string
  default     = "prod-saas"
  description = "Project name — prefixes resource names and tags."
}

variable "environment" {
  type        = string
  default     = "prod"
  description = "Environment name (prod, staging, dev)."
}

variable "region" {
  type        = string
  default     = "eu-central-1"
  description = "AWS region."
}

variable "vpc_cidr" {
  type        = string
  default     = "10.0.0.0/16"
  description = "CIDR block for the VPC."
}

variable "az_count" {
  type        = number
  default     = 2
  description = "Number of Availability Zones to spread across (2 = HA)."

  validation {
    condition     = var.az_count >= 2 && var.az_count <= 3
    error_message = "az_count must be 2 or 3 for a highly-available setup."
  }
}

# --- Application ---
variable "container_image" {
  type        = string
  default     = ""
  description = "Container image to run. Leave empty to use :latest in the ECR repo created here (the README shows the first push)."
}

variable "container_port" {
  type        = number
  default     = 8000
  description = "Port the app listens on inside the container."
}

variable "desired_count" {
  type        = number
  default     = 2
  description = "Tasks the service starts with, and the fewest autoscaling keeps running. After the first apply autoscaling owns the running count: raising this raises the floor, lowering it only lets the service scale in further."
}

variable "max_count" {
  type        = number
  default     = 6
  description = "Most tasks autoscaling may run, which also caps the Fargate bill."

  validation {
    condition     = var.max_count >= var.desired_count
    error_message = "max_count must be at least desired_count."
  }
}

variable "cpu" {
  type        = number
  default     = 256
  description = "Fargate task CPU units (256 = 0.25 vCPU)."

  validation {
    condition     = contains([256, 512, 1024, 2048, 4096, 8192, 16384, 32768], var.cpu)
    error_message = "cpu must be a Fargate size: 256, 512, 1024, 2048, 4096, 8192, 16384 or 32768."
  }
}

variable "memory" {
  type        = number
  default     = 512
  description = "Fargate task memory in MiB. Each CPU size takes its own range: 512 to 2048 at 256, 1024 to 4096 at 512, 2048 to 8192 at 1024."

  # AWS checks the pair only when the task definition is registered, halfway through an apply.
  # https://docs.aws.amazon.com/AmazonECS/latest/developerguide/fargate-tasks-services.html
  validation {
    condition = contains(lookup({
      256   = [512, 1024, 2048]
      512   = range(1024, 4097, 1024)
      1024  = range(2048, 8193, 1024)
      2048  = range(4096, 16385, 1024)
      4096  = range(8192, 30721, 1024)
      8192  = range(16384, 61441, 4096)
      16384 = range(32768, 122881, 8192)
      32768 = [61440, 122880, 249856]
    }, var.cpu, [var.memory]), var.memory)
    error_message = "Fargate does not run ${var.memory} MiB with ${var.cpu} CPU units; see the task sizes in the Fargate documentation."
  }
}

variable "health_check_path" {
  type        = string
  default     = "/health"
  description = "HTTP path the ALB uses for target health checks."
}

# --- TLS (optional) ---
variable "deregistration_delay_seconds" {
  description = "Seconds the ALB keeps sending in-flight requests to a task it is removing before the task is stopped. AWS's default is 300, which makes every deploy wait five minutes per replaced task."
  type        = number
  default     = 30

  validation {
    condition     = var.deregistration_delay_seconds >= 0 && var.deregistration_delay_seconds <= 3600
    error_message = "deregistration_delay_seconds must be 0 to 3600."
  }
}

variable "certificate_arn" {
  type        = string
  default     = ""
  description = "ACM certificate ARN. If set, the ALB serves HTTPS and redirects HTTP→HTTPS. If empty, it serves plain HTTP (fine for a demo; add a cert for real use)."
}

# --- Database ---
variable "db_instance_class" {
  type        = string
  default     = "db.t4g.micro"
  description = "RDS instance class (t4g.micro is the cheapest Graviton option)."
}

variable "db_allocated_storage" {
  type        = number
  default     = 20
  description = "RDS storage in GB."
}

variable "db_name" {
  type        = string
  default     = "app"
  description = "Initial database name."
}

variable "db_username" {
  type        = string
  default     = "app"
  description = "Master DB username."
}

variable "flow_log_traffic_type" {
  description = "Which VPC traffic the flow logs record: REJECT (cheapest; shows blocked and probing traffic), ACCEPT or ALL."
  type        = string
  default     = "REJECT"

  validation {
    condition     = contains(["REJECT", "ACCEPT", "ALL"], var.flow_log_traffic_type)
    error_message = "flow_log_traffic_type must be REJECT, ACCEPT or ALL."
  }
}

variable "db_slow_query_ms" {
  description = "Postgres logs every statement that runs longer than this many milliseconds, with its duration, to CloudWatch. -1 turns slow-statement logging off."
  type        = number
  default     = 500
}

variable "log_retention_days" {
  description = "Days CloudWatch keeps the app, Postgres and VPC flow logs. Longer costs more storage; 0 keeps them forever."
  type        = number
  default     = 30

  validation {
    condition     = contains([0, 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.log_retention_days)
    error_message = "log_retention_days must be one of the values CloudWatch Logs accepts (1, 3, 5, 7, 14, 30, 60, 90, ... 3653), or 0 for no expiry."
  }
}

variable "db_backup_retention_days" {
  description = "Days RDS keeps automated backups, which is also how far back a point-in-time restore can go."
  type        = number
  default     = 7

  validation {
    condition     = var.db_backup_retention_days >= 1 && var.db_backup_retention_days <= 35
    error_message = "db_backup_retention_days must be 1 to 35. 0 would turn automated backups and point-in-time restore off."
  }
}

variable "db_backup_window" {
  description = "Daily UTC window for RDS automated backups (hh24:mi-hh24:mi, at least 30 minutes). Must not overlap db_maintenance_window."
  type        = string
  default     = "02:00-03:00"

  validation {
    condition     = can(regex("^([01][0-9]|2[0-3]):[0-5][0-9]-([01][0-9]|2[0-3]):[0-5][0-9]$", var.db_backup_window))
    error_message = "db_backup_window must look like 02:00-03:00 (UTC)."
  }
}

variable "db_maintenance_window" {
  description = "Weekly UTC window in which RDS may patch or reboot the instance (ddd:hh24:mi-ddd:hh24:mi). Set it so it lands outside your busiest hours."
  type        = string
  default     = "sun:03:30-sun:04:30"

  validation {
    condition     = can(regex("^(mon|tue|wed|thu|fri|sat|sun):([01][0-9]|2[0-3]):[0-5][0-9]-(mon|tue|wed|thu|fri|sat|sun):([01][0-9]|2[0-3]):[0-5][0-9]$", var.db_maintenance_window))
    error_message = "db_maintenance_window must look like sun:03:30-sun:04:30 (UTC)."
  }
}

variable "db_protect" {
  description = "Production safeguards: deletion protection on RDS and the ALB, a final RDS snapshot, the images in ECR and the ALB access logs kept on destroy, and RDS changes held until db_maintenance_window. Off by default so a demo stack can be destroyed in one step."
  type        = bool
  default     = false
}

variable "db_multi_az" {
  description = "Run RDS with a standby in a second AZ, which takes over on its own if the primary or its AZ fails. Roughly doubles the RDS cost (instance and storage), so off for the demo stack."
  type        = bool
  default     = false
}

variable "enable_waf" {
  description = "Put an AWS WAF web ACL in front of the ALB: AWS's managed rules for common attacks, bad inputs and bad-reputation IPs, plus a per-IP rate limit (waf.tf). Costs about $5 a month, plus $1 per rule and $0.60 per million requests."
  type        = bool
  default     = false
}

variable "waf_rate_limit" {
  description = "Requests one IP may send in 5 minutes before WAF blocks it (with enable_waf)."
  type        = number
  default     = 1000

  validation {
    condition     = var.waf_rate_limit >= 10 && var.waf_rate_limit <= 2000000000
    error_message = "AWS WAF accepts a rate limit from 10 to 2,000,000,000 requests per 5 minutes."
  }
}

variable "enable_alb_access_logs" {
  description = "Write the ALB's access logs (one line per request) to an S3 bucket, kept 30 days (alb_logs.tf). Delivery is free; S3 storage costs cents a month at demo traffic."
  type        = bool
  default     = false
}

variable "enable_container_insights" {
  description = "Turn on CloudWatch Container Insights for the cluster: network, storage and per-task-family metrics on top of the free service CPU and memory. Billed as custom metrics, about $11.50 a month for this one service (docs/COST.md)."
  type        = bool
  default     = false
}

variable "requests_per_target" {
  description = "Opt-in request-count autoscaling: target ALB requests per task per minute. 0 (default) keeps CPU-only scaling; set >0 for an I/O-bound workload, so the service also scales to hold this many requests per task."
  type        = number
  default     = 0

  validation {
    condition     = var.requests_per_target >= 0
    error_message = "requests_per_target must be 0 (disabled) or a positive number of requests per task."
  }
}

variable "github_repository" {
  description = "GitHub repository whose main branch may assume the deploy role, as its OIDC tokens name it: owner/name, or owner@id/name@id for a repository with immutable subject claims (the README shows how to look it up). Empty (default) creates no deploy role and no OIDC provider."
  type        = string
  default     = ""

  # The value goes into a StringEquals condition, so a wildcard would match nothing: refuse it here
  # instead of leaving a role no workflow can assume.
  validation {
    condition     = var.github_repository == "" || can(regex("^[A-Za-z0-9-]+(@[0-9]+)?/[A-Za-z0-9._-]+(@[0-9]+)?$", var.github_repository))
    error_message = "github_repository must be empty, owner/name or owner@id/name@id, without the leading repo: and without wildcards."
  }
}

variable "create_github_oidc_provider" {
  description = "Create the account's GitHub Actions OIDC provider. Set false if the account already has one (there can be only one per URL)."
  type        = bool
  default     = true
}

variable "latency_alarm_seconds" {
  description = "p95 response time, in seconds, above which the latency alarm fires (ALB TargetResponseTime over 5 minutes)."
  type        = number
  default     = 1

  validation {
    condition     = var.latency_alarm_seconds > 0
    error_message = "latency_alarm_seconds must be a positive number of seconds."
  }
}

variable "alarm_email" {
  description = "Email address subscribed to the alarm topic. SNS sends a confirmation link first. Empty (default) creates the topic without a subscriber; attach one later through the alarm_topic_arn output."
  type        = string
  default     = ""

  validation {
    condition     = var.alarm_email == "" || can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.alarm_email))
    error_message = "alarm_email must be empty or an email address."
  }
}
