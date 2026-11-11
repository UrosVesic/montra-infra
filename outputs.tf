output "presigner_invoke_url" {
  description = "Base URL of the presigner API stage (append /presigner for the route)"
  value       = aws_apigatewayv2_stage.live.invoke_url
}

output "artifacts_bucket" {
  value = aws_s3_bucket.artifacts.bucket
}
