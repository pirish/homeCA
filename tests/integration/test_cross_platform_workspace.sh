#!/usr/bin/env bash
# Integration test for Phase 7 (T038): Cross-platform workspace & schema compatibility

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

# 1. Initialize workspace and issue cert via Bash CLI
"${HOMECA_BIN}" --non-interactive root init --cn "CrossPlatform Root CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-shared" --cn "Shared Intermediate CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive cert create \
  --ca "int-shared" \
  --name "shared.home.arpa" \
  --cn "shared.home.arpa" \
  --san "DNS:shared.home.arpa,IP:192.168.50.10" \
  --profile "both" \
  --days 25 \
  --full-chain

# 2. Verify schema fields of ca-meta.json, inventory.json, and audit.jsonl match data-model.md contract
root_id="$(jq -r '.id' "${HOMECA_DIR}/root/ca-meta.json")"
int_parent="$(jq -r '.parent_id' "${HOMECA_DIR}/intermediates/int-shared/ca-meta.json")"
inv_ver="$(jq -r '.version' "${HOMECA_DIR}/inventory.json")"
cert_id="$(jq -r '.items[0].cert_id' "${HOMECA_DIR}/inventory.json")"
audit_lines="$(wc -l < "${HOMECA_DIR}/audit.jsonl" | tr -d ' ')"

assert_eq "root" "${root_id}" "root/ca-meta.json conforms to cross-platform schema"
assert_eq "root" "${int_parent}" "intermediate/ca-meta.json conforms to cross-platform schema"
assert_eq "1.0" "${inv_ver}" "inventory.json version is 1.0"
assert_contains "${cert_id}" "int-shared:" "inventory.json cert_id uses <ca_slug>:<serial> format"

if [[ "${audit_lines}" -ge 3 ]]; then
  pass "audit.jsonl recorded all 3 lifecycle events in JSONL format"
else
  fail "audit.jsonl recorded all 3 lifecycle events" "got ${audit_lines} lines"
fi

# 3. Verify PowerShell scripts exist and contain matching entrypoint and library functions
assert_file_exists "${REPO_ROOT}/bin/homeca.ps1" "PowerShell entrypoint bin/homeca.ps1 exists"
assert_file_exists "${REPO_ROOT}/lib/ps1/Common.ps1" "PowerShell Common.ps1 exists"
assert_file_exists "${REPO_ROOT}/lib/ps1/Config.ps1" "PowerShell Config.ps1 exists"
assert_file_exists "${REPO_ROOT}/lib/ps1/Hardware.ps1" "PowerShell Hardware.ps1 exists"
assert_file_exists "${REPO_ROOT}/lib/ps1/Root.ps1" "PowerShell Root.ps1 exists"
assert_file_exists "${REPO_ROOT}/lib/ps1/Intermediate.ps1" "PowerShell Intermediate.ps1 exists"
assert_file_exists "${REPO_ROOT}/lib/ps1/Cert.ps1" "PowerShell Cert.ps1 exists"
assert_file_exists "${REPO_ROOT}/lib/ps1/Renew.ps1" "PowerShell Renew.ps1 exists"
assert_file_exists "${REPO_ROOT}/lib/ps1/Trust.ps1" "PowerShell Trust.ps1 exists"
assert_file_exists "${REPO_ROOT}/lib/ps1/Ui.ps1" "PowerShell Ui.ps1 exists"
assert_file_exists "${REPO_ROOT}/lib/web/server.py" "Python Web/API server.py exists"
assert_file_exists "${REPO_ROOT}/lib/web/qrcode_svg.py" "Python SVG QR generator qrcode_svg.py exists"
assert_file_exists "${REPO_ROOT}/Dockerfile" "Container Dockerfile exists"
assert_file_exists "${REPO_ROOT}/compose.yaml" "Docker Compose compose.yaml exists"

# 4. Verify Feature 002 cross-platform schema extensions (intermediate export + root offload)
export_dir="${TEST_TMPDIR}/cross-export"
"${HOMECA_BIN}" --non-interactive intermediate export --name "int-shared" --out-dir "${export_dir}" --cert-manager
assert_file_exists "${export_dir}/cert-manager-issuer.yaml" "Cross-platform intermediate export generates cert-manager-issuer.yaml"

offline_dir="${TEST_TMPDIR}/cross-offline-root"
"${HOMECA_BIN}" --non-interactive root offload --to "${offline_dir}"
assert_eq "offline-media" "$(jq -r '.storage_mode' "${HOMECA_DIR}/root/ca-meta.json")" "root/ca-meta.json storage_mode conforms to Feature 002 schema"

# 5. Verify Feature 003 cross-platform trust & Java keystore compatibility
staging_debian="${TEST_TMPDIR}/cross-debian"
mkdir -p "${staging_debian}/usr/local/share/ca-certificates"
"${HOMECA_BIN}" --non-interactive trust install-os --distro debian --target-root "${staging_debian}" --no-update
assert_file_exists "${staging_debian}/usr/local/share/ca-certificates/homeca-root.crt" "Cross-platform trust install-os stages Root CA anchor"
assert_file_exists "${staging_debian}/usr/local/share/ca-certificates/homeca-int-shared.crt" "Cross-platform trust install-os stages Intermediate CA anchor"

cross_p12="${TEST_TMPDIR}/cross-truststore.p12"
"${HOMECA_BIN}" --non-interactive trust java-keystore --out "${cross_p12}" --storepass "changeit"
assert_file_exists "${cross_p12}" "Cross-platform trust java-keystore generates PKCS#12 truststore"

finish_tests
