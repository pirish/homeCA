#!/usr/bin/env bash
# Integration Tests for Feature 002 User Story 3 (T021):
# - Root CA offline media offload (portable Root CA bundle, 0600 permissions, local key deletion, ca-meta.json update)
# - Transient --offline-key Intermediate CA signing (verifying zero local key residue in $HOMECA_DIR/root/private/)
# - Root CA restore from offline storage
# - Smart Card / YubiKey missing-dependency diagnostic check (exit code 5)
# - Simulated YubiKey / Smart Card hardware token key initialization, key import, and hardware-backed Intermediate CA signing

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

# 1. Initialize Root CA and verify default local storage metadata
"${HOMECA_BIN}" --non-interactive root init --cn "Offline Test Root CA" --no-encrypt

root_meta="${HOMECA_DIR}/root/ca-meta.json"
assert_eq "local" "$(jq -r '.storage_mode' "${root_meta}")" "Initial Root CA storage_mode is local"
assert_eq "true" "$(jq -r '.key_present' "${root_meta}")" "Initial Root CA key_present is true"

# 2. Offload Root CA to removable media directory
usb_dir="${TEST_TMPDIR}/usb-root-backup"
"${HOMECA_BIN}" --non-interactive root offload --to "${usb_dir}"

# Verify local private key is deleted from active workspace
if [[ -f "${HOMECA_DIR}/root/private/ca.key.pem" ]]; then
  fail "Local Root CA private key was removed from active workspace after offload"
else
  pass "Local Root CA private key was removed from active workspace after offload"
fi

# Verify portable Root CA bundle at usb_dir
assert_file_exists "${usb_dir}/private/ca.key.pem" "Offloaded Root CA private key exists on external storage"
assert_file_mode "${usb_dir}/private/ca.key.pem" "600" "Offloaded Root CA private key has 0600 permissions"
assert_file_exists "${usb_dir}/certs/ca.crt.pem" "Offloaded Root CA certificate exists on external storage"
assert_file_exists "${usb_dir}/ca-meta.json" "Offloaded ca-meta.json exists on external storage"
assert_file_exists "${usb_dir}/openssl.cnf" "Offloaded openssl.cnf exists on external storage"
assert_file_exists "${usb_dir}/index.txt" "Offloaded index.txt exists on external storage"
assert_file_exists "${usb_dir}/serial" "Offloaded serial exists on external storage"

assert_eq "offline-media" "$(jq -r '.storage_mode' "${root_meta}")" "Workspace ca-meta.json storage_mode updated to offline-media"
assert_eq "false" "$(jq -r '.key_present' "${root_meta}")" "Workspace ca-meta.json key_present updated to false"
assert_eq "${usb_dir}" "$(jq -r '.offline_path' "${root_meta}")" "Workspace ca-meta.json records offline_path"

# 3. Verify intermediate init without --offline-key or --offline-csr fails with exit code 4
assert_exit_code 4 "intermediate init without --offline-key fails with exit code 4 when Root key is offloaded" \
  "${HOMECA_BIN}" --non-interactive intermediate init --name "int-fail" --cn "Should Fail CA" --no-encrypt

# 4. Sign a new Intermediate CA transiently using --offline-key pointing to usb_dir
"${HOMECA_BIN}" --non-interactive intermediate init \
  --name "int-from-usb" \
  --cn "HomeCA USB Signed Intermediate" \
  --offline-key "${usb_dir}" \
  --no-encrypt

assert_file_exists "${HOMECA_DIR}/intermediates/int-from-usb/certs/intermediate.crt.pem" "Intermediate CA signed via --offline-key"
assert_eq "Active" "$(jq -r '.status' "${HOMECA_DIR}/intermediates/int-from-usb/ca-meta.json")" "Intermediate CA status is Active"

# Verify zero local key residue in $HOMECA_DIR/root/private/
if [[ -f "${HOMECA_DIR}/root/private/ca.key.pem" ]]; then
  fail "Zero local Root CA private key residue after transient --offline-key signing"
