# =============================================================================
#  10. PRODUCTION OBSERVABILITY - the same four ideas, but on the real AWS
#      deployment instead of your laptop.
#
#      laptop (docker compose)        AWS (this file)
#      ----------------------        ------------------------------------
#      Promtail  -> Loki             the awslogs driver -> CloudWatch Logs
#      Prometheus                    CloudWatch Metrics (ALB and ECS report
#                                    themselves; nothing to install)
#      Grafana                       a CloudWatch dashboard
#      Alertmanager                  CloudWatch alarms -> SNS -> your inbox
#
#      Nothing here is required for the blue-green deploy to work. It is the
#      monitoring lesson, applied to production.
# =============================================================================

# -----------------------------------------------------------------------------
# 10a. WHERE ALARMS GO. An SNS topic is just a mailing list for alarms.
#      Set alert_email in terraform.tfvars and confirm the email AWS sends you.
# -----------------------------------------------------------------------------
resource "aws_sns_topic" "alerts" {
  name = "${var.project_name}-alerts"
}

resource "aws_sns_topic_subscription" "email" {
  count = var.alert_email != "" ? 1 : 0

  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# -----------------------------------------------------------------------------
# 10b. LOGS BECOMING A METRIC.
#      Our app prints JSON, so CloudWatch can read the fields. This counts
#      every line where level = "ERROR" and turns the count into a metric
#      you can alarm on. This is the bridge from "logs" to "monitoring".
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_log_metric_filter" "errors" {
  name           = "${var.project_name}-error-lines"
  log_group_name = aws_cloudwatch_log_group.app.name
  pattern        = "{ $.level = \"ERROR\" }"

  metric_transformation {
    name          = "AppErrorCount"
    namespace     = var.project_name
    value         = "1"
    default_value = "0"
  }
}

# -----------------------------------------------------------------------------
# 10c. THE ALARMS. Same three questions as the Prometheus rules:
#      is it up, is it failing, is it slow?
#
#      IMPORTANT LESSON ABOUT PERIODS. The Prometheus stack on your laptop
#      reacts in 5 seconds. CloudWatch does not: the load balancer publishes its
#      metrics a few minutes late. A 1-minute alarm window therefore evaluates
#      an empty period, decides everything is fine, and never looks again -
#      the alarm silently misses the outage.
#
#      So every ALB alarm below uses a 5-minute window. The log-based alarm at
#      the bottom can stay at 1 minute, because log data arrives immediately.
#      "How fresh is my data?" is a question you must ask of every alert you
#      ever write.
# -----------------------------------------------------------------------------

# Is it failing? The load balancer counts 5xx responses for us.
resource "aws_cloudwatch_metric_alarm" "alb_5xx" {
  alarm_name          = "${var.project_name}-5xx-errors"
  alarm_description   = "The app returned more than 5 server errors in 5 minutes."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_Target_5XX_Count"
  statistic           = "Sum"
  period              = 300 # wide enough for late-arriving ALB metrics
  evaluation_periods  = 1
  threshold           = 5
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching" # no traffic is not an outage

  dimensions = { LoadBalancer = aws_lb.main.arn_suffix }

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]
}

# Is it slow? p95, not average - averages hide the users who are suffering.
resource "aws_cloudwatch_metric_alarm" "alb_latency" {
  alarm_name          = "${var.project_name}-slow-responses"
  alarm_description   = "95% of requests should finish in under 1 second."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "TargetResponseTime"
  extended_statistic  = "p95"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"

  dimensions = { LoadBalancer = aws_lb.main.arn_suffix }

  alarm_actions = [aws_sns_topic.alerts.arn]
}

# Is it up? When there is no healthy container to send a request to, the load
# balancer answers 503 itself - and THAT is what the user experiences.
#
# Note for the class: the obvious alarm here would be HealthyHostCount on the
# blue target group. Do not do that in a blue-green setup. After a deployment
# the live group is green and blue is legitimately empty, so that alarm would
# scream forever while the site is perfectly fine. Alert on the symptom the
# user feels (a 503), not on the state of one half of the machinery.
resource "aws_cloudwatch_metric_alarm" "no_healthy_targets" {
  alarm_name          = "${var.project_name}-no-healthy-targets"
  alarm_description   = "The load balancer had no healthy container and returned 503 to users."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_ELB_5XX_Count"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching" # no traffic is not an outage

  dimensions = { LoadBalancer = aws_lb.main.arn_suffix }

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]
}

