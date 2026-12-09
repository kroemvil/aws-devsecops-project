terraform {
  backend "s3" {
    bucket       = "kostis-cloudops-tfstate-2026"
    key          = "dev/terraform.tfstate"
    region       = "eu-north-1"
    encrypt      = true
    use_lockfile = true # native S3 locking (Terraform >= 1.10), no DynamoDB needed
  }
}
