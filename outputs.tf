output "presigner_invoke_url" {
  description = "Base URL of the presigner API stage (append /presigner for the route)"
  value       = aws_apigatewayv2_stage.live.invoke_url
}

output "artifacts_bucket" {
  value = aws_s3_bucket.artifacts.bucket
}

output "api_invoke_url" {
  description = "Base URL of the shared montra-api HTTP API (presigner + montra-api routes)"
  value       = aws_apigatewayv2_stage.live.invoke_url
}

output "frontend_url" {
  description = "CloudFront URL of the frontend"
  value       = "https://${aws_cloudfront_distribution.this.domain_name}"
}

output "frontend_distribution_id" {
  description = "CloudFront distribution ID (for cache invalidation in CI)"
  value       = aws_cloudfront_distribution.this.id
}

output "frontend_bucket" {
  description = "S3 bucket the frontend build is synced to"
  value       = aws_s3_bucket.frontend.bucket
}
