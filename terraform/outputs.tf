output "app_url" {
  description = "*** THE LINK *** - production, port 80."
  value       = "http://${aws_lb.main.dns_name}"
}

output "test_url" {
  description = "Green test listener - the new version shows up here first."
  value       = "http://${aws_lb.main.dns_name}:9000"
}

output "ecr_repository_url" {
  description = "Docker images are pushed here."
  value       = aws_ecr_repository.app.repository_url
}

output "ecs_cluster_name" {
  value = aws_ecs_cluster.main.name
}

output "ecs_service_name" {
  value = aws_ecs_service.app.name
}

output "codedeploy_app_name" {
  value = aws_codedeploy_app.app.name
}

output "codedeploy_group_name" {
  value = aws_codedeploy_deployment_group.app.deployment_group_name
}


output "task_execution_role_arn" {
  value = aws_iam_role.ecs_execution.arn
}

output "cloudwatch_dashboard_url" {
  description = "The production dashboard - open this during a deployment."
  value       = "https://${var.aws_region}.console.aws.amazon.com/cloudwatch/home?region=${var.aws_region}#dashboards:name=${aws_cloudwatch_dashboard.main.dashboard_name}"
}

output "log_group_name" {
  description = "aws logs tail <this> --follow"
  value       = aws_cloudwatch_log_group.app.name
}

output "alerts_topic_arn" {
  description = "Every CloudWatch alarm publishes here."
  value       = aws_sns_topic.alerts.arn
}

output "github_actions_role_arn" {
  description = "ARN of GitHub Actions OIDC role - used for CI/CD deployments."
  value       = aws_iam_role.github_oidc.arn
}
