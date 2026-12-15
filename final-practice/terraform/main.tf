# ACS730 final practice -- supporting AWS infrastructure for the deployed app.
#
# This configuration is VALID Terraform. `terraform validate` passes. That is
# the point: Terraform has no opinion about who can reach your instances.

terraform {
  required_version = "~> 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

variable "aws_region" {
  description = "Region this configuration targets."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Short project name, used as a prefix for every resource name."
  type        = string
  default     = "acs730-final"
}

variable "vpc_cidr" {
  description = "CIDR block for the application VPC."
  type        = string
  default     = "10.40.0.0/16"
}

variable "app_port" {
  description = "TCP port the application container listens on."
  type        = number
  default     = 8000
}

locals {
  common_tags = {
    Project   = var.project
    ManagedBy = "terraform"
  }
}

resource "aws_vpc" "app" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(local.common_tags, {
    Name = "${var.project}-vpc"
  })
}

resource "aws_subnet" "app" {
  vpc_id            = aws_vpc.app.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, 1)
  availability_zone = "${var.aws_region}a"

  tags = merge(local.common_tags, {
    Name = "${var.project}-app"
  })
}

# Task 4: the only way in is the NodePort, and only from the network the caller names.
resource "aws_security_group" "app" {
  name        = "${var.project}-app"
  description = "Application node access"
  vpc_id      = aws_vpc.app.id

  ingress {
    description = "Application NodePort from the allowed network only"
    from_port   = 30080
    to_port     = 30080
    protocol    = "tcp"
    cidr_blocks = [var.allowed_ingress_cidr]
  }

  egress {
    description = "Package and registry traffic within the VPC"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  tags = merge(local.common_tags, {
    Name = "${var.project}-app"
  })
}

output "vpc_id" {
  description = "ID of the application VPC."
  value       = aws_vpc.app.id
}

output "app_security_group_id" {
  description = "ID of the application security group."
  value       = aws_security_group.app.id
}

# ---------------------------------------------------------------------------
# Task 4: the CIDR allowed to reach the NodePort. No default on purpose, so
# the caller has to name the network, and 0.0.0.0/0 is rejected outright.
# ---------------------------------------------------------------------------

variable "allowed_ingress_cidr" {
  description = "The one CIDR allowed to reach the application NodePort (30080)."
  type        = string

  validation {
    condition     = can(cidrhost(var.allowed_ingress_cidr, 0)) && var.allowed_ingress_cidr != "0.0.0.0/0"
    error_message = "allowed_ingress_cidr must be a valid CIDR block and must not be 0.0.0.0/0."
  }
}

# ---------------------------------------------------------------------------
# Task 5: one health signal for the deployed application.
#
# A probe on the workstation requests the Service's /healthz once a minute and
# publishes HealthzUp (1 = answered 200, 0 = did not) with
# final-practice/scripts/publish-healthz.sh. The alarm reads that metric.
# ---------------------------------------------------------------------------

data "aws_caller_identity" "current" {}

data "aws_iam_policy_document" "alerts_key" {
  statement {
    sid       = "AccountAdministersTheKey"
    effect    = "Allow"
    actions   = ["kms:*"]
    resources = ["*"]

    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }

  statement {
    sid       = "CloudWatchAlarmsCanPublishToTheEncryptedTopic"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
    resources = ["*"]

    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com"]
    }
  }
}

# A customer-managed key: CloudWatch can't publish to a topic encrypted with
# the AWS-managed alias/aws/sns key, and tfsec asks for a CMK on SNS topics.
resource "aws_kms_key" "alerts" {
  description             = "Encrypts the ${var.project} alerts topic"
  enable_key_rotation     = true
  deletion_window_in_days = 7
  policy                  = data.aws_iam_policy_document.alerts_key.json

  tags = merge(local.common_tags, {
    Name = "${var.project}-alerts"
  })
}

resource "aws_sns_topic" "alerts" {
  name              = "${var.project}-alerts"
  kms_master_key_id = aws_kms_key.alerts.arn

  tags = merge(local.common_tags, {
    Name = "${var.project}-alerts"
  })
}

resource "aws_cloudwatch_metric_alarm" "healthz_down" {
  alarm_name          = "${var.project}-healthz-down"
  alarm_description   = "The ${var.project} Service did not answer /healthz with HTTP 200 for 2 minutes in a row"
  namespace           = "ACS730/FinalPractice"
  metric_name         = "HealthzUp"
  dimensions          = { Service = "acs730-web" }
  statistic           = "Minimum"
  period              = 60 # the probe publishes once a minute: one datapoint per period
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  treat_missing_data  = "breaching" # a health probe that goes silent counts as down
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]

  tags = merge(local.common_tags, {
    Name = "${var.project}-healthz-down"
  })
}

output "alerts_topic_arn" {
  description = "ARN of the SNS topic the health alarm notifies."
  value       = aws_sns_topic.alerts.arn
}

output "healthz_alarm_name" {
  description = "Name of the CloudWatch alarm on the /healthz probe metric."
  value       = aws_cloudwatch_metric_alarm.healthz_down.alarm_name
}