else
  pass "Zero local Root CA private key residue after transient --offline-key signing"
fi

# Verify cryptographic chain of int-from-usb against Root CA
if openssl verify -CAfile "${HOMECA_DIR}/root/certs/ca.crt.pem" "${HOMECA_DIR}/intermediates/int-from-usb/certs/intermediate.crt.pem" >/dev/null 2>&1; then
  pass "openssl verify validates Intermediate CA signed transiently via --offline-key"
else
  fail "openssl verify validates Intermediate CA signed transiently via --offline-key"
fi

# 5. Restore Root CA key back to local workspace
"${HOMECA_BIN}" --non-interactive root restore --from "${usb_dir}"
assert_file_exists "${HOMECA_DIR}/root/private/ca.key.pem" "Root CA private key restored to local workspace"
assert_file_mode "${HOMECA_DIR}/root/private/ca.key.pem" "600" "Restored Root CA private key has 0600 permissions"
assert_eq "local" "$(jq -r '.storage_mode' "${root_meta}")" "Restored Root CA storage_mode is local"
assert_eq "true" "$(jq -r '.key_present' "${root_meta}")" "Restored Root CA key_present is true"

# 6. Hardware Token Missing-Dependency Check (Exit Code 5 + Diagnostic Output)
set +e
hw_missing_out="$(HOMECA_YK_PIV_TOOL="/nonexistent/yk" HOMECA_PKCS11_TOOL="/nonexistent/pkcs11" "${HOMECA_BIN}" --non-interactive root hardware-check --provider auto 2>&1)"
hw_missing_code=$?
set -e
assert_eq "5" "${hw_missing_code}" "hardware-check returns exit code 5 when host tools are missing"
assert_contains "${hw_missing_out}" "yubico-piv-tool" "hardware-check diagnostic mentions required YubiKey tool"
assert_contains "${hw_missing_out}" "pkcs11-tool" "hardware-check diagnostic mentions required Smart Card PKCS#11 tool"

# 7. Simulated Hardware Token Provider (YubiKey PIV) — import-to-hardware, hardware-backed signing, and root init --hardware
mock_bin="${TEST_TMPDIR}/mock-yk-piv-tool"
export HOMECA_MOCK_TOKEN_DIR="${TEST_TMPDIR}/mock-token-store"
mkdir -p "${HOMECA_MOCK_TOKEN_DIR}"

cat > "${mock_bin}" <<'EOF'
#!/usr/bin/env bash
# Simulated hardware token CLI for automated integration testing
set -euo pipefail
TOKEN_DIR="${HOMECA_MOCK_TOKEN_DIR}"
mkdir -p "${TOKEN_DIR}"

cmd="${1:-}"
shift || true

