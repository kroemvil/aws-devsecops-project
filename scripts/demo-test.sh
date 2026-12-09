#!/usr/bin/env bash
# Runs the application security checks against the live app.
# Usage: ./scripts/demo-test.sh [url]     (default: terraform output app_url)
set -uo pipefail

export AWS_REGION=eu-north-1
export TF_DATA_DIR=/tmp/tfdata
export PATH="$PATH:$HOME/bin"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
URL="${1:-$(cd "$ROOT/envs/dev" && terraform output -raw app_url)}"
H='Content-Type: application/json'
JAR="$(mktemp)"
trap 'rm -f "$JAR"' EXIT

USER_NAME="demo_$RANDOM"
PASS="correct-horse-battery"
passed=0
failed=0

check() { # name expected actual
  if [ "$2" = "$3" ]; then
    echo "  PASS  $1  (got $3)"
    passed=$((passed + 1))
  else
    echo "  FAIL  $1  (expected $2, got $3)"
    failed=$((failed + 1))
  fi
}

status() { curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$@"; }

echo "Testing $URL"
echo
echo "Functionality"
check "health endpoint"            200 "$(status "$URL/health")"
check "register new user"          201 "$(status -X POST "$URL/register" -H "$H" -d "{\"username\":\"$USER_NAME\",\"password\":\"$PASS\"}")"
check "duplicate username refused" 409 "$(status -X POST "$URL/register" -H "$H" -d "{\"username\":\"$USER_NAME\",\"password\":\"$PASS\"}")"
check "login"                      200 "$(status -c "$JAR" -X POST "$URL/login" -H "$H" -d "{\"username\":\"$USER_NAME\",\"password\":\"$PASS\"}")"
check "add a note (logged in)"     201 "$(status -b "$JAR" -X POST "$URL/notes" -H "$H" -d '{"body":"demo note"}')"
if curl -s -b "$JAR" --max-time 10 "$URL/notes" | grep -q "demo note"; then found=yes; else found=no; fi
check "note is listed"             yes "$found"

echo
echo "Security checks"
check "wrong password rejected"        401 "$(status -X POST "$URL/login" -H "$H" -d "{\"username\":\"$USER_NAME\",\"password\":\"wrong-password-123\"}")"
check "notes need authentication"      401 "$(status "$URL/notes")"
check "SQL injection at login"         401 "$(status -X POST "$URL/login" -H "$H" -d '{"username":"admin\u0027 OR \u00271\u0027=\u00271","password":"x"}')"
check "SQL injection at registration"  400 "$(status -X POST "$URL/register" -H "$H" -d '{"username":"a\u0027; DROP TABLE users;--","password":"correct-horse-battery"}')"
check "weak password rejected"         400 "$(status -X POST "$URL/register" -H "$H" -d '{"username":"someone","password":"short"}')"
check "oversized body rejected"        413 "$(printf '{"body":"%s"}' "$(head -c 20000 /dev/zero | tr '\0' 'a')" | status -X POST "$URL/register" -H "$H" --data-binary @-)"

headers="$(curl -s -D - -o /dev/null --max-time 10 "$URL/health")"
for h in x-content-type-options x-frame-options content-security-policy; do
  if echo "$headers" | grep -qi "^$h:"; then present=yes; else present=no; fi
  check "header $h" yes "$present"
done

echo
echo "Result: $passed passed, $failed failed"
[ "$failed" -eq 0 ]
