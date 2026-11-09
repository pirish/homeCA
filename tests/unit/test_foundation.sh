#!/usr/bin/env bash
# Foundational unit tests (T011): OpenSSL config rendering, key permissions, and audit.jsonl logging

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

# 1. Workspace initialization & audit.jsonl
homeca_ensure_workspace_root
assert_file_exists "${HOMECA_DIR}/inventory.json" "Workspace initializes inventory.json"
assert_file_exists "${HOMECA_DIR}/audit.jsonl" "Workspace initializes audit.jsonl"

homeca_audit_log "test.init" "root" "1000" "/CN=Test" "success" "Unit test audit entry"
audit_line="$(tail -n 1 "${HOMECA_DIR}/audit.jsonl")"
assert_contains "${audit_line}" '"action":"test.init"' "Audit log contains action field"
assert_contains "${audit_line}" '"ca_id":"root"' "Audit log contains ca_id field"

# 2. Private key generation & 0700/0600 permissions
test_key="${HOMECA_DIR}/root/private/test.key.pem"
homeca_generate_private_key "${test_key}" "ecdsa-p256" "1"
assert_file_exists "${test_key}" "ECDSA P-256 private key generated"
assert_file_mode "$(dirname "${test_key}")" "700" "Private directory has 0700 mode"
assert_file_mode "${test_key}" "600" "Private key file has 0600 mode"

# 3. Root OpenSSL config rendering
mkdir -p "${HOMECA_DIR}/root"
render_root_config "${HOMECA_DIR}/root" "Unit Test Root CA" "HomeCA" "US" "3650" "0"
assert_file_exists "${HOMECA_DIR}/root/openssl.cnf" "Root openssl.cnf rendered"
root_cnf="$(cat "${HOMECA_DIR}/root/openssl.cnf")"
assert_contains "${root_cnf}" "CN = Unit Test Root CA" "Root config contains rendered CN"
assert_contains "${root_cnf}" "basicConstraints = critical, CA:true, pathlen:0" "Root config contains pathlen:0 in v3_intermediate_ca"

# 4. Intermediate OpenSSL config rendering with pathlen:1
mkdir -p "${HOMECA_DIR}/intermediates/int-1"
render_intermediate_config "${HOMECA_DIR}/intermediates/int-1" "Unit Test Int CA" "HomeCA" "US" "1825" "1"
int_cnf="$(cat "${HOMECA_DIR}/intermediates/int-1/openssl.cnf")"
assert_contains "${int_cnf}" "basicConstraints = critical, CA:true, pathlen:1" "Intermediate config supports pathlen:1 for series CAs"

# 5. Leaf extension rendering & SAN validation
san_normalized="$(homeca_validate_and_normalize_sans "DNS:nas.home.arpa,IP:192.168.1.20")"
assert_eq "DNS:nas.home.arpa, IP:192.168.1.20" "${san_normalized}" "SAN list normalized properly"

render_leaf_ext "server" "${san_normalized}" "${HOMECA_DIR}/leaf-ext.cnf"
leaf_ext="$(cat "${HOMECA_DIR}/leaf-ext.cnf")"
assert_contains "${leaf_ext}" "extendedKeyUsage = serverAuth" "Server leaf profile sets serverAuth EKU"
assert_contains "${leaf_ext}" "subjectAltName = DNS:nas.home.arpa, IP:192.168.1.20" "Leaf ext contains normalized SAN list"

finish_tests
