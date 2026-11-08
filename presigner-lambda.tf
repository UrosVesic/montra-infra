data "archive_file" "example" {
  type        = "zip"
  source_file = "${path.module}/lambda/index.js"
  output_path = "${path.module}/lambda/function.zip"
}

resource "aws_iam_role" "this" {
  name               = "montra-presigner-lambda-role"
  assume_role_policy = data.aws_iam_policy_document.this.json
}

data "aws_iam_policy_document" "this" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      identifiers = ["lambda.amazonaws.com"]
      type        = "Service"
    }
  }
}

data "aws_iam_policy_document" "presigner-s3" {
  statement {
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["${aws_s3_bucket.this.arn}/receipts/*"]
  }
}

resource "aws_iam_policy" "presigner-s3" {
  policy = data.aws_iam_policy_document.presigner-s3.json
}

resource "aws_iam_role_policy_attachment" "presigner-s3" {
  policy_arn = aws_iam_policy.presigner-s3.arn
  role       = aws_iam_role.this.name
}

resource "aws_iam_role_policy_attachment" "this" {
  role       = aws_iam_role.this.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_cloudwatch_log_group" "presigner_lambda" {
  name              = "/aws/lambda/${var.montra_presigner_lambda_function_name}"
  retention_in_days = 7
}

resource "aws_lambda_function" "presigner" {
  function_name    = var.montra_presigner_lambda_function_name
  role             = aws_iam_role.this.arn
  filename         = data.archive_file.example.output_path
  handler          = "index.handler"
  source_code_hash = data.archive_file.example.output_base64sha256
  memory_size      = 128
  publish          = true
  ephemeral_storage {
    size = 512
  }
  timeout = 30

  # Referencing the log group creates the dependency, so Terraform creates the group
  # (with retention) before the function can auto-create an unmanaged one.
  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.presigner_lambda.name
  }

  runtime = "nodejs24.x"
  environment {
    variables = {
      BUCKET_NAME = aws_s3_bucket.this.bucket
    }
  }
  lifecycle {
    ignore_changes = [filename, source_code_hash]
  }
}

resource "aws_lambda_alias" "presigner_live" {
  function_name    = aws_lambda_function.presigner.function_name
  function_version = aws_lambda_function.presigner.version
  name             = "live"
  lifecycle {
    ignore_changes = [function_version]
  }
}
