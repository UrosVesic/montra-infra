# montra-infra

Terraform for **Montra**, a personal expense tracker: upload or scan receipts, extract the expenses (OCR + LLM, or the Serbian fiscal QR code), categorize them, store them in Postgres and show them in a React frontend.

This repo owns all AWS infrastructure. Application code lives in separate repos that deploy into the resources created here.

![Montra architecture](docs/architecture.png)

## Repositories

| Repo | What it is | How it deploys |
|---|---|---|
| `montra-infra` (this) | Terraform: every AWS resource, IAM, routes | `terraform apply` (S3 remote state) |
| `montra-frontend` | Vite + React 19 SPA, Cognito OIDC (`react-oidc-context`) | Build synced to `montra-frontend-<account>` bucket, CloudFront invalidation |
| `montra-api` | Spring Boot + Kotlin web API, GraalVM native image | `build-native.sh` (Docker, arm64), `deploy.sh` via the artifacts bucket |
| `montra-receipt-processor` | Spring Cloud Function + Kotlin SQS consumer; also owns the Flyway migrations | jar via the artifacts bucket |

Terraform creates every Lambda from a committed placeholder (`lambda/`) and sets `ignore_changes = [filename, source_code_hash]`. The code repos then ship real builds with `update-function-code` and move the `live` alias. Terraform never overwrites deployed code. Every integration (API Gateway, SQS, Scheduler) targets the `live` alias, not `$LATEST`.

## Components

### Frontend
- **S3 `montra-frontend-<account>`** (private, SSE-S3) behind **CloudFront** with Origin Access Control. 403/404 are rewritten to `/index.html` for SPA routing. Default certificate, `PriceClass_100`.
- **Cognito user pool** `eu-central-1_tYEzhz734`, app client `35kq5tpku3bkv6l9rkg05v2dde`. It is **reused, not managed** by Terraform (only referenced via variables).

### API: `aws_apigatewayv2_api.this` (HTTP API `montra-api`)
- One shared HTTP API with a **JWT authorizer** (Cognito issuer + app client audience) on every route.
- CORS origins come from `var.api_cors_allowed_origins` (localhost:5173 and the CloudFront domain). Preflight is cached for 1 h.
- `$default` stage, auto-deploy, JSON access logs to CloudWatch, throttling 5 rps / burst 10.

| Route | Target |
|---|---|
| `POST /presign/upload`, `GET /presign/{fileId}/download` | `montra-presigner` (target: `montra-api`) |
| `GET /expenses`, `GET/PUT /profile`, `POST /receipts`, `GET/PUT /receipts/{id}`, `POST /receipts/{id}/attachment`, `GET /receipts/{id}/photo` | `montra-api` |

`/internal/*` routes are intentionally **not** on API Gateway. They are unauthenticated and reachable only by direct Lambda invoke.

### Lambdas (all arm64, log groups with 7-day retention)

| Function | Runtime | Role permissions |
|---|---|---|
| `montra-presigner` (to be merged into `montra-api`) | Node.js 24, 128 MB | `s3:GetObject`/`PutObject` on `receipts/*` |
| `montra-api` | `provided.al2023` (GraalVM native), 512 MB, 15 s | `s3:GetObject`/`PutObject` on `attachments/*`, `s3:GetObject` on `receipts/*`, SSM `/montra/api/*` |
| `montra-receipt-processor` | `java25` + **SnapStart**, 1536 MB, 30 s | SQS consume, `s3:GetObject` on `receipts/*`, `rekognition:DetectText`, `bedrock:InvokeModel` (Haiku 4.5 via the `eu.*` inference profile), SSM `/montra/receipt-processor/*` |

### Receipt storage and processing queue
- **S3 `montra-receipts-<account>`**: private, SSE-S3, TLS-only bucket policy, CORS for browser PUT/GET. Prefixes:
  - `receipts/<userId>/<uuid>`: scans uploaded for OCR
  - `attachments/<userId>/<receiptId>/<uuid>.<ext>`: photos attached to existing receipts
- `s3:ObjectCreated:*` notification goes to **SQS `montra-receipts-queue`** (queue policy allows only this bucket). Visibility timeout 180 s (at least 6× the Lambda timeout).
- Redrive to **`montra-receipts-dlq`** after 10 receives (this tolerates Bedrock throttling). The DLQ keeps messages for 14 days.
- The event source mapping uses `batch_size = 1`, `ReportBatchItemFailures` and **max concurrency 3**, which keeps it under the Bedrock Haiku quota.

