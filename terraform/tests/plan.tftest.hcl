# Plan-only tests with mocked providers: no AWS account or credentials needed.
#   cd terraform && terraform init -backend=false && terraform test

mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = {
      names = ["eu-central-1a", "eu-central-1b", "eu-central-1c"]
    }
  }
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{}"
    }
  }
}

mock_provider "random" {}

run "defaults_keep_the_database_private_and_encrypted" {
  command = plan

  assert {
    condition     = aws_db_instance.main.storage_encrypted && !aws_db_instance.main.publicly_accessible
    error_message = "RDS must be encrypted and not publicly accessible."
  }
  assert {
    condition     = !aws_db_instance.main.deletion_protection && aws_db_instance.main.skip_final_snapshot
    error_message = "By default the demo stack must be destroyable in one step (db_protect = false)."
  }
  assert {
    condition     = !aws_lb.main.enable_deletion_protection
    error_message = "By default the ALB must be destroyable with the rest of the demo stack."
  }
  assert {
    condition     = aws_ecr_repository.app.force_delete
    error_message = "By default the ECR repository must be destroyable with the images in it."
  }
  assert {
    condition     = !aws_db_instance.main.multi_az
    error_message = "The demo stack runs RDS in one AZ by default (db_multi_az = false)."
  }
}

run "rds_changes_apply_at_once_on_a_demo_stack" {
  command = plan

  assert {
    condition     = aws_db_instance.main.apply_immediately
    error_message = "Without db_protect an RDS change must not wait for the maintenance window."
  }
}

run "db_protect_holds_rds_changes_for_the_maintenance_window" {
  command = plan

  variables {
    db_protect = true
  }

  assert {
    condition     = !aws_db_instance.main.apply_immediately
    error_message = "With db_protect an apply must not restart the database outside the maintenance window."
  }
}

run "db_multi_az_adds_a_standby" {
  command = plan

  variables {
    db_multi_az = true
  }

  assert {
    condition     = aws_db_instance.main.multi_az
    error_message = "db_multi_az must run RDS with a Multi-AZ standby."
  }
}

run "db_protect_refuses_deletes_and_keeps_a_final_snapshot" {
  command = plan

  variables {
    db_protect = true
  }

  assert {
    condition     = aws_lb.main.enable_deletion_protection
    error_message = "db_protect must also refuse deleting the ALB."
  }
  assert {
    condition     = !aws_ecr_repository.app.force_delete
    error_message = "db_protect must keep an ECR repository that still holds images."
  }

  assert {
    condition     = aws_db_instance.main.deletion_protection && !aws_db_instance.main.skip_final_snapshot
    error_message = "db_protect must turn on deletion protection and the final snapshot."
  }
}

run "alb_access_logs_are_off_by_default" {
  command = plan

  assert {
    condition     = length(aws_s3_bucket.alb_logs) == 0 && length(aws_lb.main.access_logs) == 0
    error_message = "No access log bucket and no access_logs block unless enable_alb_access_logs is set."
  }
}

run "enable_alb_access_logs_writes_to_a_private_expiring_bucket" {
  command = plan

  variables {
    enable_alb_access_logs = true
  }

  assert {
    condition     = length(aws_lb.main.access_logs) == 1 && aws_lb.main.access_logs[0].enabled
    error_message = "enable_alb_access_logs must turn on the ALB's access logs."
  }
  assert {
    condition     = aws_lb.main.access_logs[0].bucket == aws_s3_bucket.alb_logs[0].bucket
    error_message = "The ALB must write to the access log bucket."
  }
  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.alb_logs[0].rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256"
    error_message = "ALB access logs can only be delivered to an SSE-S3 bucket."
  }
  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.alb_logs[0].block_public_acls,
      aws_s3_bucket_public_access_block.alb_logs[0].block_public_policy,
      aws_s3_bucket_public_access_block.alb_logs[0].ignore_public_acls,
      aws_s3_bucket_public_access_block.alb_logs[0].restrict_public_buckets,
    ])
    error_message = "The access log bucket must block all public access."
  }
  assert {
    condition     = one(aws_s3_bucket_lifecycle_configuration.alb_logs[0].rule).expiration[0].days == 30
    error_message = "Access logs must expire after 30 days."
  }
  # The resource ARNs hold the bucket's ARN, which a plan does not know yet.
  assert {
    condition = (
      one(data.aws_iam_policy_document.alb_logs[0].statement[0].principals).identifiers == toset(["logdelivery.elasticloadbalancing.amazonaws.com"])
      && data.aws_iam_policy_document.alb_logs[0].statement[0].actions == toset(["s3:PutObject"])
    )
    error_message = "Only ELB log delivery may write to the access log bucket."
  }
  assert {
    condition     = aws_s3_bucket.alb_logs[0].force_destroy
    error_message = "Without db_protect the demo stack, logs included, must be destroyable in one step."
  }
}

