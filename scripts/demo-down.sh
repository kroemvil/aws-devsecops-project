#!/usr/bin/env bash
# Destroys the environment to stop charges.
# Usage: ./scripts/demo-down.sh [--purge-secret]
set -euo pipefail

export AWS_REGION=eu-north-1
export TF_DATA_DIR=/tmp/tfdata
export PATH="$PATH:$HOME/bin"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/envs/dev"
terraform destroy

if [ "${1:-}" = "--purge-secret" ]; then
  aws secretsmanager delete-secret --secret-id cloudops-dev/app-secret-key \
    --force-delete-without-recovery >/dev/null
  echo "Secret deleted."
else
  echo
  echo "Kept: state bucket and the Secrets Manager secret (about \$0.40/month)."
  echo "When the whole project is finished, run: ./scripts/demo-down.sh --purge-secret"
fi
