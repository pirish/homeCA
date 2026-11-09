#!/usr/bin/env bash
# Integration tests for User Story 2 (T021): Leaf cert issuance, SANs, profiles, full-chain PEM & PKCS#12 export

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

"${HOMECA_BIN}" --non-interactive root init --cn "US2 Root CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-parent" --cn "US2 Parent Int" --pathlen 1 --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-sub" --cn "US2 Series Sub Int" --parent "int-parent" --pathlen 0 --no-encrypt

# 1. Issue a server certificate under series subordinate intermediate with --full-chain, --include-root, and --pkcs12
"${HOMECA_BIN}" --non-interactive cert create \
  --ca "int-sub" \
  --name "nas.home.arpa" \
  --cn "nas.home.arpa" \
  --san "DNS:nas.home.arpa,DNS:nas.local,IP:192.168.1.50" \
  --profile "server" \
  --days 397 \
  --full-chain \
  --include-root \
  --pkcs12 \
  --pkcs12-pass ""

cert_dir="${HOMECA_DIR}/intermediates/int-sub/issued/nas.home.arpa"
assert_file_exists "${cert_dir}/certs/nas.home.arpa.crt.pem" "Leaf certificate PEM created"
assert_file_exists "${cert_dir}/private/nas.home.arpa.key.pem" "Leaf private key created"
assert_file_mode "${cert_dir}/private/nas.home.arpa.key.pem" "600" "Leaf private key has 0600 permissions"
assert_file_exists "${cert_dir}/certs/nas.home.arpa.fullchain.pem" "Full-chain PEM created during cert create"
assert_file_exists "${cert_dir}/certs/nas.home.arpa.fullchain-root.pem" "Full-chain + Root PEM created"
assert_file_exists "${cert_dir}/certs/nas.home.arpa.p12" "PKCS#12 (.p12) archive created"

# 2. Verify X.509 SANs and EKU
x509_text="$(openssl x509 -in "${cert_dir}/certs/nas.home.arpa.crt.pem" -noout -text)"
assert_contains "${x509_text}" "DNS:nas.home.arpa" "X.509 text contains DNS:nas.home.arpa SAN"
assert_contains "${x509_text}" "IP Address:192.168.1.50" "X.509 text contains IP:192.168.1.50 SAN"
assert_contains "${x509_text}" "TLS Web Server Authentication" "X.509 text contains serverAuth EKU"

# 3. Verify full-chain bundle count (leaf + int-sub + int-parent = 3 certificates in fullchain.pem)
cert_count="$(grep -c "BEGIN CERTIFICATE" "${cert_dir}/certs/nas.home.arpa.fullchain.pem")"
assert_eq "3" "${cert_count}" "Series fullchain.pem contains 3 certificates (leaf + sub + parent)"

# 4. Verify cryptographic chain validation against Root CA
verify_out="$(openssl verify -CAfile "${HOMECA_DIR}/root/certs/ca.crt.pem" \
  -untrusted "${HOMECA_DIR}/intermediates/int-sub/certs/chain.pem" \
  "${cert_dir}/certs/nas.home.arpa.crt.pem" 2>&1)"
assert_contains "${verify_out}" ": OK" "Issued leaf certificate validates across 2-tier intermediate chain to Root CA"

# 5. Test standalone on-demand cert export-chain to an external directory
export_dir="${TEST_TMPDIR}/exported-bundle"
"${HOMECA_BIN}" --non-interactive cert export-chain \
  --ca "int-sub" \
  --name "nas.home.arpa" \
  --include-root \
  --pkcs12 \
  --pkcs12-pass "" \
  --out-dir "${export_dir}"

assert_file_exists "${export_dir}/nas.home.arpa.fullchain.pem" "Standalone cert export-chain copied fullchain.pem to --out-dir"
assert_file_exists "${export_dir}/nas.home.arpa.p12" "Standalone cert export-chain copied .p12 to --out-dir"

finish_tests