run "db_protect_keeps_the_alb_access_logs" {
  command = plan

  variables {
    enable_alb_access_logs = true
    db_protect             = true
  }

  assert {
    condition     = !aws_s3_bucket.alb_logs[0].force_destroy
    error_message = "With db_protect, destroying the stack must not delete the access logs."
  }
}

run "waf_is_off_by_default" {
  command = plan

  assert {
    condition     = length(aws_wafv2_web_acl.main) == 0 && length(aws_wafv2_web_acl_association.alb) == 0
    error_message = "No web ACL unless enable_waf is set."
  }
  assert {
    condition     = length(aws_cloudwatch_log_group.waf) == 0 && length(aws_wafv2_web_acl_logging_configuration.main) == 0
    error_message = "No WAF log group unless enable_waf is set."
  }
}

run "enable_waf_puts_a_web_acl_in_front_of_the_alb" {
  command = plan

  variables {
    enable_waf     = true
    waf_rate_limit = 500
  }

  assert {
    condition     = length(aws_wafv2_web_acl.main) == 1 && length(aws_wafv2_web_acl_association.alb) == 1
    error_message = "enable_waf must create the web ACL and attach it to the ALB."
  }
  assert {
    condition     = aws_wafv2_web_acl.main[0].scope == "REGIONAL" && length(aws_wafv2_web_acl.main[0].rule) == 4
    error_message = "The web ACL must be regional (an ALB) with the three managed rule groups and the rate limit."
  }
  assert {
    condition = anytrue([
      for r in aws_wafv2_web_acl.main[0].rule :
      # try() rather than a length check first: && only short-circuits from Terraform 1.12.
      try(r.statement[0].rate_based_statement[0].limit, null) == 500
    ])
    error_message = "The rate-based rule must use waf_rate_limit."
  }
  assert {
    condition     = startswith(aws_cloudwatch_log_group.waf[0].name, "aws-waf-logs-")
    error_message = "WAF only logs to a CloudWatch log group whose name starts with aws-waf-logs-."
  }
  assert {
    condition = (
      aws_wafv2_web_acl_logging_configuration.main[0].logging_filter[0].default_behavior == "DROP" &&
      # filter and condition are sets: one() takes their only element.
      one(aws_wafv2_web_acl_logging_configuration.main[0].logging_filter[0].filter).behavior == "KEEP" &&
      one(one(one(aws_wafv2_web_acl_logging_configuration.main[0].logging_filter[0].filter).condition).action_condition).action == "BLOCK"
    )
    error_message = "The WAF log must keep the blocked requests only."
  }
  assert {
    condition = toset([
      for f in aws_wafv2_web_acl_logging_configuration.main[0].redacted_fields : f.single_header[0].name
    ]) == toset(["authorization", "cookie"])
    error_message = "The WAF log must redact the authorization and cookie headers."
  }
}

run "waf_rate_limit_below_the_aws_minimum_is_refused" {
  command = plan

  variables {
    enable_waf     = true
    waf_rate_limit = 5
  }

  expect_failures = [var.waf_rate_limit]
}

run "an_outage_alarms_even_when_no_request_reaches_the_app" {
  command = plan

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.alb_elb_5xx.metric_name == "HTTPCode_ELB_5XX_Count" &&
      aws_cloudwatch_metric_alarm.alb_elb_5xx.namespace == "AWS/ApplicationELB"
    )
    error_message = "The ALB's own 5xx (no healthy target, dropped or timed-out connections) must have an alarm."
  }
}

run "no_healthy_target_alarms_without_traffic" {
  command = plan

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.no_healthy_targets.metric_name == "HealthyHostCount" &&
      aws_cloudwatch_metric_alarm.no_healthy_targets.treat_missing_data == "breaching"
    )
    error_message = "No healthy target must alarm, and a missing data point (nothing registered) must count as down."
  }
}

