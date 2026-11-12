#!/usr/bin/env bash
# Foundational unit tests for Feature 004: SVG QR generator, Apple .mobileconfig builder,
# workspace locking, and constant-time token verification.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"
# shellcheck source=../../lib/bash/common.sh
source "${REPO_ROOT}/lib/bash/common.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

# 1. Initialize Root CA and an Active + PendingCSR Intermediate CA
"${HOMECA_BIN}" --non-interactive root init --cn "Unit004 Root CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-unit" --cn "Unit004 Int CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-pending" --cn "Unit004 Pending CA" --offline-csr --no-encrypt

# 2. Test homeca_with_lock helper
lock_out="$(homeca_with_lock echo "locked-ok")"
assert_eq "locked-ok" "${lock_out}" "homeca_with_lock executes wrapped command under .homeca.lock"
assert_file_exists "${HOMECA_DIR}/.homeca.lock" "homeca_with_lock creates .homeca.lock in workspace"

# 3. Test pure-Python SVG QR code generator
qr_svg="$(python3 -c "import sys; sys.path.insert(0, '${REPO_ROOT}/lib/web'); from qrcode_svg import generate_qr_svg; print(generate_qr_svg('http://127.0.0.1:8080/enroll'))")"
assert_contains "${qr_svg}" '<svg xmlns="http://www.w3.org/2000/svg"' "generate_qr_svg produces valid SVG root element"
assert_contains "${qr_svg}" '<path d="M' "generate_qr_svg renders QR code path modules"

# 4. Test constant-time token authentication helper
auth_open="$(python3 -c "import sys; sys.path.insert(0, '${REPO_ROOT}/lib/web'); from server import verify_auth_token; print(verify_auth_token(None, None))")"
auth_match="$(python3 -c "import sys; sys.path.insert(0, '${REPO_ROOT}/lib/web'); from server import verify_auth_token; print(verify_auth_token('secret123', 'secret123'))")"
auth_mismatch="$(python3 -c "import sys; sys.path.insert(0, '${REPO_ROOT}/lib/web'); from server import verify_auth_token; print(verify_auth_token('wrong', 'secret123'))")"
auth_missing="$(python3 -c "import sys; sys.path.insert(0, '${REPO_ROOT}/lib/web'); from server import verify_auth_token; print(verify_auth_token(None, 'secret123'))")"

assert_eq "True" "${auth_open}" "verify_auth_token allows access when no expected token is configured"
assert_eq "True" "${auth_match}" "verify_auth_token accepts matching token"
assert_eq "False" "${auth_mismatch}" "verify_auth_token rejects mismatched token"
assert_eq "False" "${auth_missing}" "verify_auth_token rejects missing token when expected token is configured"

# 5. Test Apple .mobileconfig XML Plist builder
mobileconfig_info="$(python3 -c "
import sys, plistlib
sys.path.insert(0, '${REPO_ROOT}/lib/web')
from server import build_apple_mobileconfig
raw = build_apple_mobileconfig('${HOMECA_DIR}')
pl = plistlib.loads(raw)
types = [p['PayloadType'] for p in pl['PayloadContent']]
ids = [p['PayloadIdentifier'] for p in pl['PayloadContent']]
print(f\"{pl['PayloadType']}|{len(pl['PayloadContent'])}|{','.join(types)}|{','.join(ids)}\")
")"

assert_contains "${mobileconfig_info}" "Configuration|2|com.apple.security.root,com.apple.security.pkcs1|" "build_apple_mobileconfig embeds Root CA (com.apple.security.root) and Active Intermediate CA (com.apple.security.pkcs1) while excluding PendingCSR"
assert_contains "${mobileconfig_info}" "arpa.home.homeca.cert.root,arpa.home.homeca.cert.int-unit" "build_apple_mobileconfig assigns deterministic PayloadIdentifiers"

finish_tests
