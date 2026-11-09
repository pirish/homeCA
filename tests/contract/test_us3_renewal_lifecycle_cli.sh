#!/usr/bin/env bash
# Contract tests for User Story 3 (T026): cert list, renew status, cert renew, and cert revoke

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

"${HOMECA_BIN}" --non-interactive root init --cn "US3 Root CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-main" --cn "US3 Int CA" --no-encrypt

# 1. cert renew without --name in non-interactive mode must fail with exit code 2
assert_exit_code 2 "cert renew without --name fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive cert renew --ca "int-main"

# 2. cert renew for non-existent certificate must fail with exit code 2
assert_exit_code 2 "cert renew for unknown cert fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive cert renew --ca "int-main" --name "missing.home.arpa"

# 3. cert revoke without --ca or --name must fail with exit code 2
assert_exit_code 2 "cert revoke without --name fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive cert revoke --ca "int-main"

# 4. renew status succeeds on empty inventory
assert_exit_code 0 "renew status succeeds on empty inventory" \
  "${HOMECA_BIN}" --non-interactive renew status

finish_tests