### Scheduled jobs
- **EventBridge Scheduler `montra-fx-rates-refresh`** runs `rate(5 minutes)`. It invokes the `montra-api:live` alias directly with a synthetic HTTP API v2 event for `POST /internal/fx-rates/refresh`. Its role may only `lambda:InvokeFunction` on that alias, and the trust policy has a `aws:SourceAccount` condition. There are no retries, because the next run retries anyway.

### Outside AWS
- **Supabase Postgres** (schema `montra`). Lambdas connect over the internet, so there is no VPC. Runtime traffic goes through the transaction pooler (port 6543, `prepareThreshold=0`) and Flyway through the session pooler (5432). The password is in SSM.
- **SUF** (`suf.purs.gov.rs`, the Serbian fiscal receipt service), called server-side by `montra-api` for QR receipts, because browser CORS is blocked.
- **ExchangeRate-API** (free plan), used for daily FX rates. The key is in SSM `/montra/api/exchangerate-api-key`.

### Supporting
- **S3 `montra-artifacts-<account>`**: Lambda build artifacts (the processor jar is over the 50 MB direct-upload limit). Objects expire after 30 days.
- **S3 `montra-tfstate-288761758415`**: Terraform remote state (`prod/terraform.tfstate`, native S3 lockfile, encrypted). It was created outside this config.
- **API Gateway account settings** with a CloudWatch Logs role for access logging.

## Request flows

**1. Photo receipt (OCR + LLM)**
1. The SPA calls `POST /presign/upload` with the Cognito ID token. The presign endpoint (today `montra-presigner`, target `montra-api`) returns a presigned PUT for `receipts/<userId>/<uuid>`, carrying the browser time zone as `tz` metadata.
2. The browser PUTs the image straight to S3.
3. S3 sends `ObjectCreated` to SQS, which invokes `montra-receipt-processor`.
4. The processor reads the image, runs Rekognition `DetectText`, extracts structured fields with Bedrock Claude Haiku 4.5 (Converse structured output) and saves the receipt to Postgres.

**2. Fiscal QR receipt**
1. The SPA scans the QR and calls `POST /receipts { verificationUrl }`.
2. `montra-api` checks the host against an allow-list, fetches the SUF data, categorizes it and saves it with dedupe on user + invoice number.

**3. Optional photo attachment**
1. `POST /receipts/{id}/attachment` returns a presigned PUT under `attachments/`.
2. The browser uploads the photo, then confirms it with `POST /receipts/{id}/attachment/confirm`.
3. `GET /receipts/{id}/photo` returns a presigned GET.

**4. Reading data**
- `GET /expenses?month=YYYY-MM` returns the month's receipts, converted at read time into the user's display currency using stored FX rates.
- Every query is scoped by the JWT `sub`.

**5. FX refresh**
- Every 5 minutes, Scheduler invokes `montra-api` directly.
- If today's rates are missing, `montra-api` makes one ExchangeRate-API call and stores the cross rates in `montra.fx_rates`.

## Conventions
- **Region** `eu-central-1`, single **prod** environment, account `288761758415`.
- **Default tags** `Project=montra`, `ManagedBy=terraform` on every resource.
- **Secrets** live in SSM Parameter Store under `/montra/<component>/*`. Each Lambda role can read only its own path.
- **CI/CD**: GitHub Actions authenticates to AWS with an **OIDC role** (no long-lived keys). Each repo has its own workflow.

## Files

| File | Contents |
|---|---|
| `backend.tf`, `providers.tf`, `version.tf` | S3 backend, AWS provider (`~> 6.72`) with default tags, Terraform `~> 1.17` |
| `variables.tf`, `outputs.tf` | Region/account, Cognito IDs, CORS origins, function names; API/frontend URLs, bucket names, distribution ID |
| `frontend.tf` | Frontend bucket, OAC, CloudFront distribution |
| `montra-gw.tf` | HTTP API, JWT authorizer, presigner routes, stage + access logs |
| `presigner-lambda.tf` | Presigner Lambda, role, alias (goes away once the presign endpoints move to `montra-api`) |
| `api-lambda.tf` | montra-api Lambda, role, alias, its API routes |
| `receipt-processor-lambda.tf` | Processor Lambda (SnapStart), role, SQS event source mapping |
| `s3.tf`, `sqs.tf` | Receipts bucket (policy, CORS, notification); queue, DLQ, queue policy |
| `fx-rates-schedule.tf` | EventBridge Scheduler for the FX refresh (every 5 minutes) |
| `artifacts.tf` | Build artifacts bucket |
| `lambda/` | Placeholder code used only when a function is first created |

## Usage

```sh
terraform init
terraform plan
terraform apply
terraform output   # api_invoke_url, frontend_url, frontend_bucket, frontend_distribution_id, artifacts_bucket
```
