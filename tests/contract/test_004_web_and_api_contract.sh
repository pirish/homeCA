#!/usr/bin/env bash
# CLI and HTTP/REST API Contract tests for Feature 004:
# - T007: homeca serve argument validation & Web Dashboard contract
# - T012: REST API contract (/api/v1/*, 401 auth enforcement, 409 offline Root CA)
# - T015: Mobile onboarding (/enroll, /enroll/ios.mobileconfig, /enroll/android/*.crt, /enroll/qr.svg)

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

# 1. CLI argument validation for `homeca serve` (T007)
set +e
"${HOMECA_BIN}" --non-interactive serve --port "invalid" >/dev/null 2>&1
rc=$?
set -e
assert_eq 2 "${rc}" "homeca serve with non-numeric --port fails with exit code 2"

set +e
"${HOMECA_BIN}" --non-interactive serve --port 70000 >/dev/null 2>&1
rc=$?
set -e
assert_eq 2 "${rc}" "homeca serve with out-of-range --port fails with exit code 2"

set +e
"${HOMECA_BIN}" --non-interactive serve --unknown-flag >/dev/null 2>&1
rc=$?
set -e
assert_eq 2 "${rc}" "homeca serve with unknown flag fails with exit code 2"

# 2. Start server on an uninitialized workspace with API token protection enabled
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
API_TOKEN="contract-secret-token"
"${HOMECA_BIN}" serve --host 127.0.0.1 --port "${PORT}" --api-token "${API_TOKEN}" >"${TEST_TMPDIR}/server.log" 2>&1 &
SERVER_PID=$!

# Wait for server readiness
for _ in $(seq 1 30); do
  if curl -s "http://127.0.0.1:${PORT}/api/v1/health" >/dev/null 2>&1; then
    break
  fi
  sleep 0.1
done

BASE_URL="http://127.0.0.1:${PORT}"

# 3. Verify /api/v1/health reports uninitialized workspace initially
health_json="$(curl -s "${BASE_URL}/api/v1/health")"
assert_eq "false" "$(echo "${health_json}" | jq -r '.initialized')" "/api/v1/health reports initialized=false on empty workspace"

# 4. Verify unauthenticated POST /api/v1/root/init is rejected with 401 when HOMECA_API_TOKEN is set (T012)
status_code="$(curl -s -o /dev/null -w "%{http_code}" -X POST "${BASE_URL}/api/v1/root/init" -H "Content-Type: application/json" -d '{"cn":"Contract Root CA"}')"
assert_eq "401" "${status_code}" "Unauthenticated POST /api/v1/root/init returns 401 Unauthorized"

