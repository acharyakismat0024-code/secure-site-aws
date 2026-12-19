output "api_domain" {
  description = "API Gateway hostname, for the CloudFront origin."
  value       = trimprefix(aws_apigatewayv2_api.this.api_endpoint, "https://")
}

output "origin_verify_value" {
  value     = random_password.origin_verify.result
  sensitive = true
}

output "table_name" {
  value = aws_dynamodb_table.messages.name
}

output "function_name" {
  value = aws_lambda_function.contact.function_name
}
