locals {
  # Committed placeholder (lambda/placeholder-java), used only when the function is
  # created. The real jar is deployed by the montra-receipt-processor repo; Terraform
  # ignores code changes afterwards.
  receipt_processor_jar = "${path.module}/lambda/placeholder.jar"
}

resource "aws_cloudwatch_log_group" "receipt_processor" {
  name              = "/aws/lambda/${var.montra_receipt_processor_lambda_function_name}"
  retention_in_days = 7
}

data "aws_iam_policy_document" "receipt_processor_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "receipt_processor" {
  name               = "montra-receipt-processor-lambda-role"
  assume_role_policy = data.aws_iam_policy_document.receipt_processor_assume.json
}

resource "aws_iam_role_policy_attachment" "receipt_processor_basic" {
  role       = aws_iam_role.receipt_processor.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

data "aws_iam_policy_document" "receipt_processor_sqs" {
  statement {
    actions = [
      "sqs:ReceiveMessage",
      "sqs:DeleteMessage",
      "sqs:GetQueueAttributes",
    ]
    resources = [aws_sqs_queue.montra_receipts_queue.arn]
  }
}

resource "aws_iam_policy" "receipt_processor_sqs" {
  name   = "montra-receipt-processor-sqs"
  policy = data.aws_iam_policy_document.receipt_processor_sqs.json
}

resource "aws_iam_role_policy_attachment" "receipt_processor_sqs" {
  role       = aws_iam_role.receipt_processor.name
  policy_arn = aws_iam_policy.receipt_processor_sqs.arn
}

resource "aws_iam_role_policy" "receipt_processor_ssm_parameter_store" {
  name = "montra-receipt-processor-ssm-parameter-store"
  role = aws_iam_role.receipt_processor.name
  policy = jsonencode({
    Statement = [
      {
        Action = ["ssm:GetParameter", "ssm:GetParametersByPath"]
        Effect = "Allow"
        Resource = [
          "arn:aws:ssm:${var.aws_region}:${var.account_id}:parameter/montra/receipt-processor/*",
          "arn:aws:ssm:${var.aws_region}:${var.account_id}:parameter/montra/receipt-processor"
        ]
      }
    ]
  })
}

# Reads the uploaded image, OCRs it (Rekognition) and extracts fields with Bedrock
data "aws_iam_policy_document" "receipt_processor_processing" {
  statement {
    sid       = "ReadReceiptImages"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.this.arn}/receipts/*"]
  }

  statement {
    sid       = "DetectText"
    actions   = ["rekognition:DetectText"]
    resources = ["*"] # DetectText has no resource-level permissions
  }

  statement {
    sid     = "InvokeHaiku"
    actions = ["bedrock:InvokeModel"] # Converse is authorized as InvokeModel
    resources = [
      # cross-region (eu.*) inference profile + the foundation model in every region it routes to
      "arn:aws:bedrock:${var.aws_region}:${var.account_id}:inference-profile/eu.anthropic.claude-haiku-4-5-20251001-v1:0",
      "arn:aws:bedrock:*::foundation-model/anthropic.claude-haiku-4-5-20251001-v1:0",
    ]
  }
}

resource "aws_iam_role_policy" "receipt_processor_processing" {
  name   = "montra-receipt-processor-processing"
  role   = aws_iam_role.receipt_processor.name
  policy = data.aws_iam_policy_document.receipt_processor_processing.json
}

resource "aws_lambda_function" "receipt_processor" {
  function_name    = var.montra_receipt_processor_lambda_function_name
  role             = aws_iam_role.receipt_processor.arn
  runtime          = "java25"
  architectures    = ["arm64"]
  handler          = "org.springframework.cloud.function.adapter.aws.FunctionInvoker::handleRequest"
  filename         = local.receipt_processor_jar
  source_code_hash = filebase64sha256(local.receipt_processor_jar)
  memory_size      = 1536
  timeout          = 30 # p95 ~6 s; Bedrock calls incl. retries capped at 22 s
  publish          = true

  # SnapStart snapshots initialized published versions -> invoke via the alias
  snap_start {
    apply_on = "PublishedVersions"
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.receipt_processor.name
  }

  lifecycle {
    ignore_changes = [filename, source_code_hash]
  }
}

resource "aws_lambda_alias" "receipt_processor_live" {
  name             = "live"
  function_name    = aws_lambda_function.receipt_processor.function_name
  function_version = aws_lambda_function.receipt_processor.version

  lifecycle {
    ignore_changes = [function_version]
  }
}

resource "aws_lambda_event_source_mapping" "receipt_processor" {
  event_source_arn                   = aws_sqs_queue.montra_receipts_queue.arn
  function_name                      = aws_lambda_alias.receipt_processor_live.arn
  batch_size                         = 1
  maximum_batching_window_in_seconds = 2
  function_response_types            = ["ReportBatchItemFailures"]

  scaling_config {
    maximum_concurrency = 3 # keep under the Bedrock Haiku quota; raise once the quota is increased
  }
  depends_on = [aws_lambda_alias.receipt_processor_live]
}

