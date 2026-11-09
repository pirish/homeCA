#!/usr/bin/env bash
# Contract tests for User Story 1 (T012): Root & Intermediate CA CLI flags and exit codes

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

# 1. Missing required --cn in non-interactive mode must exit with code 2
assert_exit_code 2 "root init without --cn fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive root init

# 2. Initialize Root CA successfully
assert_exit_code 0 "root init with --cn succeeds" \
  "${HOMECA_BIN}" --non-interactive root init --cn "Contract Root CA" --no-encrypt

# 3. Duplicate Root CA without --force must exit with code 3
assert_exit_code 3 "duplicate root init without --force fails with exit code 3" \
  "${HOMECA_BIN}" --non-interactive root init --cn "Contract Root CA" --no-encrypt

# 4. Intermediate CA init with pathlen:0
assert_exit_code 0 "intermediate init with pathlen:0 succeeds" \
  "${HOMECA_BIN}" --non-interactive intermediate init --name "int-leaf-only" --cn "Leaf Only CA" --pathlen 0 --no-encrypt

# 5. Attempting to create a series subordinate intermediate under a pathlen:0 parent must exit with code 2
assert_exit_code 2 "series intermediate under pathlen:0 parent fails with exit code 2" \
  "${HOMECA_BIN}" --non-interactive intermediate init --name "int-sub-illegal" --cn "Illegal Sub CA" --parent "int-leaf-only" --no-encrypt

# 6. Offline Root CA private key missing without --offline-csr must exit with code 4
mv "${HOMECA_DIR}/root/private/ca.key.pem" "${HOMECA_DIR}/root/private/ca.key.pem.offline"
assert_exit_code 4 "intermediate init when Root CA key is offline fails with exit code 4" \
  "${HOMECA_BIN}" --non-interactive intermediate init --name "int-needs-root" --cn "Needs Root CA" --no-encrypt
mv "${HOMECA_DIR}/root/private/ca.key.pem.offline" "${HOMECA_DIR}/root/private/ca.key.pem"

finish_tests
