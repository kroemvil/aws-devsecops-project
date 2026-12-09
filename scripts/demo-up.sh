#!/usr/bin/env bash
# Rebuild the whole demo environment after a terraform destroy.
# Usage: ./scripts/demo-up.sh [image-tag]     (default tag: v1)
set -euo pipefail

export AWS_REGION=eu-north-1
export TF_DATA_DIR=/tmp/tfdata
mkdir -p "$TF_DATA_DIR"
export PATH="$PATH:$HOME/bin"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAG="${1:-v1}"
SECRET_NAME="cloudops-dev/app-secret-key"

echo "==> Checking tools and login"
command -v terraform >/dev/null || { echo "terraform not found"; exit 1; }
docker info >/dev/null 2>&1 || { echo "Docker is not available in this session"; exit 1; }
aws sts get-caller-identity --query Account --output text >/dev/null

echo "==> Ensuring the app secret exists"
if ! aws secretsmanager describe-secret --secret-id "$SECRET_NAME" >/dev/null 2>&1; then
  aws secretsmanager create-secret --name "$SECRET_NAME" \
    --secret-string "$(openssl rand -hex 32)" >/dev/null
  echo "    created $SECRET_NAME"
else
  echo "    already exists"
fi

cd "$ROOT/envs/dev"

echo "==> Creating the ECR repository"
terraform init -input=false
terraform apply -target=module.ecr -auto-approve -input=false

REPO="$(terraform output -raw ecr_repository_url)"
REPO_NAME="${REPO#*/}"

echo "==> Building the image"
docker build -t "cloudops-app:$TAG" "$ROOT/app"

if aws ecr describe-images --repository-name "$REPO_NAME" \
     --image-ids imageTag="$TAG" >/dev/null 2>&1; then
  echo "==> $TAG is already in ECR, skipping push"
else
  echo "==> Pushing the image to ECR"
  aws ecr get-login-password | docker login --username AWS --password-stdin "${REPO%%/*}"
  docker tag "cloudops-app:$TAG" "$REPO:$TAG"
  docker push "$REPO:$TAG"
fi

echo "==> Deploying the full environment (read the plan, then type yes)"
terraform apply -var "app_version=$TAG"

URL="$(terraform output -raw app_url)"
echo "==> Waiting for the app to become healthy at $URL"
for _ in $(seq 1 40); do
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$URL/health" || true)"
  if [ "$code" = "200" ]; then
    echo "    healthy"
    echo
    echo "App URL: $URL"
    echo "Run the security checks with: ./scripts/demo-test.sh"
    exit 0
  fi
  sleep 10
done
echo "App not healthy after about 7 minutes."
echo "Check ECS -> service -> Events, and CloudWatch -> /ecs/cloudops-dev."
exit 1
