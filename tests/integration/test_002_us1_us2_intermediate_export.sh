#!/usr/bin/env bash
# Integration Tests for Feature 002 User Story 1 & User Story 2 (T009, T015):
# - US1: Export Intermediate CA Signing Bundle with Full Chain (parallel & series CAs,
#   default Root-included fullchain.pem vs --exclude-root, unencrypted 0600 key vs --encrypt-key, --pkcs12)
# - US2: Export Kubernetes cert-manager ClusterIssuer & Issuer YAML manifests,
#   0600 permissions, base64 payload decoding, and encrypted intermediate key decryption for tls.key

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

# 1. Initialize Root CA, encrypted parent Intermediate CA (pathlen:1), and encrypted subordinate series Intermediate CA (pathlen:0)
"${HOMECA_BIN}" --non-interactive root init --cn "HomeCA 002 Root" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-parent" --cn "HomeCA Parent Intermediate" --pathlen 1
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-k8s" --cn "HomeCA K8s Subordinate Issuer" --parent "int-parent" --pathlen 0

# 2. US1: Export subordinate series Intermediate CA with defaults + --pkcs12
bundle_dir="${TEST_TMPDIR}/k8s-bundle"
"${HOMECA_BIN}" --non-interactive intermediate export \
  --name "int-k8s" \
  --out-dir "${bundle_dir}" \
  --pkcs12 \
  --pkcs12-pass "exportpass"

assert_file_exists "${bundle_dir}/intermediate.crt.pem" "Exported intermediate.crt.pem exists"
assert_file_exists "${bundle_dir}/intermediate.key.pem" "Exported intermediate.key.pem exists"
assert_file_exists "${bundle_dir}/fullchain.pem" "Exported fullchain.pem exists"
assert_file_exists "${bundle_dir}/ca.crt.pem" "Exported ca.crt.pem exists"
assert_file_exists "${bundle_dir}/intermediate.p12" "Exported intermediate.p12 exists"

assert_file_mode "${bundle_dir}/intermediate.key.pem" "600" "Exported intermediate.key.pem has 0600 permissions"
assert_file_mode "${bundle_dir}/intermediate.p12" "600" "Exported intermediate.p12 has 0600 permissions"

# Verify exported intermediate.key.pem is unencrypted by default even though workspace key is encrypted
if grep -q "ENCRYPTED" "${bundle_dir}/intermediate.key.pem"; then
  fail "Default exported intermediate.key.pem should be unencrypted for external issuer compatibility"
else
  pass "Default exported intermediate.key.pem is unencrypted PEM"
fi

# Verify fullchain.pem has 3 certificates (int-k8s -> int-parent -> Root CA) by default
cert_count="$(grep -c "BEGIN CERTIFICATE" "${bundle_dir}/fullchain.pem")"
assert_eq "3" "${cert_count}" "Default fullchain.pem for series intermediate contains 3 certificates (including Root CA)"

# Cryptographically verify fullchain.pem against Root CA
if openssl verify -CAfile "${bundle_dir}/ca.crt.pem" -untrusted "${bundle_dir}/fullchain.pem" "${bundle_dir}/intermediate.crt.pem" >/dev/null 2>&1; then
  pass "openssl verify validates exported intermediate.crt.pem using exported fullchain.pem and ca.crt.pem"
else
  fail "openssl verify validates exported intermediate.crt.pem using exported fullchain.pem and ca.crt.pem"
fi

# 3. US1: Export with --exclude-root and --encrypt-key
no_root_dir="${TEST_TMPDIR}/k8s-bundle-noroot"
"${HOMECA_BIN}" --non-interactive intermediate export \
  --name "int-k8s" \
  --out-dir "${no_root_dir}" \
  --exclude-root \
  --encrypt-key

no_root_count="$(grep -c "BEGIN CERTIFICATE" "${no_root_dir}/fullchain.pem")"
assert_eq "2" "${no_root_count}" "--exclude-root fullchain.pem omits Root CA (contains 2 intermediate certs)"
assert_file_mode "${no_root_dir}/intermediate.key.pem" "600" "Encrypted exported key has 0600 permissions"
if grep -q "ENCRYPTED" "${no_root_dir}/intermediate.key.pem"; then
  pass "--encrypt-key preserves passphrase encryption on exported intermediate.key.pem"
else
  fail "--encrypt-key preserves passphrase encryption on exported intermediate.key.pem"
fi

