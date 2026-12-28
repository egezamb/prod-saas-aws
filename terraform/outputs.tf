# With a certificate the app answers on the certificate's domain, which this stack does not know. The
# ALB's own name over https would only show a certificate warning: ACM issues none for it.
output "app_url" {
  description = "Where the app answers without a certificate. Null with certificate_arn: open your own domain, pointed at alb_dns_name."
  value       = local.tls_enabled ? null : "http://${aws_lb.main.dns_name}"
}

output "alb_dns_name" {
  description = "The load balancer's DNS name. With certificate_arn, point your domain here (a CNAME, or a Route 53 alias)."
  value       = aws_lb.main.dns_name
}

output "ecr_repository_url" {
  description = "Push your container image here; the README's quick start has the commands."
  value       = aws_ecr_repository.app.repository_url
}

output "ecs_cluster" {
  description = "ECS cluster name."
  value       = aws_ecs_cluster.main.name
}

output "rds_endpoint" {
  description = "RDS endpoint (reachable only from ECS tasks)."
  value       = aws_db_instance.main.address
}

output "dashboard_url" {
  description = "CloudWatch dashboard."
  value       = "https://${var.region}.console.aws.amazon.com/cloudwatch/home?region=${var.region}#dashboards:name=${aws_cloudwatch_dashboard.main.dashboard_name}"
}

output "github_deploy_role_arn" {
  description = "Set this as the AWS_ROLE_ARN secret of the GitHub repository to enable the deploy workflow. Null without github_repository."
  value       = one(aws_iam_role.deploy[*].arn)
}

output "alarm_topic_arn" {
  description = "SNS topic the alarms publish to: subscribe email, Slack (AWS Chatbot) or a pager here."
  value       = aws_sns_topic.alarms.arn
}
