#!/usr/bin/env bash
# Integration tests for Feature 004 User Story 2 (T013):
# Programmatic REST API for Infrastructure Automation (Ansible, Terraform, CI/CD)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
SERVER_PID=""
cleanup() {
  if [[ -n "${SERVER_PID}" ]]; then
    kill "${SERVER_PID}" >/dev/null 2>&1 || true
    wait "${SERVER_PID}" >/dev/null 2>&1 || true
  fi
  teardown_test_workspace
}
trap cleanup EXIT

# 1. Initialize Root CA and Intermediate CA
"${HOMECA_BIN}" --non-interactive root init --cn "Automation Root CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-infra" --cn "Automation Infra CA" --no-encrypt

PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
API_TOKEN="ansible-terraform-token"
"${HOMECA_BIN}" serve --host 127.0.0.1 --port "${PORT}" --api-token "${API_TOKEN}" >"${TEST_TMPDIR}/server.log" 2>&1 &
SERVER_PID=$!

for _ in $(seq 1 30); do
  if curl -s "http://127.0.0.1:${PORT}/api/v1/health" >/dev/null 2>&1; then
    break
  fi
  sleep 0.1
done
BASE_URL="http://127.0.0.1:${PORT}"

# 2. Ansible / Terraform initial certificate ensure request -> 201 Created ("action": "created")
resp1="$(curl -s -X POST "${BASE_URL}/api/v1/certs" \
  -H "Authorization: Bearer ${API_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "ca": "int-infra",
    "name": "consul.home.arpa",
    "cn": "consul.home.arpa",
    "san": "DNS:consul.home.arpa,IP:10.10.0.15",
    "profile": "both",
    "days": 20,
    "ensure": true,
    "renew_within_days": 5
  }')"

action1="$(echo "${resp1}" | jq -r '.action')"
serial1="$(echo "${resp1}" | jq -r '.certificate.serial')"
cert_pem1="$(echo "${resp1}" | jq -r '.artifacts.cert_pem')"
fc_pem1="$(echo "${resp1}" | jq -r '.artifacts.fullchain_pem')"
fcr_pem1="$(echo "${resp1}" | jq -r '.artifacts.fullchain_root_pem')"
key_pem1="$(echo "${resp1}" | jq -r '.artifacts.key_pem')"

assert_eq "created" "${action1}" "First POST /api/v1/certs with ensure=true returns action=created"
assert_contains "${cert_pem1}" "-----BEGIN CERTIFICATE-----" "Inline artifacts.cert_pem contains leaf certificate"
assert_contains "${fc_pem1}" "-----BEGIN CERTIFICATE-----" "Inline artifacts.fullchain_pem contains chain"
assert_contains "${fcr_pem1}" "-----BEGIN CERTIFICATE-----" "Inline artifacts.fullchain_root_pem contains root-included chain"
assert_contains "${key_pem1}" "-----BEGIN PRIVATE KEY-----" "Inline artifacts.key_pem contains private key"

# 3. Second identical Ansible / Terraform ensure request (cert has 20 days left, renew_within_days=5) -> 200 OK ("action": "existing")
resp2="$(curl -s -X POST "${BASE_URL}/api/v1/certs" \
  -H "Authorization: Bearer ${API_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "ca": "int-infra",
    "name": "consul.home.arpa",
    "cn": "consul.home.arpa",
    "san": "DNS:consul.home.arpa,IP:10.10.0.15",
    "profile": "both",
    "days": 20,
    "ensure": true,
    "renew_within_days": 5
  }')"

action2="$(echo "${resp2}" | jq -r '.action')"
serial2="$(echo "${resp2}" | jq -r '.certificate.serial')"
assert_eq "existing" "${action2}" "Repeat POST /api/v1/certs with ensure=true returns action=existing without re-issuing"
assert_eq "${serial1}" "${serial2}" "Existing certificate serial is preserved on idempotent call"

# 4. Third ensure request with renew_within_days=30 (cert has 20 days left <= 30) -> auto-renews ("action": "renewed")
resp3="$(curl -s -X POST "${BASE_URL}/api/v1/certs" \
  -H "Authorization: Bearer ${API_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "ca": "int-infra",
    "name": "consul.home.arpa",
    "cn": "consul.home.arpa",
    "san": "DNS:consul.home.arpa,IP:10.10.0.15",
    "profile": "both",
    "days": 397,
    "ensure": true,
    "renew_within_days": 30
  }')"

action3="$(echo "${resp3}" | jq -r '.action')"
serial3="$(echo "${resp3}" | jq -r '.certificate.serial')"
assert_eq "renewed" "${action3}" "POST /api/v1/certs with renew_within_days=30 auto-renews 20-day certificate"
if [[ "${serial3}" != "${serial1}" ]]; then
  pass "Auto-renewed certificate received a new serial (${serial1} -> ${serial3})"
else
  fail "Auto-renewed certificate received a new serial" "serial remained ${serial3}"
fi

# 5. Query /api/v1/cas, /api/v1/certs, and /api/v1/renew/status
cas_count="$(curl -s "${BASE_URL}/api/v1/cas" | jq 'length')"
assert_eq "2" "${cas_count}" "GET /api/v1/cas returns Root CA + int-infra (2 CAs)"

certs_count="$(curl -s "${BASE_URL}/api/v1/certs?ca=int-infra" | jq 'length')"
assert_eq "2" "${certs_count}" "GET /api/v1/certs returns original + renewed certificate records"

# 6. Revoke certificate via POST /api/v1/certs/int-infra/consul.home.arpa/revoke
revoke_resp="$(curl -s -X POST "${BASE_URL}/api/v1/certs/int-infra/consul.home.arpa/revoke" \
  -H "Authorization: Bearer ${API_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{"reason":"cessationOfOperation"}')"
assert_eq "Revoked" "$(echo "${revoke_resp}" | jq -r '.status')" "POST /api/v1/certs/<ca>/<name>/revoke marks certificate as Revoked"

finish_tests
