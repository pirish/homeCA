#!/usr/bin/env bash
# Foundational unit tests for Feature 002 (T007):
# - EXIT_HARDWARE_UNAVAILABLE=5
# - homeca_base64_encode (single-line base64)
# - homeca_verify_key_matches_cert (encrypted & unencrypted key vs cert)
# - homeca_export_private_key (unencrypted 0600 by default vs encrypted)
# - render_cert_manager_manifest (ClusterIssuer & Issuer with 0600 permissions)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"
# shellcheck source=../../lib/bash/common.sh
source "${REPO_ROOT}/lib/bash/common.sh"
# shellcheck source=../../lib/bash/config.sh
source "${REPO_ROOT}/lib/bash/config.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

# 1. Verify EXIT_HARDWARE_UNAVAILABLE=5
assert_eq "5" "${EXIT_HARDWARE_UNAVAILABLE}" "EXIT_HARDWARE_UNAVAILABLE is defined as 5"

# 2. Generate keypair and self-signed cert to test base64, key-cert matching, and key export
mkdir -p "${HOMECA_DIR}/unit-test"
enc_key="${HOMECA_DIR}/unit-test/encrypted.key.pem"
other_key="${HOMECA_DIR}/unit-test/other.key.pem"
test_crt="${HOMECA_DIR}/unit-test/test.crt.pem"

# Generate encrypted private key (default passphrase fallback)
homeca_generate_private_key "${enc_key}" "ecdsa-p256" "0"
homeca_generate_private_key "${other_key}" "ecdsa-p256" "1"

openssl req -x509 -new -key "${enc_key}" -passin "pass:homeca-default-pass" \
  -subj "/CN=Unit Test CA" -days 365 -out "${test_crt}" >/dev/null 2>&1

if homeca_verify_key_matches_cert "${enc_key}" "${test_crt}"; then
  pass "homeca_verify_key_matches_cert matches encrypted key with its certificate"
else
  fail "homeca_verify_key_matches_cert matches encrypted key with its certificate"
fi

if homeca_verify_key_matches_cert "${other_key}" "${test_crt}"; then
  fail "homeca_verify_key_matches_cert rejects mismatched private key"
else
  pass "homeca_verify_key_matches_cert rejects mismatched private key"
fi

# 3. Test homeca_export_private_key (unencrypted by default vs encrypted)
unenc_export="${HOMECA_DIR}/unit-test/exported-unenc.key.pem"
enc_export="${HOMECA_DIR}/unit-test/exported-enc.key.pem"

homeca_export_private_key "${enc_key}" "${unenc_export}" "0"
assert_file_mode "${unenc_export}" "600" "Exported unencrypted private key has 0600 mode"
if grep -q "ENCRYPTED" "${unenc_export}"; then
  fail "Default exported key should be unencrypted"
else
  pass "Default exported key is unencrypted PEM"
fi

homeca_export_private_key "${unenc_export}" "${enc_export}" "1"
assert_file_mode "${enc_export}" "600" "Exported encrypted private key has 0600 mode"
if grep -q "ENCRYPTED" "${enc_export}"; then
  pass "Exported key with encrypt_key=1 is encrypted PEM"
else
  fail "Exported key with encrypt_key=1 is encrypted PEM"
fi

# 4. Test single-line base64 encoding
b64_crt="$(homeca_base64_encode "${test_crt}")"
line_count="$(printf "%s\n" "${b64_crt}" | wc -l | tr -d ' ')"
assert_eq "1" "${line_count}" "homeca_base64_encode produces a single line"

# 5. Test render_cert_manager_manifest for ClusterIssuer and Issuer
cluster_manifest="${HOMECA_DIR}/unit-test/cluster-issuer.yaml"
ns_manifest="${HOMECA_DIR}/unit-test/ns-issuer.yaml"

render_cert_manager_manifest \
  "unit-ca-secret" \
  "cert-manager" \
  "ClusterIssuer" \
  "unit-cluster-issuer" \
  "${test_crt}" \
  "${enc_key}" \
  "${test_crt}" \
  "${cluster_manifest}"

assert_file_exists "${cluster_manifest}" "ClusterIssuer manifest created"
assert_file_mode "${cluster_manifest}" "600" "ClusterIssuer manifest has 0600 permissions"
cm_content="$(cat "${cluster_manifest}")"
assert_contains "${cm_content}" "kind: ClusterIssuer" "Manifest contains ClusterIssuer kind"
assert_contains "${cm_content}" "name: unit-cluster-issuer" "Manifest contains ClusterIssuer name"
assert_contains "${cm_content}" "secretName: unit-ca-secret" "Manifest references unit-ca-secret"

# Verify Issuer includes namespace in Issuer metadata
render_cert_manager_manifest \
  "unit-ca-secret" \
  "app-team" \
  "Issuer" \
  "unit-ns-issuer" \
  "${test_crt}" \
  "${enc_key}" \
  "${test_crt}" \
  "${ns_manifest}"

assert_file_mode "${ns_manifest}" "600" "Namespace Issuer manifest has 0600 permissions"
ns_content="$(cat "${ns_manifest}")"
assert_contains "${ns_content}" "kind: Issuer" "Manifest contains Issuer kind"
assert_contains "${ns_content}" "namespace: app-team" "Manifest contains namespace app-team"

finish_tests
