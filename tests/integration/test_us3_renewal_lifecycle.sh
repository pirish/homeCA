#!/usr/bin/env bash
# Integration tests for User Story 3 (T027): Expiration tracking, single-step renewal (key rotation vs reuse), and CRL revocation

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

"${HOMECA_BIN}" --non-interactive root init --cn "US3 Root CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-ops" --cn "US3 Ops Intermediate" --no-encrypt

# 1. Issue a short-lived certificate (15 days -> ExpiringSoon within default 30-day window) and a standard certificate (397 days -> Active)
"${HOMECA_BIN}" --non-interactive cert create \
  --ca "int-ops" \
  --name "short.home.arpa" \
  --cn "short.home.arpa" \
  --san "DNS:short.home.arpa,IP:10.10.0.5" \
  --profile "server" \
  --days 15 \
  --full-chain

"${HOMECA_BIN}" --non-interactive cert create \
  --ca "int-ops" \
  --name "long.home.arpa" \
  --cn "long.home.arpa" \
  --san "DNS:long.home.arpa" \
  --profile "client" \
  --days 397

# 2. Verify renew status detects ExpiringSoon vs Active
status_json="$("${HOMECA_BIN}" --json renew status --expiring-within 30)"
short_status="$(printf "%s" "${status_json}" | jq -r '.[] | select(.slug == "short.home.arpa") | .effective_status')"
long_status="$(printf "%s" "${status_json}" | jq -r '.[] | select(.slug == "long.home.arpa") | .effective_status')"
assert_eq "ExpiringSoon" "${short_status}" "15-day certificate flagged as ExpiringSoon under 30-day window"
assert_eq "Active" "${long_status}" "397-day certificate flagged as Active under 30-day window"

# 3. Renew short.home.arpa with default key rotation (and keep old cert active)
old_key_pub="$(openssl pkey -in "${HOMECA_DIR}/intermediates/int-ops/issued/short.home.arpa/private/short.home.arpa.key.pem" -pubout)"
old_serial="$(jq -r '.items[] | select(.slug == "short.home.arpa") | .serial' "${HOMECA_DIR}/inventory.json")"

"${HOMECA_BIN}" --non-interactive cert renew \
  --ca "int-ops" \
  --name "short.home.arpa" \
  --days 90 \
  --full-chain

new_key_pub="$(openssl pkey -in "${HOMECA_DIR}/intermediates/int-ops/issued/short.home.arpa/private/short.home.arpa.key.pem" -pubout)"
if [[ "${old_key_pub}" != "${new_key_pub}" ]]; then
  pass "Default cert renew rotates the private key"
else
  fail "Default cert renew rotates the private key" "Public key did not change after default renewal"
fi

# Verify lineage in inventory.json (old cert still Active with replaced_by_serial set; new cert has replaces_serial set and preserves SANs)
old_rec_status="$(jq -r --arg ser "${old_serial}" '.items[] | select(.serial == $ser) | .status' "${HOMECA_DIR}/inventory.json")"
replaced_by="$(jq -r --arg ser "${old_serial}" '.items[] | select(.serial == $ser) | .replaced_by_serial' "${HOMECA_DIR}/inventory.json")"
new_replaces="$(jq -r --arg ser "${replaced_by}" '.items[] | select(.serial == $ser) | .replaces_serial' "${HOMECA_DIR}/inventory.json")"
new_sans="$(jq -r --arg ser "${replaced_by}" '.items[] | select(.serial == $ser) | .sans | join(",")' "${HOMECA_DIR}/inventory.json")"

assert_eq "Active" "${old_rec_status}" "Previous certificate remains Active by default after renewal"
assert_eq "${old_serial}" "${new_replaces}" "New certificate record links to old certificate via replaces_serial"
assert_contains "${new_sans}" "IP:10.10.0.5" "Renewed certificate preserved original SANs without re-entry"

# 4. Renew long.home.arpa with --reuse-key and --revoke-old
long_key_before="$(openssl pkey -in "${HOMECA_DIR}/intermediates/int-ops/issued/long.home.arpa/private/long.home.arpa.key.pem" -pubout)"
long_old_serial="$(jq -r '.items[] | select(.slug == "long.home.arpa") | .serial' "${HOMECA_DIR}/inventory.json")"

"${HOMECA_BIN}" --non-interactive cert renew \
  --ca "int-ops" \
  --name "long.home.arpa" \
  --reuse-key \
  --revoke-old

long_key_after="$(openssl pkey -in "${HOMECA_DIR}/intermediates/int-ops/issued/long.home.arpa/private/long.home.arpa.key.pem" -pubout)"
assert_eq "${long_key_before}" "${long_key_after}" "cert renew --reuse-key preserves the existing private key"

long_old_status="$(jq -r --arg ser "${long_old_serial}" '.items[] | select(.serial == $ser) | .status' "${HOMECA_DIR}/inventory.json")"
assert_eq "Revoked" "${long_old_status}" "cert renew --revoke-old marks the previous certificate as Revoked"

# 5. Verify CRL enforcement with openssl verify -crl_check
cat "${HOMECA_DIR}/intermediates/int-ops/certs/root-chain.pem" "${HOMECA_DIR}/intermediates/int-ops/crl/intermediate.crl.pem" > "${TEST_TMPDIR}/ca-with-crl.pem"
set +e
crl_verify_out="$(openssl verify -crl_check -CAfile "${TEST_TMPDIR}/ca-with-crl.pem" "${HOMECA_DIR}/intermediates/int-ops/newcerts/${long_old_serial}.pem" 2>&1)"
crl_verify_code=$?
set -e
if [[ "${crl_verify_code}" -ne 0 ]] && [[ "${crl_verify_out}" == *"certificate revoked"* ]]; then
  pass "Revoked certificate fails openssl verify -crl_check with 'certificate revoked'"
else
  fail "Revoked certificate fails openssl verify -crl_check" "code=${crl_verify_code}, out=${crl_verify_out}"
fi

finish_tests