run "every_alarm_notifies_the_topic_and_back_to_ok" {
  command = plan

  assert {
    condition = alltrue([
      for a in [
        aws_cloudwatch_metric_alarm.alb_5xx,
        aws_cloudwatch_metric_alarm.alb_elb_5xx,
        aws_cloudwatch_metric_alarm.no_healthy_targets,
        aws_cloudwatch_metric_alarm.ecs_cpu,
        aws_cloudwatch_metric_alarm.ecs_memory,
        aws_cloudwatch_metric_alarm.rds_storage,
        aws_cloudwatch_metric_alarm.rds_cpu,
        aws_cloudwatch_metric_alarm.alb_latency,
        aws_cloudwatch_metric_alarm.rds_memory,
      ] : length(a.alarm_actions) == 1 && length(a.ok_actions) == 1
    ])
    error_message = "Every alarm must publish to the alarm topic when it fires and when it clears."
  }
  assert {
    condition     = aws_kms_key.alarms.enable_key_rotation && length(aws_sns_topic_subscription.alarm_email) == 0
    error_message = "The topic's key must rotate, and no subscriber is created without alarm_email."
  }
}

run "alarm_email_subscribes_to_the_topic" {
  command = plan

  variables {
    alarm_email = "oncall@example.com"
  }

  assert {
    condition = (
      length(aws_sns_topic_subscription.alarm_email) == 1 &&
      aws_sns_topic_subscription.alarm_email[0].protocol == "email" &&
      aws_sns_topic_subscription.alarm_email[0].endpoint == "oncall@example.com"
    )
    error_message = "alarm_email must subscribe that address to the alarm topic."
  }
}

run "alarm_email_that_is_not_an_address_is_refused" {
  command = plan

  variables {
    alarm_email = "oncall"
  }

  expect_failures = [var.alarm_email]
}

run "log_groups_share_one_retention" {
  command = plan

  variables {
    log_retention_days = 90
  }

  assert {
    condition = alltrue([
      for g in [aws_cloudwatch_log_group.app, aws_cloudwatch_log_group.rds, aws_cloudwatch_log_group.flow_logs] :
      g.retention_in_days == 90
    ])
    error_message = "log_retention_days must set the retention of the app, Postgres and flow log groups."
  }
}

run "log_retention_cloudwatch_does_not_accept_is_refused" {
  command = plan

  variables {
    log_retention_days = 10
  }

  expect_failures = [var.log_retention_days]
}

run "db_backup_retention_reaches_rds" {
  command = plan

  variables {
    db_backup_retention_days = 14
  }

  assert {
    condition     = aws_db_instance.main.backup_retention_period == 14
    error_message = "db_backup_retention_days must set how long RDS keeps automated backups."
  }
}

run "db_backup_retention_of_zero_is_refused" {
  command = plan

  variables {
    db_backup_retention_days = 0
  }

  expect_failures = [var.db_backup_retention_days]
}

run "rds_backs_up_and_patches_in_the_chosen_windows" {
  command = plan

  assert {
    condition = (
      aws_db_instance.main.backup_window == "02:00-03:00" &&
      aws_db_instance.main.maintenance_window == "sun:03:30-sun:04:30"
    )
    error_message = "RDS must use the configured backup and maintenance windows, not ones AWS picks."
  }
  assert {
    condition     = aws_db_instance.main.auto_minor_version_upgrade
    error_message = "RDS must take minor version (security) upgrades in the maintenance window."
  }
}

run "maintenance_window_without_a_day_is_refused" {
  command = plan

  variables {
    db_maintenance_window = "03:30-04:30"
  }

  expect_failures = [var.db_maintenance_window]
}

run "draining_tasks_do_not_hold_a_deploy_for_five_minutes" {
  command = plan

  assert {
    condition     = tonumber(aws_lb_target_group.app.deregistration_delay) == 30
    error_message = "The target group must drain for deregistration_delay_seconds (30 by default), not AWS's 300 s."
  }
}

run "the_database_refuses_unencrypted_connections" {
  command = plan

  assert {
    condition     = anytrue([for p in aws_db_parameter_group.main.parameter : p.name == "rds.force_ssl" && p.value == "1"])
    error_message = "The parameter group must set rds.force_ssl = 1."
  }
}

run "the_database_url_asks_for_tls" {
  command = plan

  # The password and the address are only known after apply; give the plan both.
  override_resource {
    target          = random_password.db
    override_during = plan
    values = {
      result = "test-password"
    }
  }
  override_resource {
    target          = aws_db_instance.main
    override_during = plan
    values = {
      address = "db.internal.example"
    }
  }

  assert {
    condition     = endswith(nonsensitive(aws_ssm_parameter.database_url.value), "?sslmode=require")
    error_message = "DATABASE_URL must carry sslmode=require so a client never falls back to plain text."
  }
}

