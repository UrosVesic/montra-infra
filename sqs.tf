resource "aws_sqs_queue" "montra_receipts_queue" {
  name                       = "montra-receipts-queue"
  visibility_timeout_seconds = 180 # >= 6 x Lambda timeout (30 s)
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.montra_receipts_dlq.arn
    maxReceiveCount     = 10 # tolerate repeated Bedrock throttling before the DLQ
  })
}

resource "aws_sqs_queue" "montra_receipts_dlq" {
  name                      = "montra-receipts-dlq"
  message_retention_seconds = 1209600 # 14 days
}

resource "aws_sqs_queue_redrive_allow_policy" "montra_receipts_dlq_redrive_allow_policy" {
  queue_url = aws_sqs_queue.montra_receipts_dlq.id
  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.montra_receipts_queue.arn]
  })
}


data "aws_iam_policy_document" "sqs_policy" {
  version = "2012-10-17"
  statement {
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.montra_receipts_queue.arn]
    principals {
      type        = "Service"
      identifiers = ["s3.amazonaws.com"]
    }

    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [aws_s3_bucket.this.arn]
    }
  }
}

resource "aws_sqs_queue_policy" "montra_receipts_queue_policy" {
  queue_url = aws_sqs_queue.montra_receipts_queue.id
  policy    = data.aws_iam_policy_document.sqs_policy.json
}
