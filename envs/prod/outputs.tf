output "website_url" {
  value = module.site.url
}

output "allowed_cidrs" {
  value     = local.allowed_cidrs
  sensitive = true
}

output "cloudfront_distribution_id" {
  value = module.site.distribution_id
}

output "table_name" {
  value = module.contact_api.table_name
}

output "function_name" {
  value = module.contact_api.function_name
}