# 4. US2: Export with --cert-manager (ClusterIssuer default + custom names)
cm_dir="${TEST_TMPDIR}/cm-export"
"${HOMECA_BIN}" --non-interactive intermediate export \
  --name "int-k8s" \
  --out-dir "${cm_dir}" \
  --cert-manager \
  --issuer-kind "ClusterIssuer" \
  --issuer-name "homelab-cluster-issuer" \
  --secret-name "homelab-ca-secret" \
  --namespace "cert-manager"

manifest_path="${cm_dir}/cert-manager-issuer.yaml"
assert_file_exists "${manifest_path}" "cert-manager-issuer.yaml created"
assert_file_mode "${manifest_path}" "600" "cert-manager-issuer.yaml has 0600 permissions"

manifest_text="$(cat "${manifest_path}")"
assert_contains "${manifest_text}" "kind: Secret" "Manifest includes v1 Secret"
assert_contains "${manifest_text}" "type: kubernetes.io/tls" "Secret is type kubernetes.io/tls"
assert_contains "${manifest_text}" "name: homelab-ca-secret" "Secret name matches --secret-name"
assert_contains "${manifest_text}" "namespace: cert-manager" "Secret namespace matches --namespace"
assert_contains "${manifest_text}" "kind: ClusterIssuer" "Manifest includes ClusterIssuer"
assert_contains "${manifest_text}" "name: homelab-cluster-issuer" "ClusterIssuer name matches --issuer-name"
assert_contains "${manifest_text}" "secretName: homelab-ca-secret" "ClusterIssuer references homelab-ca-secret"

# Decode base64 tls.crt, tls.key, and ca.crt from manifest and compare byte-for-byte
decoded_crt="${TEST_TMPDIR}/decoded-tls.crt"
decoded_key="${TEST_TMPDIR}/decoded-tls.key"
decoded_ca="${TEST_TMPDIR}/decoded-ca.crt"

awk '/tls\.crt:/ {print $2}' "${manifest_path}" | base64 -d > "${decoded_crt}"
awk '/tls\.key:/ {print $2}' "${manifest_path}" | base64 -d > "${decoded_key}"
awk '/ca\.crt:/ {print $2}' "${manifest_path}" | base64 -d > "${decoded_ca}"

if cmp -s "${decoded_crt}" "${cm_dir}/fullchain.pem"; then
  pass "Decoded Secret tls.crt matches fullchain.pem byte-for-byte"
else
  fail "Decoded Secret tls.crt matches fullchain.pem byte-for-byte"
fi

if cmp -s "${decoded_key}" "${cm_dir}/intermediate.key.pem"; then
  pass "Decoded Secret tls.key matches unencrypted intermediate.key.pem byte-for-byte"
else
  fail "Decoded Secret tls.key matches unencrypted intermediate.key.pem byte-for-byte"
fi

if cmp -s "${decoded_ca}" "${cm_dir}/ca.crt.pem"; then
  pass "Decoded Secret ca.crt matches Root ca.crt.pem byte-for-byte"
else
  fail "Decoded Secret ca.crt matches Root ca.crt.pem byte-for-byte"
fi

# 5. US2: Standalone namespace-scoped Issuer manifest (--manifest-out without --out-dir)
ns_issuer_file="${TEST_TMPDIR}/namespace-issuer.yaml"
"${HOMECA_BIN}" --non-interactive intermediate export \
  --name "int-k8s" \
  --cert-manager \
  --manifest-out "${ns_issuer_file}" \
  --issuer-kind "Issuer" \
  --namespace "production"

assert_file_exists "${ns_issuer_file}" "Standalone namespace Issuer manifest created"
assert_file_mode "${ns_issuer_file}" "600" "Standalone namespace Issuer manifest has 0600 permissions"
ns_issuer_text="$(cat "${ns_issuer_file}")"
assert_contains "${ns_issuer_text}" "kind: Issuer" "Standalone manifest uses kind: Issuer"
assert_contains "${ns_issuer_text}" "name: int-k8s-ca-issuer" "Default issuer-name is <ca-slug>-ca-issuer"
assert_contains "${ns_issuer_text}" "secretName: int-k8s-ca-secret" "Default secret-name is <ca-slug>-ca-secret"

# Check audit log recorded intermediate.export
audit_content="$(cat "${HOMECA_DIR}/audit.jsonl")"
assert_contains "${audit_content}" '"action":"intermediate.export"' "audit.jsonl records intermediate.export action"

finish_tests
