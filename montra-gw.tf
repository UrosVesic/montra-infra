resource "aws_apigatewayv2_api" "this" {
  name          = "montra-api" # shared by the presigner and montra-api Lambdas
  protocol_type = "HTTP"
  cors_configuration {
    allow_origins = var.api_cors_allowed_origins
    allow_methods = ["POST", "GET", "PUT"]
    allow_headers = ["Authorization", "Content-Type"]
    # browsers cache the preflight (Chrome caps at 2h); without it Chrome re-sends OPTIONS after 5s
    max_age = 3600
  }
}

resource "aws_apigatewayv2_authorizer" "this" {
  name             = "montra-presigner-authorizer"
  api_id           = aws_apigatewayv2_api.this.id
  authorizer_type  = "JWT"
  identity_sources = ["$request.header.Authorization"]
  jwt_configuration {
    audience = [var.cognito_app_client_id]
    issuer   = "https://cognito-idp.${var.aws_region}.amazonaws.com/${var.cognito_user_pool_id}"
  }
}

resource "aws_apigatewayv2_integration" "this" {
  api_id                 = aws_apigatewayv2_api.this.id
  integration_type       = "AWS_PROXY"
  payload_format_version = "2.0"

  connection_type = "INTERNET"
  integration_uri = aws_lambda_alias.presigner_live.invoke_arn
}

resource "aws_apigatewayv2_route" "montra-presigner-upload" {
  api_id             = aws_apigatewayv2_api.this.id
  route_key          = "POST /presign/upload"
  target             = "integrations/${aws_apigatewayv2_integration.this.id}"
  authorizer_id      = aws_apigatewayv2_authorizer.this.id
  authorization_type = "JWT"
}

resource "aws_apigatewayv2_route" "montra-presigner-download" {
  api_id             = aws_apigatewayv2_api.this.id
  route_key          = "GET /presign/{fileId}/download"
  target             = "integrations/${aws_apigatewayv2_integration.this.id}"
  authorizer_id      = aws_apigatewayv2_authorizer.this.id
  authorization_type = "JWT"
}

resource "aws_cloudwatch_log_group" "presigner_apigw_access" {
  name              = "/aws/apigateway/${aws_apigatewayv2_api.this.name}"
  retention_in_days = 7
}
resource "aws_api_gateway_account" "this" {
  cloudwatch_role_arn = aws_iam_role.cloudwatch.arn
  depends_on          = [aws_iam_role_policy_attachment.apigateway_logs]
}

resource "aws_iam_role" "cloudwatch" {
  name               = "api-gateway-cloudwatch-logs-role"
  assume_role_policy = data.aws_iam_policy_document.assume_role_policy.json
}

resource "aws_iam_role_policy_attachment" "apigateway_logs" {
  role       = aws_iam_role.cloudwatch.name
  policy_arn = data.aws_iam_policy.apigateway_logs.arn
}

data "aws_iam_policy_document" "assume_role_policy" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      identifiers = ["apigateway.amazonaws.com"]
      type        = "Service"
    }
  }
}

data "aws_iam_policy" "apigateway_logs" {
  name = "AmazonAPIGatewayPushToCloudWatchLogs"
}

resource "aws_apigatewayv2_stage" "live" {
  api_id      = aws_apigatewayv2_api.this.id
  name        = "$default"
  auto_deploy = true
  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.presigner_apigw_access.arn
    format = jsonencode({
      requestId               = "$context.requestId"
      sourceIp                = "$context.identity.sourceIp"
      httpMethod              = "$context.httpMethod"
      routeKey                = "$context.routeKey"
      status                  = "$context.status"
      errorMessage            = "$context.error.message"
      integrationErrorMessage = "$context.integrationErrorMessage"
      authorizerError         = "$context.authorizer.error"
    })
  }
  default_route_settings {
    throttling_burst_limit = 10
    throttling_rate_limit  = 5
  }
  depends_on = [aws_api_gateway_account.this]
}


resource "aws_lambda_permission" "apigw" {
  statement_id  = "AllowExecutionFromAPIGateway"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.presigner.function_name
  principal     = "apigateway.amazonaws.com"
  qualifier     = aws_lambda_alias.presigner_live.name
  source_arn    = "${aws_apigatewayv2_api.this.execution_arn}/*/*"
}
