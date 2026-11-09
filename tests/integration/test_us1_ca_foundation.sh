#!/usr/bin/env bash
# Integration tests for User Story 1 (T013): Root CA, parallel & series Intermediate CAs, and air-gapped CSR workflow

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

# 1. Bootstrap Root CA
"${HOMECA_BIN}" --non-interactive root init \
  --cn "HomeCA Test Root" \
  --org "HomeLab" \
  --country "US" \
  --no-encrypt

assert_file_exists "${HOMECA_DIR}/root/certs/ca.crt.pem" "Root CA certificate created"
assert_file_mode "${HOMECA_DIR}/root/private/ca.key.pem" "600" "Root CA private key has 0600 permissions"

# 2. Create two parallel Intermediate CAs (one pathlen:0, one pathlen:1)
"${HOMECA_BIN}" --non-interactive intermediate init \
  --name "int-iot" \
  --cn "HomeCA IoT Intermediate" \
  --parent "root" \
  --pathlen 0 \
  --no-encrypt

"${HOMECA_BIN}" --non-interactive intermediate init \
  --name "int-primary" \
  --cn "HomeCA Primary Series Intermediate" \
  --parent "root" \
  --pathlen 1 \
  --no-encrypt

assert_file_exists "${HOMECA_DIR}/intermediates/int-iot/certs/intermediate.crt.pem" "Parallel IoT intermediate created"
assert_file_exists "${HOMECA_DIR}/intermediates/int-primary/certs/intermediate.crt.pem" "Parallel Primary intermediate created"

# 3. Create a series (chained) subordinate Intermediate CA under int-primary
"${HOMECA_BIN}" --non-interactive intermediate init \
  --name "int-series-sub" \
  --cn "HomeCA Subordinate Series Intermediate" \
  --parent "int-primary" \
  --pathlen 0 \
  --no-encrypt

assert_file_exists "${HOMECA_DIR}/intermediates/int-series-sub/certs/intermediate.crt.pem" "Series subordinate intermediate created"
assert_file_exists "${HOMECA_DIR}/intermediates/int-series-sub/certs/chain.pem" "Series subordinate chain.pem created"

# Verify series chain cryptographically back to Root CA
verify_out="$(openssl verify -CAfile "${HOMECA_DIR}/root/certs/ca.crt.pem" \
  -untrusted "${HOMECA_DIR}/intermediates/int-primary/certs/intermediate.crt.pem" \
  "${HOMECA_DIR}/intermediates/int-series-sub/certs/intermediate.crt.pem" 2>&1)"
assert_contains "${verify_out}" ": OK" "Series subordinate intermediate validates back to Root CA"

# 4. Two-step air-gapped Root CA CSR export, offline signing, and import
mv "${HOMECA_DIR}/root/private/ca.key.pem" "${TEST_TMPDIR}/airgapped-root.key.pem"

"${HOMECA_BIN}" --non-interactive intermediate init \
  --name "int-airgap" \
  --cn "HomeCA Air-Gapped Intermediate" \
  --offline-csr \
  --no-encrypt

assert_file_exists "${HOMECA_DIR}/intermediates/int-airgap/csr/intermediate.csr.pem" "Air-gapped Intermediate CSR generated while Root key is offline"
airgap_meta="$(cat "${HOMECA_DIR}/intermediates/int-airgap/ca-meta.json")"
assert_contains "${airgap_meta}" '"status": "PendingCSR"' "Air-gapped Intermediate starts in PendingCSR status"

# Restore Root key temporarily to simulate offline Root signing host
mv "${TEST_TMPDIR}/airgapped-root.key.pem" "${HOMECA_DIR}/root/private/ca.key.pem"
"${HOMECA_BIN}" --non-interactive root sign-intermediate \
  --csr "${HOMECA_DIR}/intermediates/int-airgap/csr/intermediate.csr.pem" \
  --out "${TEST_TMPDIR}/int-airgap.signed.crt.pem" \
  --pathlen 0

assert_file_exists "${TEST_TMPDIR}/int-airgap.signed.crt.pem" "Offline Root CA signed the Intermediate CSR"

# Import signed certificate into int-airgap
"${HOMECA_BIN}" --non-interactive intermediate import-cert \
  --name "int-airgap" \
  --cert "${TEST_TMPDIR}/int-airgap.signed.crt.pem"

airgap_meta_after="$(cat "${HOMECA_DIR}/intermediates/int-airgap/ca-meta.json")"
assert_contains "${airgap_meta_after}" '"status": "Active"' "Air-gapped Intermediate transitions to Active after import-cert"

# 5. Verify intermediate list output
list_out="$("${HOMECA_BIN}" intermediate list)"
assert_contains "${list_out}" "int-iot" "intermediate list shows int-iot"
assert_contains "${list_out}" "int-series-sub" "intermediate list shows int-series-sub"
assert_contains "${list_out}" "int-airgap" "intermediate list shows int-airgap"

finish_tests