run "slow_responses_alarm_on_the_p95" {
  command = plan

  variables {
    latency_alarm_seconds = 2
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.alb_latency.extended_statistic == "p95" &&
      aws_cloudwatch_metric_alarm.alb_latency.threshold == 2
    )
    error_message = "The latency alarm must watch the p95 against latency_alarm_seconds."
  }
}

run "no_github_repository_may_deploy_by_default" {
  command = plan

  assert {
    condition = (
      length(aws_iam_openid_connect_provider.github) == 0 &&
      length(data.aws_iam_openid_connect_provider.github) == 0 &&
      length(aws_iam_role_policy.deploy) == 0
    )
    error_message = "Without github_repository there must be no OIDC provider and no deploy policy."
  }
  # Asked through the output: Terraform 1.15 panics while printing a failed assertion on aws_iam_role.
  assert {
    condition     = output.github_deploy_role_arn == null
    error_message = "Without github_repository there must be no deploy role."
  }
}

run "only_main_of_the_named_repository_may_deploy" {
  command = plan

  variables {
    github_repository = "octo-org@123456/octo-repo@456789"
  }

  assert {
    condition     = length(aws_iam_openid_connect_provider.github) == 1 && length(aws_iam_role_policy.deploy) == 1
    error_message = "github_repository must create the OIDC provider, the deploy role and its policy."
  }
  assert {
    condition = one([
      for c in data.aws_iam_policy_document.deploy_assume[0].statement[0].condition : c
      if c.variable == "token.actions.githubusercontent.com:sub"
      ]) == {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = tolist(["repo:octo-org@123456/octo-repo@456789:ref:refs/heads/main"])
    }
    error_message = "The role must trust exactly the main branch of github_repository, IDs included."
  }
}

run "an_existing_oidc_provider_is_reused" {
  command = plan

  variables {
    github_repository           = "octo-org/octo-repo"
    create_github_oidc_provider = false
  }

  assert {
    condition = (
      length(aws_iam_openid_connect_provider.github) == 0 &&
      length(data.aws_iam_openid_connect_provider.github) == 1 &&
      length(aws_iam_role_policy.deploy) == 1
    )
    error_message = "create_github_oidc_provider = false must look the provider up and still create the role."
  }
}

run "a_wildcard_github_repository_is_refused" {
  command = plan

  variables {
    github_repository = "you/*"
  }

  expect_failures = [var.github_repository]
}

run "max_count_caps_autoscaling" {
  command = plan

  variables {
    max_count = 10
  }

  assert {
    condition     = aws_appautoscaling_target.ecs.max_capacity == 10
    error_message = "max_count must be the most tasks autoscaling may run."
  }
}

run "max_count_below_desired_count_is_refused" {
  command = plan

  variables {
    desired_count = 4
    max_count     = 3
  }

  expect_failures = [var.max_count]
}

run "tasks_run_on_the_architecture_the_image_is_built_for" {
  command = plan

  assert {
    condition = (
      one(aws_ecs_task_definition.app.runtime_platform).cpu_architecture == "X86_64" &&
      one(aws_ecs_task_definition.app.runtime_platform).operating_system_family == "LINUX"
    )
    error_message = "Tasks must run on linux/amd64, the platform the README and the deploy workflow build for."
  }
}

run "the_app_trusts_forwarded_headers_from_the_vpc_only" {
  command = plan

  variables {
    vpc_cidr = "10.20.0.0/16"
  }

  # The task definition holds ARNs a plan does not know yet; give it the ones it uses.
  override_resource {
    target          = aws_ssm_parameter.database_url
    override_during = plan
    values = {
      arn = "arn:aws:ssm:eu-central-1:123456789012:parameter/mock"
    }
  }
  override_resource {
    target          = aws_ecr_repository.app
    override_during = plan
    values = {
      repository_url = "123456789012.dkr.ecr.eu-central-1.amazonaws.com/mock"
    }
  }

  assert {
    condition = one([
      for e in jsondecode(aws_ecs_task_definition.app.container_definitions)[0].environment : e.value
      if e.name == "FORWARDED_ALLOW_IPS"
    ]) == "10.20.0.0/16"
    error_message = "FORWARDED_ALLOW_IPS must be the VPC's CIDR, where the ALB connects from, and nothing wider."
  }
}

