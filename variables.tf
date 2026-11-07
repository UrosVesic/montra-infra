variable "aws_region" {
  type    = string
  default = "eu-central-1" # change to your region
}

variable "s3_cors_allowed_origins" {
  type    = list(string)
  default = ["*"] # change to your allowed origins
}

variable "montra_presigner_lambda_function_name" {
  type    = string
  default = "montra-presigner" # change to your desired Lambda function name
}