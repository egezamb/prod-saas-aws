# trivy:ignore:AWS-0053 The ALB is the public front door.
resource "aws_lb" "main" {
  name               = local.name
  load_balancer_type = "application"
  subnets            = aws_subnet.public[*].id
  security_groups    = [aws_security_group.alb.id]

  # Drop requests with header names that are not valid HTTP, instead of passing them to the app,
  # where a parser that reads them differently could be used for request smuggling.
  drop_invalid_header_fields = true

  # With db_protect (real production) a stray destroy or a renamed resource cannot delete the
  # public entry point; the demo stack stays destroyable in one step.
  enable_deletion_protection = var.db_protect

  dynamic "access_logs" {
    for_each = var.enable_alb_access_logs ? [1] : []
    content {
      bucket  = aws_s3_bucket.alb_logs[0].bucket # known at plan time, unlike id
      enabled = true
    }
  }

  tags = { Name = local.name }

  # ELB writes a test file when logging is turned on, so the bucket policy (and its encryption)
  # must be in place first (alb_logs.tf).
  depends_on = [aws_s3_bucket_policy.alb_logs, aws_s3_bucket_server_side_encryption_configuration.alb_logs]
}

resource "aws_lb_target_group" "app" {
  name        = local.name
  port        = var.container_port
  protocol    = "HTTP"
  vpc_id      = aws_vpc.main.id
  target_type = "ip" # Fargate registers task ENIs by IP

  # How long a draining task keeps serving the requests it already has. Set it a little above the
  # slowest request the app should finish, not to AWS's 300 s default.
  deregistration_delay = var.deregistration_delay_seconds

  health_check {
    path                = var.health_check_path
    healthy_threshold   = 2
    unhealthy_threshold = 3
    timeout             = 5
    interval            = 30
    matcher             = "200"
  }

  tags = { Name = local.name }
}

locals {
  tls_enabled = var.certificate_arn != ""
}

# HTTP listener: redirect to HTTPS when a cert is configured, otherwise forward.
# trivy:ignore:AWS-0054 Plain HTTP only without a certificate_arn; with one, port 80 redirects.
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"

  dynamic "default_action" {
    for_each = local.tls_enabled ? [1] : []
    content {
      type = "redirect"
      redirect {
        port        = "443"
        protocol    = "HTTPS"
        status_code = "HTTP_301"
      }
    }
  }

  dynamic "default_action" {
    for_each = local.tls_enabled ? [] : [1]
    content {
      type             = "forward"
      target_group_arn = aws_lb_target_group.app.arn
    }
  }
}

# HTTPS listener — only created when a certificate ARN is provided.
resource "aws_lb_listener" "https" {
  count             = local.tls_enabled ? 1 : 0
  load_balancer_arn = aws_lb.main.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = var.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}
