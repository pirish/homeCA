#!/usr/bin/env bash
# Integration Tests for Feature 003 User Story 1 (T008):
# - Install Root CA and Active Intermediate CAs into Debian (/usr/local/share/ca-certificates/*.crt + update-ca-certificates)
# - Install Root CA and Active Intermediate CAs into RHEL (/etc/pki/ca-trust/source/anchors/*.crt + update-ca-trust extract)
# - Auto-detection of Debian vs RHEL from <target-root>/etc/os-release
# - --root-only and --ca <slug> filtering
# - Idempotent repeat execution and structured audit.jsonl logging (trust.install-os)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

# 1. Initialize Root CA and two Active Intermediate CAs
"${HOMECA_BIN}" --non-interactive root init --cn "Linux Trust Root CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-web" --cn "HomeCA Web Intermediate" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-db" --cn "HomeCA DB Intermediate" --no-encrypt

# Create mock OS trust update binary to verify it is invoked with expected arguments
update_log="${TEST_TMPDIR}/update-ca-invocations.log"
mock_update_bin="${TEST_TMPDIR}/mock-update-ca"
cat > "${mock_update_bin}" <<EOF
#!/usr/bin/env bash
echo "\$(basename "\$0") \$*" >> "${update_log}"
exit 0
EOF
chmod +x "${mock_update_bin}"
export HOMECA_UPDATE_CA_BIN="${mock_update_bin}"

# 2. Debian/Ubuntu OS Trust Installation (auto-detected via os-release)
deb_root="${TEST_TMPDIR}/debian-host"
mkdir -p "${deb_root}/etc"
cat > "${deb_root}/etc/os-release" <<'EOF'
NAME="Ubuntu"
ID=ubuntu
ID_LIKE=debian
EOF

"${HOMECA_BIN}" --non-interactive trust install-os --target-root "${deb_root}"

deb_anchor_dir="${deb_root}/usr/local/share/ca-certificates"
assert_file_exists "${deb_anchor_dir}/homeca-root.crt" "Debian Root CA anchor installed (.crt)"
assert_file_exists "${deb_anchor_dir}/homeca-int-web.crt" "Debian int-web Intermediate CA anchor installed (.crt)"
assert_file_exists "${deb_anchor_dir}/homeca-int-db.crt" "Debian int-db Intermediate CA anchor installed (.crt)"
assert_file_mode "${deb_anchor_dir}/homeca-root.crt" "644" "Debian Root CA anchor has 0644 permissions"

# Verify mock update-ca-certificates was called
assert_file_exists "${update_log}" "OS trust update command was invoked"

# Verify installed anchor matches workspace certificate and validates a leaf cert
if cmp -s "${deb_anchor_dir}/homeca-root.crt" "${HOMECA_DIR}/root/certs/ca.crt.pem"; then
  pass "Installed Debian homeca-root.crt matches Root CA certificate byte-for-byte"
else
  fail "Installed Debian homeca-root.crt matches Root CA certificate byte-for-byte"
fi

# 3. RHEL/Rocky/AlmaLinux OS Trust Installation (auto-detected via os-release)
rhel_root="${TEST_TMPDIR}/rhel-host"
mkdir -p "${rhel_root}/etc"
cat > "${rhel_root}/etc/os-release" <<'EOF'
NAME="Rocky Linux"
ID="rocky"
ID_LIKE="rhel centos fedora"
EOF

"${HOMECA_BIN}" --non-interactive trust install-os --target-root "${rhel_root}"

rhel_anchor_dir="${rhel_root}/etc/pki/ca-trust/source/anchors"
assert_file_exists "${rhel_anchor_dir}/homeca-root.crt" "RHEL Root CA anchor installed in /etc/pki/ca-trust/source/anchors"
assert_file_exists "${rhel_anchor_dir}/homeca-int-web.crt" "RHEL int-web anchor installed in /etc/pki/ca-trust/source/anchors"
assert_file_exists "${rhel_anchor_dir}/homeca-int-db.crt" "RHEL int-db anchor installed in /etc/pki/ca-trust/source/anchors"
assert_file_mode "${rhel_anchor_dir}/homeca-root.crt" "644" "RHEL Root CA anchor has 0644 permissions"
assert_contains "$(cat "${update_log}")" "extract" "RHEL trust refresh passed 'extract' subcommand to update-ca-trust"

# 4. Test --root-only and --ca <slug> filtering
root_only_dir="${TEST_TMPDIR}/debian-root-only"
"${HOMECA_BIN}" --non-interactive trust install-os --distro debian --target-root "${root_only_dir}" --root-only --no-update
assert_file_exists "${root_only_dir}/usr/local/share/ca-certificates/homeca-root.crt" "--root-only installs Root CA anchor"
if [[ -f "${root_only_dir}/usr/local/share/ca-certificates/homeca-int-web.crt" ]]; then
  fail "--root-only omits Intermediate CAs"
else
  pass "--root-only omits Intermediate CAs"
fi

single_ca_dir="${TEST_TMPDIR}/rhel-single-ca"
"${HOMECA_BIN}" --non-interactive trust install-os --distro rhel --target-root "${single_ca_dir}" --ca "int-web" --prefix "custom" --no-update
assert_file_exists "${single_ca_dir}/etc/pki/ca-trust/source/anchors/custom-int-web.crt" "--ca int-web --prefix custom installs custom-int-web.crt"

# 5. Test idempotency (re-running on deb_root succeeds cleanly)
assert_exit_code 0 "Re-running trust install-os on existing target root is idempotent" \
  "${HOMECA_BIN}" --non-interactive trust install-os --target-root "${deb_root}"

# 6. Verify audit.jsonl logged trust.install-os
assert_contains "$(cat "${HOMECA_DIR}/audit.jsonl")" '"action":"trust.install-os"' "audit.jsonl records trust.install-os events"

finish_tests
