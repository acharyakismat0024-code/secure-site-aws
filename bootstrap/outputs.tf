output "state_bucket_name" {
  value = aws_s3_bucket.state.bucket
}

output "account_id" {
  description = "Set this as the AWS_ACCOUNT_ID variable in GitHub."
  value       = local.account_id
}

output "github_plan_role_arn" {
  value = local.github_enabled ? aws_iam_role.plan[0].arn : null
}

output "github_deploy_role_arns" {
  value = { for env, role in aws_iam_role.deploy : env => role.arn }
}
