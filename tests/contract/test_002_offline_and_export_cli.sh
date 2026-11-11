#!/usr/bin/env bash
# CLI Contract Tests for Feature 002 (T008, T014):
# - intermediate export argument validation (--name, --out-dir / --manifest-out)
# - inactive / PendingCSR or unknown CA rejection (exit code 2)
# - overwrite conflict protection without --force (exit code 3)
# - --cert-manager --issuer-kind validation (exit code 2)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

# Initialize Root CA, active Intermediate CA, and PendingCSR Intermediate CA
"${HOMECA_BIN}" --non-interactive root init --cn "Contract 002 Root CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-active" --cn "Active Intermediate CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-pending" --cn "Pending Intermediate CA" --offline-csr --no-encrypt

export_dir="${TEST_TMPDIR}/export-bundle"

# 1. Missing --name -> exit code 2
assert_exit_code 2 "intermediate export without --name fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive intermediate export --out-dir "${export_dir}"

# 2. Missing both --out-dir and --manifest-out -> exit code 2
assert_exit_code 2 "intermediate export without --out-dir or --manifest-out fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive intermediate export --name "int-active"

# 3. Unknown Intermediate CA -> exit code 2
assert_exit_code 2 "intermediate export with unknown CA fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive intermediate export --name "int-nonexistent" --out-dir "${export_dir}"

# 4. PendingCSR (non-Active) Intermediate CA -> exit code 2
assert_exit_code 2 "intermediate export on PendingCSR CA fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive intermediate export --name "int-pending" --out-dir "${export_dir}"

# 5. Invalid --issuer-kind -> exit code 2
assert_exit_code 2 "intermediate export --cert-manager with invalid --issuer-kind fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive intermediate export --name "int-active" --out-dir "${export_dir}" --cert-manager --issuer-kind "InvalidKind"

# 6. First valid export succeeds -> exit code 0, second without --force fails -> exit code 3
assert_exit_code 0 "First intermediate export succeeds" \
  "${HOMECA_BIN}" --non-interactive intermediate export --name "int-active" --out-dir "${export_dir}" --cert-manager

assert_exit_code 3 "Duplicate intermediate export without --force fails with exit code 3" \
  "${HOMECA_BIN}" --non-interactive intermediate export --name "int-active" --out-dir "${export_dir}"

assert_exit_code 0 "Duplicate intermediate export with --force succeeds" \
  "${HOMECA_BIN}" --non-interactive intermediate export --name "int-active" --out-dir "${export_dir}" --force

# 7. Standalone --manifest-out conflict protection without --force -> exit code 3
standalone_manifest="${TEST_TMPDIR}/standalone-issuer.yaml"
assert_exit_code 0 "Standalone --cert-manager --manifest-out without --out-dir succeeds" \
  "${HOMECA_BIN}" --non-interactive intermediate export --name "int-active" --cert-manager --manifest-out "${standalone_manifest}"

assert_exit_code 3 "Duplicate standalone --manifest-out without --force fails with exit code 3" \
  "${HOMECA_BIN}" --non-interactive intermediate export --name "int-active" --cert-manager --manifest-out "${standalone_manifest}"

# 8. US3 Contract Tests (T020): root offload, root restore, root hardware-check, root import-to-hardware
assert_exit_code 2 "root offload without --to fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive root offload

assert_exit_code 2 "root import-to-hardware without --provider fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive root import-to-hardware

# When hardware tools are missing (forced via nonexistent tool overrides), hardware-check exits 5
HOMECA_YK_PIV_TOOL="/nonexistent/yubico-piv-tool" HOMECA_PKCS11_TOOL="/nonexistent/pkcs11-tool" \
  assert_exit_code 5 "root hardware-check exits 5 when required hardware tools are missing" \
  "${HOMECA_BIN}" --non-interactive root hardware-check --provider yubikey

# Offload Root CA key -> subsequent offload without local key fails with exit code 4
offline_dir="${TEST_TMPDIR}/offline-root-usb"
assert_exit_code 0 "root offload --to succeeds" \
  "${HOMECA_BIN}" --non-interactive root offload --to "${offline_dir}"

assert_exit_code 4 "Second root offload when local key is already offloaded fails with exit code 4" \
  "${HOMECA_BIN}" --non-interactive root offload --to "${TEST_TMPDIR}/offline-root-usb-2"

assert_exit_code 0 "root restore restores key from recorded offline_path" \
  "${HOMECA_BIN}" --non-interactive root restore

finish_tests
