locals {
  # Committed placeholder (lambda/placeholder-native): a bootstrap that fails every invocation.
  # The real native binary is deployed by the montra-api repo; Terraform ignores code changes.
  api_zip = "${path.module}/lambda/placeholder-native.zip"
}

resource "aws_cloudwatch_log_group" "api" {
  name              = "/aws/lambda/${var.montra_api_lambda_function_name}"
  retention_in_days = 7
}

resource "aws_iam_role" "api" {
  name               = "montra-api-lambda-role"
  assume_role_policy = data.aws_iam_policy_document.receipt_processor_assume.json # lambda.amazonaws.com
}

resource "aws_iam_role_policy_attachment" "api_basic" {
  role       = aws_iam_role.api.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

data "aws_iam_policy_document" "api" {
  statement {
    sid     = "ReadConfig"
    actions = ["ssm:GetParameter", "ssm:GetParametersByPath"]
    resources = [
      "arn:aws:ssm:${var.aws_region}:${var.account_id}:parameter/montra/api",
      "arn:aws:ssm:${var.aws_region}:${var.account_id}:parameter/montra/api/*",
    ]
  }

  # Presigned PUT/GET are signed with this role; HeadObject (confirm) is covered by GetObject
  statement {
    sid       = "Attachments"
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["${aws_s3_bucket.this.arn}/attachments/*"]
  }

  # GET /receipts/{id}/photo also serves the original scan the receipt was read from
  statement {
    sid       = "ReadScans"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.this.arn}/receipts/*"]
  }
}

resource "aws_iam_role_policy" "api" {
  name   = "montra-api"
  role   = aws_iam_role.api.name
  policy = data.aws_iam_policy_document.api.json
}

resource "aws_lambda_function" "api" {
  function_name    = var.montra_api_lambda_function_name
  role             = aws_iam_role.api.arn
  runtime          = "provided.al2023" # GraalVM native binary
  architectures    = ["arm64"]
  handler          = "bootstrap"
  filename         = local.api_zip
  source_code_hash = filebase64sha256(local.api_zip)
  memory_size      = 512
  timeout          = 15
  publish          = true

  environment {
    variables = {
      MONTRA_ATTACHMENTS_BUCKET = aws_s3_bucket.this.bucket
    }
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.api.name
  }

  lifecycle {
    ignore_changes = [filename, source_code_hash]
  }
}

resource "aws_lambda_alias" "api_live" {
  name             = "live"
  function_name    = aws_lambda_function.api.function_name
  function_version = aws_lambda_function.api.version

  lifecycle {
    ignore_changes = [function_version] # moved by montra-api/deploy.sh
  }
}

# --- routes on the shared HTTP API (aws_apigatewayv2_api.this, montra-gw.tf) ---

resource "aws_apigatewayv2_integration" "api" {
  api_id                 = aws_apigatewayv2_api.this.id
  integration_type       = "AWS_PROXY"
  payload_format_version = "2.0"
  integration_uri        = aws_lambda_alias.api_live.invoke_arn
}

locals {
  # never add /internal/* here: those routes are unauthenticated and only reachable by
  # direct Lambda invoke (EventBridge Scheduler, see FxRateRefreshController)
  api_routes = toset([
    "GET /expenses",
    "GET /profile",
    "PUT /profile",
    "GET /receipts/{id}",
    "PUT /receipts/{id}",
    "POST /receipts",
    "POST /receipts/{id}/attachment",
    "GET /receipts/{id}/photo",
  ])
}

resource "aws_apigatewayv2_route" "api" {
  for_each           = local.api_routes
  api_id             = aws_apigatewayv2_api.this.id
  route_key          = each.value
  target             = "integrations/${aws_apigatewayv2_integration.api.id}"
  authorizer_id      = aws_apigatewayv2_authorizer.this.id
  authorization_type = "JWT"
}

resource "aws_lambda_permission" "api_apigw" {
  statement_id  = "AllowExecutionFromAPIGateway"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.api.function_name
  principal     = "apigateway.amazonaws.com"
  qualifier     = aws_lambda_alias.api_live.name
  source_arn    = "${aws_apigatewayv2_api.this.execution_arn}/*/*"
}