case "${cmd}" in
  status)
    echo "Slot 9c: YubiKey PIV Simulated Token Ready"
    exit 0
    ;;
  generate-key)
    slot="$1"; key_type="$2"; pub_out="$3"
    case "${key_type}" in
      ecdsa-p384) openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-384 -out "${TOKEN_DIR}/slot-${slot}.key.pem" >/dev/null 2>&1 ;;
      *)          openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "${TOKEN_DIR}/slot-${slot}.key.pem" >/dev/null 2>&1 ;;
    esac
    chmod 0600 "${TOKEN_DIR}/slot-${slot}.key.pem"
    openssl pkey -in "${TOKEN_DIR}/slot-${slot}.key.pem" -pubout -out "${pub_out}" >/dev/null 2>&1
    ;;
  self-sign-root)
    slot="$1"; cnf="$2"; days="$3"; crt_out="$4"
    openssl req -config "${cnf}" -key "${TOKEN_DIR}/slot-${slot}.key.pem" -new -x509 -days "${days}" -sha384 -extensions v3_ca -out "${crt_out}" >/dev/null 2>&1
    ;;
  import-key)
    slot="$1"; key_in="$2"; crt_in="$3"
    cp "${key_in}" "${TOKEN_DIR}/slot-${slot}.key.pem"
    chmod 0600 "${TOKEN_DIR}/slot-${slot}.key.pem"
    cp "${crt_in}" "${TOKEN_DIR}/slot-${slot}.crt.pem"
    ;;
  sign-csr)
    slot="$1"; cnf="$2"; days="$3"; csr_in="$4"; crt_out="$5"
    # Sign using temporary config pointing private_key to simulated hardware slot key
    tmp_cnf="${TOKEN_DIR}/hw-sign.cnf"
    sed "s|^private_key.*|private_key = ${TOKEN_DIR}/slot-${slot}.key.pem|g" "${cnf}" > "${tmp_cnf}"
    openssl ca -batch -config "${tmp_cnf}" -extensions v3_intermediate_ca -days "${days}" -notext -md sha384 -in "${csr_in}" -out "${crt_out}" >/dev/null 2>&1
    rm -f "${tmp_cnf}"
    ;;
  *)
    echo "Unknown mock command: ${cmd}" >&2
    exit 1
    ;;
esac
EOF
chmod +x "${mock_bin}"
export HOMECA_YK_PIV_TOOL="${mock_bin}"

# Verify hardware-check now succeeds with exit code 0
assert_exit_code 0 "root hardware-check --provider yubikey succeeds when provider tool is available" \
  "${HOMECA_BIN}" --non-interactive root hardware-check --provider yubikey

# Import existing Root CA key to YubiKey and remove local key (--remove-local)
"${HOMECA_BIN}" --non-interactive root import-to-hardware --provider yubikey --slot 9c --remove-local

if [[ -f "${HOMECA_DIR}/root/private/ca.key.pem" ]]; then
  fail "Local Root CA private key removed after import-to-hardware --remove-local"
else
  pass "Local Root CA private key removed after import-to-hardware --remove-local"
fi
assert_eq "yubikey" "$(jq -r '.storage_mode' "${root_meta}")" "Root CA storage_mode updated to yubikey"
assert_eq "9c" "$(jq -r '.hardware_slot' "${root_meta}")" "Root CA hardware_slot set to 9c"

# Sign a new Intermediate CA using the hardware-backed Root CA
"${HOMECA_BIN}" --non-interactive intermediate init \
  --name "int-hw-signed" \
  --cn "HomeCA YubiKey Signed Intermediate" \
  --no-encrypt

assert_file_exists "${HOMECA_DIR}/intermediates/int-hw-signed/certs/intermediate.crt.pem" "Intermediate CA signed by hardware-backed Root CA"
if openssl verify -CAfile "${HOMECA_DIR}/root/certs/ca.crt.pem" "${HOMECA_DIR}/intermediates/int-hw-signed/certs/intermediate.crt.pem" >/dev/null 2>&1; then
  pass "openssl verify validates Intermediate CA signed by hardware token"
else
  fail "openssl verify validates Intermediate CA signed by hardware token"
fi

# Test direct on-token Root CA initialization (root init --hardware yubikey --slot 9c --force)
"${HOMECA_BIN}" --non-interactive root init --cn "On-Token Hardware Root CA" --hardware yubikey --slot 9c --force
assert_file_exists "${HOMECA_DIR}/root/certs/ca.crt.pem" "On-token Root CA self-signed certificate created"
if [[ -f "${HOMECA_DIR}/root/private/ca.key.pem" ]]; then
  fail "On-token root init --hardware never writes ca.key.pem to local workspace"
else
  pass "On-token root init --hardware never writes ca.key.pem to local workspace"
fi
assert_eq "yubikey" "$(jq -r '.storage_mode' "${root_meta}")" "On-token Root CA storage_mode is yubikey"
assert_eq "false" "$(jq -r '.key_present' "${root_meta}")" "On-token Root CA key_present is false"

finish_tests
