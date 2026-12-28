# The one test that applies (to mocked providers): what a second apply does to a service that
# autoscaling has already scaled.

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

  # An apply hands these ARNs to other resources, which refuse a made-up string.
  mock_resource "aws_lb" {
    defaults = {
      arn = "arn:aws:elasticloadbalancing:eu-central-1:123456789012:loadbalancer/app/prod-saas-prod/0123456789abcdef"
    }
  }
  mock_resource "aws_lb_target_group" {
    defaults = {
      arn = "arn:aws:elasticloadbalancing:eu-central-1:123456789012:targetgroup/prod-saas-prod/0123456789abcdef"
    }
  }
  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/mock"
    }
  }
  mock_resource "aws_sns_topic" {
    defaults = {
      arn = "arn:aws:sns:eu-central-1:123456789012:mock"
    }
  }
  mock_resource "aws_kms_key" {
    defaults = {
      arn = "arn:aws:kms:eu-central-1:123456789012:key/mock"
    }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = {
      arn = "arn:aws:logs:eu-central-1:123456789012:log-group:mock"
    }
  }
}

mock_provider "random" {}

# Stands in for autoscaling: the service runs 5 tasks.
run "service_running_five_tasks" {
  variables {
    desired_count = 5
  }

  assert {
    condition     = aws_ecs_service.app.desired_count == 5
    error_message = "A new service must start with desired_count tasks."
  }
}

run "an_apply_does_not_undo_autoscaling" {
  command = plan

  variables {
    desired_count = 2
  }

  assert {
    condition     = aws_ecs_service.app.desired_count == 5
    error_message = "An apply must leave the running task count to autoscaling."
  }
  assert {
    condition     = aws_appautoscaling_target.ecs.min_capacity == 2 && aws_appautoscaling_target.ecs.max_capacity == 6
    error_message = "Autoscaling must keep between desired_count and max_count (6 by default) tasks."
  }
}
