variable "one_time_schedule_utc" {
  type        = string
  description = "Optional future UTC timestamp for the scheduled smoke test (YYYY-MM-DDTHH:MM:SS, no Z)."
  default     = null

  validation {
    condition = var.one_time_schedule_utc == null ? true : (
      can(regex("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}$", var.one_time_schedule_utc)) &&
      can(formatdate("YYYY", "${var.one_time_schedule_utc}Z"))
    )
    error_message = "one_time_schedule_utc must be null or a UTC timestamp in YYYY-MM-DDTHH:MM:SS form."
  }
}

locals {
  schedules = merge(
    { monthly = { expression = "cron(0 9 1 * ? *)", state = "DISABLED" } },
    var.one_time_schedule_utc == null ? {} : {
      once = { expression = "at(${var.one_time_schedule_utc})", state = "ENABLED" }
    },
  )
}

resource "aws_scheduler_schedule_group" "collector" {
  name = local.name
}

resource "aws_iam_role" "scheduler" {
  name = "${local.name}-scheduler"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "scheduler.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = {
        StringEquals = { "aws:SourceAccount" = var.sandbox_account_id }
        # Scheduler supplies the group ARN, not the individual schedule ARN.
        ArnLike = { "aws:SourceArn" = "arn:aws:scheduler:${local.region}:${var.sandbox_account_id}:schedule-group/${aws_scheduler_schedule_group.collector.name}" }
      }
    }]
  })
}

resource "aws_iam_role_policy" "scheduler" {
  name = "invoke-only-the-f5-collector"
  role = aws_iam_role.scheduler.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "lambda:InvokeFunction"
      Resource = "arn:aws:lambda:${local.region}:${var.sandbox_account_id}:function:${aws_lambda_function.collector.function_name}"
    }]
  })
}

# Both schedules share the same target, role, and payload. The lab proves a
# timed delivery without turning on recurring collection of private data.
resource "aws_scheduler_schedule" "collector" {
  for_each = local.schedules

  name                         = "${local.name}-${each.key}"
  group_name                   = aws_scheduler_schedule_group.collector.name
  schedule_expression          = each.value.expression
  schedule_expression_timezone = "UTC"
  state                        = each.value.state

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = aws_lambda_function.collector.arn
    role_arn = aws_iam_role.scheduler.arn
    # Scheduler substitutes literal <...> tokens in Input. jsonencode would
    # escape the brackets as Unicode and leave the tokens unsubstituted.
    input = <<-JSON
      {
        "schedule_arn": "<aws.scheduler.schedule-arn>",
        "scheduled_time": "<aws.scheduler.scheduled-time>",
        "execution_id": "<aws.scheduler.execution-id>",
        "attempt_number": "<aws.scheduler.attempt-number>"
      }
    JSON

    retry_policy {
      maximum_event_age_in_seconds = 300
      maximum_retry_attempts       = 0
    }
  }

  depends_on = [aws_iam_role_policy.scheduler]
}
