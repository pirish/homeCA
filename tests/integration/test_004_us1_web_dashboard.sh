#!/usr/bin/env bash
# Integration tests for Feature 004 User Story 1 (T008):
# Web Dashboard for Certificate Inventory, Downloads, and Certificate Issuance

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

# 1. Initialize workspace via CLI with Root CA, Intermediate CA, and a Leaf Certificate
"${HOMECA_BIN}" --non-interactive root init --cn "WebUI Root Authority" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-web" --cn "WebUI Issuing CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive cert create \
  --ca "int-web" \
  --name "portal.home.arpa" \
  --cn "portal.home.arpa" \
  --san "DNS:portal.home.arpa,IP:192.168.10.10" \
  --profile "server" \
  --days 20 \
  --full-chain \
  --include-root \
  --pkcs12 \
  --pkcs12-pass ""

# 2. Launch `homeca serve`
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
"${HOMECA_BIN}" serve --host 127.0.0.1 --port "${PORT}" >"${TEST_TMPDIR}/server.log" 2>&1 &
SERVER_PID=$!

for _ in $(seq 1 30); do
  if curl -s "http://127.0.0.1:${PORT}/api/v1/health" >/dev/null 2>&1; then
    break
  fi
  sleep 0.1
done
BASE_URL="http://127.0.0.1:${PORT}"

# 3. Verify GET / renders CA hierarchy and certificate inventory with expiration status
dashboard_html="$(curl -s "${BASE_URL}/")"
assert_contains "${dashboard_html}" "WebUI Root Authority" "Web Dashboard displays Root CA"
assert_contains "${dashboard_html}" "int-web" "Web Dashboard displays Intermediate CA"
assert_contains "${dashboard_html}" "portal.home.arpa" "Web Dashboard displays issued leaf certificate"
assert_contains "${dashboard_html}" "ExpiringSoon" "Web Dashboard flags 20-day certificate as ExpiringSoon"

# 4. Verify browser artifact downloads (CA cert, leaf cert, fullchain, fullchain-root, p12, Java truststore)
ca_pem="$(curl -s "${BASE_URL}/api/v1/cas/root/download?artifact=cert")"
assert_contains "${ca_pem}" "-----BEGIN CERTIFICATE-----" "Root CA certificate download returns PEM"

fc_root_pem="$(curl -s "${BASE_URL}/api/v1/certs/int-web/portal.home.arpa/download?artifact=fullchain-root")"
cert_count="$(echo "${fc_root_pem}" | grep -c "BEGIN CERTIFICATE" || true)"
assert_eq "3" "${cert_count}" "Downloaded fullchain-root.pem contains 3 certificates (leaf + intermediate + root)"

curl -s -o "${TEST_TMPDIR}/downloaded-truststore.p12" "${BASE_URL}/api/v1/trust/java-keystore"
assert_file_exists "${TEST_TMPDIR}/downloaded-truststore.p12" "GET /api/v1/trust/java-keystore downloads a Java PKCS#12 truststore"

# 5. Request a new leaf certificate via Web Form POST (/actions/cert-create)
form_code="$(curl -s -o /dev/null -w "%{http_code}" -X POST "${BASE_URL}/actions/cert-create" \
  -d "ca=int-web&name=wiki.home.arpa&cn=wiki.home.arpa&san=DNS:wiki.home.arpa&profile=server&days=397")"
assert_eq "303" "${form_code}" "POST /actions/cert-create redirects back to dashboard with 303 See Other"
assert_file_exists "${HOMECA_DIR}/intermediates/int-web/issued/wiki.home.arpa/certs/wiki.home.arpa.crt.pem" "Web form issued leaf certificate in workspace"

# 6. Request a new Intermediate CA via Web Form POST (/actions/intermediate-create)
int_code="$(curl -s -o /dev/null -w "%{http_code}" -X POST "${BASE_URL}/actions/intermediate-create" \
  -d "name=int-iot&cn=WebUI IoT CA&parent=root&pathlen=0")"
assert_eq "303" "${int_code}" "POST /actions/intermediate-create redirects with 303 See Other"
assert_file_exists "${HOMECA_DIR}/intermediates/int-iot/certs/intermediate.crt.pem" "Web form created and signed new Intermediate CA"

# 7. Renew and Revoke via Web Form POST (/actions/cert-renew and /actions/cert-revoke)
renew_code="$(curl -s -o /dev/null -w "%{http_code}" -X POST "${BASE_URL}/actions/cert-renew" \
  -d "ca=int-web&name=portal.home.arpa")"
assert_eq "303" "${renew_code}" "POST /actions/cert-renew succeeds with 303 See Other"

revoke_code="$(curl -s -o /dev/null -w "%{http_code}" -X POST "${BASE_URL}/actions/cert-revoke" \
  -d "ca=int-web&name=wiki.home.arpa&reason=superseded")"
assert_eq "303" "${revoke_code}" "POST /actions/cert-revoke succeeds with 303 See Other"

dashboard_after="$(curl -s "${BASE_URL}/")"
assert_contains "${dashboard_after}" "Revoked" "Web Dashboard shows Revoked status after form revocation"

finish_tests