run "container_insights_is_off_by_default" {
  command = plan

  assert {
    condition     = one(aws_ecs_cluster.main.setting).value == "disabled"
    error_message = "Container Insights bills per metric, so it must stay off unless enable_container_insights is set."
  }
  assert {
    condition     = aws_cloudwatch_metric_alarm.ecs_cpu.namespace == "AWS/ECS"
    error_message = "The ECS alarm must use the metrics that exist without Container Insights."
  }
}

run "enable_container_insights_turns_it_on" {
  command = plan

  variables {
    enable_container_insights = true
  }

  assert {
    condition     = one(aws_ecs_cluster.main.setting).name == "containerInsights" && one(aws_ecs_cluster.main.setting).value == "enabled"
    error_message = "enable_container_insights must turn on the cluster's containerInsights setting."
  }
}

run "without_a_certificate_app_url_is_the_load_balancer" {
  command = plan

  override_resource {
    target          = aws_lb.main
    override_during = plan
    values = {
      arn      = "arn:aws:elasticloadbalancing:eu-central-1:123456789012:loadbalancer/app/mock/0123456789abcdef"
      dns_name = "mock.eu-central-1.elb.amazonaws.com"
    }
  }

  assert {
    condition     = output.app_url == "http://mock.eu-central-1.elb.amazonaws.com"
    error_message = "Without a certificate app_url must be the load balancer over plain HTTP."
  }
}

run "with_a_certificate_app_url_does_not_name_the_load_balancer" {
  command = plan

  variables {
    certificate_arn = "arn:aws:acm:eu-central-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
  }

  override_resource {
    target          = aws_lb.main
    override_during = plan
    values = {
      arn      = "arn:aws:elasticloadbalancing:eu-central-1:123456789012:loadbalancer/app/mock/0123456789abcdef"
      dns_name = "mock.eu-central-1.elb.amazonaws.com"
    }
  }

  assert {
    condition     = output.app_url == null
    error_message = "No certificate can match the load balancer's own name, so app_url must not offer it over https."
  }
  assert {
    condition     = output.alb_dns_name == "mock.eu-central-1.elb.amazonaws.com"
    error_message = "alb_dns_name must be the name to point the certificate's domain at."
  }
}

run "the_execution_role_reads_only_the_secrets_the_task_gets" {
  command = plan

  # ARNs are only known after apply; give the plan two different ones.
  override_resource {
    target          = aws_ssm_parameter.database_url
    override_during = plan
    values = {
      arn = "arn:aws:ssm:eu-central-1:123456789012:parameter/mock/database_url"
    }
  }
  override_resource {
    target          = aws_ssm_parameter.db_password
    override_during = plan
    values = {
      arn = "arn:aws:ssm:eu-central-1:123456789012:parameter/mock/db_password"
    }
  }

  assert {
    condition     = one(data.aws_iam_policy_document.ssm_read.statement).resources == toset(["arn:aws:ssm:eu-central-1:123456789012:parameter/mock/database_url"])
    error_message = "The execution role must read exactly the parameters in the task definition's secrets."
  }
}

run "the_largest_memory_of_a_cpu_size_is_accepted" {
  command = plan

  variables {
    cpu    = 4096
    memory = 30720
  }

  assert {
    condition     = aws_ecs_task_definition.app.cpu == "4096" && aws_ecs_task_definition.app.memory == "30720"
    error_message = "cpu and memory must reach the task definition."
  }
}

run "the_largest_fargate_task_is_accepted" {
  command = plan

  variables {
    cpu    = 32768
    memory = 249856
  }

  assert {
    condition     = aws_ecs_task_definition.app.memory == "249856"
    error_message = "32 vCPU with 244 GB is a size Fargate offers."
  }
}

run "memory_fargate_does_not_offer_at_that_cpu_is_refused" {
  command = plan

  variables {
    cpu    = 256
    memory = 4096
  }

  expect_failures = [var.memory]
}

run "a_cpu_size_fargate_does_not_have_is_refused" {
  command = plan

  variables {
    cpu = 300
  }

  expect_failures = [var.cpu]
}

run "one_task_near_its_memory_limit_alarms" {
  command = plan

  assert {
    condition     = aws_cloudwatch_metric_alarm.ecs_memory.metric_name == "MemoryUtilization" && aws_cloudwatch_metric_alarm.ecs_memory.statistic == "Maximum"
    error_message = "The memory alarm must follow the fullest task: the average hides one leaking task among healthy ones."
  }
}