# Are the containers running out of room? (Saturation.)
resource "aws_cloudwatch_metric_alarm" "cpu_high" {
  alarm_name          = "${var.project_name}-cpu-high"
  alarm_description   = "ECS service CPU above 80% over five minutes."
  namespace           = "AWS/ECS"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 1
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"

  dimensions = {
    ClusterName = aws_ecs_cluster.main.name
    ServiceName = aws_ecs_service.app.name
  }

  alarm_actions = [aws_sns_topic.alerts.arn]
}

# Did the app log an ERROR line? Uses the metric we created in 10b.
resource "aws_cloudwatch_metric_alarm" "app_error_lines" {
  alarm_name          = "${var.project_name}-error-log-lines"
  alarm_description   = "The application logged ERROR lines."
  namespace           = var.project_name
  metric_name         = aws_cloudwatch_log_metric_filter.errors.metric_transformation[0].name
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 5
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"

  alarm_actions = [aws_sns_topic.alerts.arn]
}

# -----------------------------------------------------------------------------
# 10d. THE DASHBOARD - the same golden signals as the Grafana one, drawn by
#      CloudWatch. Open it during a deployment and watch the shift happen.
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = "${var.project_name}-overview"

  dashboard_body = jsonencode({
    widgets = [
      {
        type   = "metric"
        x      = 0
        y      = 0
        width  = 12
        height = 6
        properties = {
          title  = "1. Traffic and 2. Errors"
          region = var.aws_region
          period = 60
          view   = "timeSeries"
          metrics = [
            ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", aws_lb.main.arn_suffix, { stat = "Sum", label = "Requests" }],
            [".", "HTTPCode_Target_5XX_Count", ".", ".", { stat = "Sum", label = "5xx errors", color = "#d62728" }],
            [".", "HTTPCode_Target_2XX_Count", ".", ".", { stat = "Sum", label = "2xx OK", color = "#2ca02c" }]
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 0
        width  = 12
        height = 6
        properties = {
          title  = "3. Latency (p50 vs p95)"
          region = var.aws_region
          period = 60
          view   = "timeSeries"
          metrics = [
            ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", aws_lb.main.arn_suffix, { stat = "p50", label = "p50 typical" }],
            ["...", { stat = "p95", label = "p95 slowest 5%" }]
          ]
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 6
        width  = 12
        height = 6
        properties = {
          title  = "4. Saturation - CPU and memory of the containers"
          region = var.aws_region
          period = 60
          view   = "timeSeries"
          metrics = [
            ["AWS/ECS", "CPUUtilization", "ClusterName", aws_ecs_cluster.main.name, "ServiceName", aws_ecs_service.app.name, { stat = "Average", label = "CPU %" }],
            [".", "MemoryUtilization", ".", ".", ".", ".", { stat = "Average", label = "Memory %" }]
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 6
        width  = 12
        height = 6
        properties = {
          title  = "Healthy containers per target group (blue vs green)"
          region = var.aws_region
          period = 60
          view   = "timeSeries"
          metrics = [
            ["AWS/ApplicationELB", "HealthyHostCount", "LoadBalancer", aws_lb.main.arn_suffix, "TargetGroup", aws_lb_target_group.blue.arn_suffix, { stat = "Average", label = "blue" }],
            [".", ".", ".", ".", ".", aws_lb_target_group.green.arn_suffix, { stat = "Average", label = "green" }]
          ]
        }
      },
      {
        type   = "log"
        x      = 0
        y      = 12
        width  = 24
        height = 6
        properties = {
          title  = "Recent application logs (CloudWatch Logs Insights)"
          region = var.aws_region
          view   = "table"
          query  = "SOURCE '${aws_cloudwatch_log_group.app.name}' | fields @timestamp, level, status, duration_ms, path, request_id\n| sort @timestamp desc\n| limit 50"
        }
      }
    ]
  })
}
