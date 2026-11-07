terraform {
  backend "s3" {
    bucket       = "montra-tfstate-288761758415"
    key          = "prod/terraform.tfstate"
    region       = "eu-central-1"
    use_lockfile = true
    encrypt      = true
  }
}