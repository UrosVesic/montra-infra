variable "aws_region" {
  type    = string
  default = "eu-central-1" # change to your region
}

variable "account_id" {
  type    = string
  default = "288761758415"
}

variable "s3_cors_allowed_origins" {
  type = list(string)
  default = [
    "http://localhost:5173",
    "https://dvx0wwcsst3r0.cloudfront.net"
  ] # change to your allowed origins
}

variable "montra_presigner_lambda_function_name" {
  type    = string
  default = "montra-presigner" # change to your desired Lambda function name
}

variable "montra_receipt_processor_lambda_function_name" {
  type    = string
  default = "montra-receipt-processor" # change to your desired Lambda function name
}

variable "cognito_user_pool_id" {
  type    = string
  default = "eu-central-1_tYEzhz734"
}

variable "cognito_app_client_id" {
  type    = string
  default = "35kq5tpku3bkv6l9rkg05v2dde"
}

variable "api_cors_allowed_origins" {
  type    = list(string)
  default = [
    "http://localhost:5173",
    "https://dvx0wwcsst3r0.cloudfront.net"
  ]
}
variable "montra_api_lambda_function_name" {
  type    = string
  default = "montra-api"
}
