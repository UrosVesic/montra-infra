# Build artifacts (Lambda jars) deployed via S3 — the processor jar exceeds the 50 MB direct-upload limit
resource "aws_s3_bucket" "artifacts" {
  bucket = "montra-artifacts-${var.account_id}"
}

resource "aws_s3_bucket_public_access_block" "artifacts" {
  bucket                  = aws_s3_bucket.artifacts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# every deploy uploads a new jar; drop old ones after 30 days
resource "aws_s3_bucket_lifecycle_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id

  rule {
    id     = "expire-old-builds"
    status = "Enabled"
    filter {}

    expiration {
      days = 30
    }
  }
}
