#!/usr/bin/env bash
# CLI Contract Tests for Feature 003 (T007, T012, T019):
# - US1 (T007): trust install-os argument validation (--distro validation, unknown --ca, unprivileged write exit code 6)
# - US2 (T012): trust java-keystore argument validation (--out required, --storepass < 6 chars exit code 2, --format validation, conflict exit code 3)
# - US3 (T019): trust publish-ad and Windows store scope validation (--scope validation, --dc / --ntauth, unknown --ca exit code 2)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

"${HOMECA_BIN}" --non-interactive root init --cn "Contract 003 Root CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-active" --cn "Active Intermediate CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-pending" --cn "Pending Intermediate CA" --offline-csr --no-encrypt

# --- US1 Contract Tests (T007): trust install-os ---
assert_exit_code 2 "trust install-os with invalid --distro fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive trust install-os --distro "archlinux" --target-root "${TEST_TMPDIR}/root1"

assert_exit_code 2 "trust install-os with unknown --ca fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive trust install-os --distro "debian" --target-root "${TEST_TMPDIR}/root1" --ca "int-nonexistent"

assert_exit_code 2 "trust install-os with PendingCSR --ca fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive trust install-os --distro "debian" --target-root "${TEST_TMPDIR}/root1" --ca "int-pending"

# Unwritable target anchor directory returns exit code 6 (EXIT_TRUST_PRIVILEGE)
readonly_root="${TEST_TMPDIR}/readonly-root"
mkdir -p "${readonly_root}/usr/local/share/ca-certificates"
chmod 0500 "${readonly_root}/usr/local/share/ca-certificates"
if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  assert_exit_code 6 "trust install-os on unwritable anchor directory fails with exit code 6" \
    "${HOMECA_BIN}" --non-interactive trust install-os --distro "debian" --target-root "${readonly_root}" --no-update
else
  pass "Skipped unwritable directory test under root user"
fi
chmod 0700 "${readonly_root}/usr/local/share/ca-certificates"

# --- US2 Contract Tests (T012): trust java-keystore ---
assert_exit_code 2 "trust java-keystore without --out fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive trust java-keystore

assert_exit_code 2 "trust java-keystore with --storepass shorter than 6 chars fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive trust java-keystore --out "${TEST_TMPDIR}/short.p12" --storepass "12345"

assert_exit_code 2 "trust java-keystore with invalid --format fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive trust java-keystore --out "${TEST_TMPDIR}/bad.p12" --format "bks"

# When keytool is absent and --format jks is requested, fails with exit code 1
HOMECA_KEYTOOL_BIN="/nonexistent/keytool" \
  assert_exit_code 1 "trust java-keystore --format jks without keytool fails with exit code 1" \
  "${HOMECA_BIN}" --non-interactive trust java-keystore --out "${TEST_TMPDIR}/test.jks" --format "jks"

# Overwrite conflict protection without --force -> exit code 3
ks_out="${TEST_TMPDIR}/conflict-truststore.p12"
assert_exit_code 0 "First trust java-keystore succeeds" \
  "${HOMECA_BIN}" --non-interactive trust java-keystore --out "${ks_out}"

assert_exit_code 3 "Duplicate trust java-keystore without --force fails with exit code 3" \
  "${HOMECA_BIN}" --non-interactive trust java-keystore --out "${ks_out}"

assert_exit_code 0 "Duplicate trust java-keystore with --force succeeds" \
  "${HOMECA_BIN}" --non-interactive trust java-keystore --out "${ks_out}" --force

# --- US3 Contract Tests (T019): trust publish-ad & Windows store scope validation ---
assert_exit_code 2 "trust install-os with invalid Windows --scope fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive trust install-os --scope "InvalidScope"

assert_exit_code 2 "trust publish-ad with unknown --ca fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive trust publish-ad --ca "int-nonexistent"

# When AD publish command fails (unreachable DC), exits with code 1
HOMECA_AD_PUBLISH_CMD="/bin/false" \
  assert_exit_code 1 "trust publish-ad exits 1 when Domain Controller publish fails" \
  "${HOMECA_BIN}" --non-interactive trust publish-ad --dc "unreachable-dc.home.arpa"

finish_tests
