#!/usr/bin/env bash
# Contract tests for User Story 2 (T020): cert create & cert export-chain CLI validation and exit codes

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

"${HOMECA_BIN}" --non-interactive root init --cn "US2 Root CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-active" --cn "US2 Active Int" --days 365 --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-pending" --cn "US2 Pending Int" --offline-csr --no-encrypt

# 1. Missing required flags (--ca or --cn) in non-interactive mode must fail with exit code 2
assert_exit_code 2 "cert create without --ca fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive cert create --cn "web.home.arpa"

# 2. Issuing against a non-active (PendingCSR) Intermediate CA must fail with exit code 2
assert_exit_code 2 "cert create against PendingCSR intermediate fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive cert create --ca "int-pending" --cn "web.home.arpa"

# 3. Malformed SAN entry must fail with exit code 2
assert_exit_code 2 "cert create with invalid SAN entry fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive cert create --ca "int-active" --cn "web.home.arpa" --san "BAD_SAN:web.home.arpa"

# 4. Requested leaf validity exceeding issuing Intermediate CA validity must fail with exit code 2
assert_exit_code 2 "cert create with validity exceeding intermediate CA fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive cert create --ca "int-active" --cn "web.home.arpa" --days 800

finish_tests
