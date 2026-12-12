# Hourly refresh of exchange rates (montra-api FxRateRefreshService). EventBridge Scheduler invokes
# the montra-api Lambda directly with a synthetic HTTP API v2 event; the route is deliberately NOT
# on API Gateway (it is unauthenticated, see the comment on local.api_routes).

data "aws_iam_policy_document" "fx_refresh_scheduler_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["scheduler.amazonaws.com"]
    }
    # confused deputy protection: only schedules in this account
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [var.account_id]
    }
  }
}

resource "aws_iam_role" "fx_refresh_scheduler" {
  name               = "montra-fx-refresh-scheduler"
  assume_role_policy = data.aws_iam_policy_document.fx_refresh_scheduler_assume.json
}

data "aws_iam_policy_document" "fx_refresh_scheduler" {
  statement {
    actions   = ["lambda:InvokeFunction"]
    resources = [aws_lambda_alias.api_live.arn]
  }
}

resource "aws_iam_role_policy" "fx_refresh_scheduler" {
  name   = "invoke-montra-api"
  role   = aws_iam_role.fx_refresh_scheduler.name
  policy = data.aws_iam_policy_document.fx_refresh_scheduler.json
}

resource "aws_scheduler_schedule" "fx_refresh" {
  name                = "montra-fx-rates-refresh"
  schedule_expression = "rate(1 hour)"

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = aws_lambda_alias.api_live.arn
    role_arn = aws_iam_role.fx_refresh_scheduler.arn

    # minimal HTTP API v2 event; no apiId, so FxRateRefreshController accepts it
    input = jsonencode({
      version         = "2.0"
      routeKey        = "POST /internal/fx-rates/refresh"
      rawPath         = "/internal/fx-rates/refresh"
      rawQueryString  = ""
      headers         = { "content-type" = "application/json" }
      isBase64Encoded = false
      requestContext = {
        http = {
          method   = "POST"
          path     = "/internal/fx-rates/refresh"
          protocol = "HTTP/1.1"
          sourceIp = "127.0.0.1"
        }
      }
    })

    retry_policy {
      maximum_retry_attempts = 0 # the next hourly run retries anyway
    }
  }
}
