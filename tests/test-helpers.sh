#!/usr/bin/env bash
# Shared TAP test assertions and workspace fixtures for HomeCA Bash tests

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOMECA_BIN="${REPO_ROOT}/bin/homeca"

TEST_COUNT=0
FAIL_COUNT=0
TEST_TMPDIR=""

setup_test_workspace() {
  TEST_TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/homeca-test.XXXXXX")"
  export HOMECA_DIR="${TEST_TMPDIR}/ca-workspace"
  export HOMECA_NON_INTERACTIVE=1
  export HOMECA_NO_GUM=1
}

teardown_test_workspace() {
  if [[ -n "${TEST_TMPDIR:-}" && -d "${TEST_TMPDIR}" ]]; then
    rm -rf "${TEST_TMPDIR}"
  fi
}

pass() {
  local msg="$1"
  TEST_COUNT=$((TEST_COUNT + 1))
  printf "ok %d - %s\n" "${TEST_COUNT}" "${msg}"
}

fail() {
  local msg="$1"
  local detail="${2:-}"
  TEST_COUNT=$((TEST_COUNT + 1))
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf "not ok %d - %s\n" "${TEST_COUNT}" "${msg}"
  if [[ -n "${detail}" ]]; then
    printf "  # %s\n" "${detail}" >&2
  fi
}

assert_eq() {
  local expected="$1"
  local actual="$2"
  local msg="$3"
  if [[ "${expected}" == "${actual}" ]]; then
    pass "${msg}"
  else
    fail "${msg}" "expected '${expected}', got '${actual}'"
  fi
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local msg="$3"
  if [[ "${haystack}" == *"${needle}"* ]]; then
    pass "${msg}"
  else
    fail "${msg}" "expected output to contain '${needle}', got '${haystack}'"
  fi
}

assert_file_exists() {
  local path="$1"
  local msg="${2:-File exists: ${path}}"
  if [[ -f "${path}" ]]; then
    pass "${msg}"
  else
    fail "${msg}" "missing file: ${path}"
  fi
}

assert_file_mode() {
  local path="$1"
  local expected_mode="$2"
  local msg="${3:-File ${path} has mode ${expected_mode}}"
  if [[ ! -e "${path}" ]]; then
    fail "${msg}" "file does not exist: ${path}"
    return
  fi
  local actual_mode
  actual_mode="$(stat -c '%a' "${path}" 2>/dev/null || stat -f '%Lp' "${path}")"
  # Normalize to 3 or 4 digits
  actual_mode="${actual_mode#${actual_mode%???}}"
  expected_mode="${expected_mode#${expected_mode%???}}"
  if [[ "${actual_mode}" == "${expected_mode}" ]]; then
    pass "${msg}"
  else
    fail "${msg}" "expected mode ${expected_mode}, got ${actual_mode} on ${path}"
  fi
}

assert_exit_code() {
  local expected_code="$1"
  local msg="$2"
  shift 2
  set +e
  local output
  output="$("$@" 2>&1)"
  local actual_code=$?
  set -e
  if [[ "${actual_code}" -eq "${expected_code}" ]]; then
    pass "${msg}"
  else
    fail "${msg}" "expected exit code ${expected_code}, got ${actual_code}. Output: ${output}"
  fi
}

finish_tests() {
  printf "1..%d\n" "${TEST_COUNT}"
  if [[ "${FAIL_COUNT}" -gt 0 ]]; then
    printf "# FAILED %d of %d assertions\n" "${FAIL_COUNT}" "${TEST_COUNT}" >&2
    return 1
  fi
  printf "# PASSED all %d assertions\n" "${TEST_COUNT}"
  return 0
}
