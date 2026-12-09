# AWS Cloud Operations Project

Resilient, monitored web app on AWS, built with Terraform.

## Layout
```
bootstrap/      one-time: S3 bucket for remote Terraform state
modules/vpc/    reusable VPC (public/private subnets, IGW, NAT, flow logs)
envs/dev/       dev environment composing the modules
```

## Usage
```bash
# 1. One-time: create the state bucket (local state)
cd bootstrap && terraform init && terraform apply

# 2. Put the bucket name into envs/dev/backend.tf, then:
cd ../envs/dev
terraform init
terraform plan
terraform apply

# Clean up to avoid charges (NAT gateway costs ~$0.045/hr)
terraform destroy
```

## Design decisions
- 2 AZs for high availability; public subnets for ALB/NAT, private for app and DB.
- Single NAT gateway in dev to save cost; set `single_nat_gateway = false` for per-AZ NAT in prod.
- VPC flow logs to CloudWatch for network visibility.
- Remote state in S3 with versioning, encryption, and native lockfile.
