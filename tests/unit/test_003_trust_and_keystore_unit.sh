#!/usr/bin/env bash
# Foundational unit tests for Feature 003 (T006):
# - EXIT_TRUST_PRIVILEGE=6
# - homeca_resolve_trust_ca_list (default Root + Active Intermediates, --root-only, --ca <slug>)
# - trust_detect_linux_distro (debian vs rhel via os-release and explicit flag)
# - trust_validate_java_storepass (>= 6 chars validation)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"
# shellcheck source=../../lib/bash/common.sh
source "${REPO_ROOT}/lib/bash/common.sh"
# shellcheck source=../../lib/bash/trust.sh
source "${REPO_ROOT}/lib/bash/trust.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

# 1. Verify EXIT_TRUST_PRIVILEGE=6
assert_eq "6" "${EXIT_TRUST_PRIVILEGE}" "EXIT_TRUST_PRIVILEGE is defined as 6"

# 2. Initialize Root CA, two Active Intermediate CAs, and one PendingCSR Intermediate CA
"${HOMECA_BIN}" --non-interactive root init --cn "Unit 003 Root CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-alpha" --cn "Alpha CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-beta" --cn "Beta CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-pending" --cn "Pending CA" --offline-csr --no-encrypt

# Default CA selection returns Root CA + both Active Intermediate CAs (3 entries, excluding PendingCSR)
all_cas="$(homeca_resolve_trust_ca_list "0" "")"
all_count="$(printf "%s\n" "${all_cas}" | wc -l | tr -d ' ')"
assert_eq "3" "${all_count}" "Default homeca_resolve_trust_ca_list returns Root CA + 2 Active Intermediate CAs"
assert_contains "${all_cas}" "root|" "Default list includes root"
assert_contains "${all_cas}" "int-alpha|" "Default list includes int-alpha"
assert_contains "${all_cas}" "int-beta|" "Default list includes int-beta"

# --root-only returns only Root CA
root_only_cas="$(homeca_resolve_trust_ca_list "1" "")"
root_only_count="$(printf "%s\n" "${root_only_cas}" | wc -l | tr -d ' ')"
assert_eq "1" "${root_only_count}" "--root-only returns only 1 CA entry (root)"

# --ca int-alpha returns only int-alpha
single_ca="$(homeca_resolve_trust_ca_list "0" "int-alpha")"
single_count="$(printf "%s\n" "${single_ca}" | wc -l | tr -d ' ')"
assert_eq "1" "${single_count}" "--ca int-alpha returns only 1 CA entry"
assert_contains "${single_ca}" "int-alpha|" "--ca int-alpha returns int-alpha entry"

# 3. Test trust_detect_linux_distro with simulated os-release files
deb_root="${TEST_TMPDIR}/deb-root"
mkdir -p "${deb_root}/etc"
cat > "${deb_root}/etc/os-release" <<'EOF'
ID=ubuntu
ID_LIKE=debian
EOF
assert_eq "debian" "$(trust_detect_linux_distro "auto" "${deb_root}")" "Auto-detects debian family from Ubuntu os-release"

rhel_root="${TEST_TMPDIR}/rhel-root"
mkdir -p "${rhel_root}/etc"
cat > "${rhel_root}/etc/os-release" <<'EOF'
ID="rocky"
ID_LIKE="rhel centos fedora"
EOF
assert_eq "rhel" "$(trust_detect_linux_distro "auto" "${rhel_root}")" "Auto-detects rhel family from Rocky Linux os-release"
assert_eq "debian" "$(trust_detect_linux_distro "debian" "${rhel_root}")" "Explicit --distro debian overrides auto-detection"

# 4. Test trust_validate_java_storepass
trust_validate_java_storepass "changeit"
pass "trust_validate_java_storepass accepts 8-character password 'changeit'"

assert_exit_code 2 "trust_validate_java_storepass rejects password shorter than 6 characters" \
  bash -c "source '${REPO_ROOT}/lib/bash/common.sh'; source '${REPO_ROOT}/lib/bash/trust.sh'; trust_validate_java_storepass 'short'"

finish_tests
