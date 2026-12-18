output "cluster_name" {
  description = "The name of the ECS cluster"
  value       = aws_ecs_cluster.main.name
}

output "task_definition_arn" {
  description = "The ARN of the ECS task definition"
  value       = aws_ecs_task_definition.webhook.arn
}

output "task_role_arns" {
  description = "The ARNs of the task role and the task execution role of the task definition"
  value       = [aws_iam_role.ecs_task_role.arn, aws_iam_role.ecs_task_execution_role.arn]
}

output "container_name" {
  description = "The name of the agent container in the ECS task definition"
  value       = var.task_name
}

output "security_group_id" {
  description = "The ID of the security group for ECS tasks"
  value       = aws_security_group.ecs_tasks.id
}