# 5. Authenticated POST /api/v1/root/init initializes Root CA and returns 201
status_code="$(curl -s -o "${TEST_TMPDIR}/root_init.json" -w "%{http_code}" -X POST "${BASE_URL}/api/v1/root/init" \
  -H "Authorization: Bearer ${API_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{"cn":"Contract Root CA","org":"HomeCA Test","country":"US"}')"
assert_eq "201" "${status_code}" "Authenticated POST /api/v1/root/init returns 201 Created"

health_json="$(curl -s "${BASE_URL}/api/v1/health")"
assert_eq "true" "$(echo "${health_json}" | jq -r '.initialized')" "/api/v1/health reports initialized=true after root init"

# 6. Create an active Intermediate CA via authenticated POST /api/v1/intermediates
status_code="$(curl -s -o "${TEST_TMPDIR}/int_init.json" -w "%{http_code}" -X POST "${BASE_URL}/api/v1/intermediates" \
  -H "X-API-Key: ${API_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{"name":"int-contract","cn":"Contract Int CA"}')"
assert_eq "201" "${status_code}" "Authenticated POST /api/v1/intermediates returns 201 Created"

# 7. Unauthenticated POST /api/v1/certs returns 401
status_code="$(curl -s -o /dev/null -w "%{http_code}" -X POST "${BASE_URL}/api/v1/certs" \
  -H "Content-Type: application/json" \
  -d '{"ca":"int-contract","name":"app.home.arpa","cn":"app.home.arpa"}')"
assert_eq "401" "${status_code}" "Unauthenticated POST /api/v1/certs returns 401 Unauthorized"

# 8. Issue cert via authenticated POST /api/v1/certs, then verify private key download requires auth while public cert download does not
status_code="$(curl -s -o "${TEST_TMPDIR}/cert_create.json" -w "%{http_code}" -X POST "${BASE_URL}/api/v1/certs" \
  -H "Authorization: Bearer ${API_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{"ca":"int-contract","name":"app.home.arpa","cn":"app.home.arpa","san":"DNS:app.home.arpa"}')"
assert_eq "201" "${status_code}" "Authenticated POST /api/v1/certs returns 201 Created"

pub_code="$(curl -s -o /dev/null -w "%{http_code}" "${BASE_URL}/api/v1/certs/int-contract/app.home.arpa/download?artifact=fullchain")"
assert_eq "200" "${pub_code}" "Public fullchain download is allowed without auth"

key_unauth_code="$(curl -s -o /dev/null -w "%{http_code}" "${BASE_URL}/api/v1/certs/int-contract/app.home.arpa/download?artifact=key")"
assert_eq "401" "${key_unauth_code}" "Private key download without auth returns 401 Unauthorized"

key_auth_code="$(curl -s -o /dev/null -w "%{http_code}" -H "Authorization: Bearer ${API_TOKEN}" "${BASE_URL}/api/v1/certs/int-contract/app.home.arpa/download?artifact=key")"
assert_eq "200" "${key_auth_code}" "Private key download with Bearer token returns 200 OK"

# 9. Mobile onboarding endpoints (/enroll/*) remain public without auth and return required MIME headers (T015)
ios_headers="$(curl -s -D - -o /dev/null "${BASE_URL}/enroll/ios.mobileconfig")"
assert_contains "${ios_headers}" "200" "GET /enroll/ios.mobileconfig succeeds without auth"
assert_contains "${ios_headers}" "application/x-apple-aspen-config" "GET /enroll/ios.mobileconfig sets Content-Type: application/x-apple-aspen-config"

android_headers="$(curl -s -D - -o /dev/null "${BASE_URL}/enroll/android/root.crt")"
assert_contains "${android_headers}" "200" "GET /enroll/android/root.crt succeeds without auth"
assert_contains "${android_headers}" "application/x-x509-ca-cert" "GET /enroll/android/root.crt sets Content-Type: application/x-x509-ca-cert"

qr_headers="$(curl -s -D - -o /dev/null "${BASE_URL}/enroll/qr.svg")"
assert_contains "${qr_headers}" "image/svg+xml" "GET /enroll/qr.svg sets Content-Type: image/svg+xml"

# 10. Offload Root CA private key and verify online POST /api/v1/intermediates returns 409 Conflict unless offline_csr=true (T012)
"${HOMECA_BIN}" --non-interactive root offload --to "${TEST_TMPDIR}/offline-usb"
conflict_code="$(curl -s -o /dev/null -w "%{http_code}" -X POST "${BASE_URL}/api/v1/intermediates" \
  -H "Authorization: Bearer ${API_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{"name":"int-blocked","cn":"Blocked Online Int CA","offline_csr":false}')"
assert_eq "409" "${conflict_code}" "POST /api/v1/intermediates with offline_csr=false returns 409 Conflict when Root CA key is offline"

csr_code="$(curl -s -o "${TEST_TMPDIR}/int_csr.json" -w "%{http_code}" -X POST "${BASE_URL}/api/v1/intermediates" \
  -H "Authorization: Bearer ${API_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{"name":"int-offline-csr","cn":"Offline CSR Int CA","offline_csr":true}')"
assert_eq "201" "${csr_code}" "POST /api/v1/intermediates with offline_csr=true succeeds with 201 Created when Root CA key is offline"

finish_tests
