#!/usr/bin/env bash
# Main automated test runner for HomeCA (Bash)

set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOTAL_SUITES=0
FAILED_SUITES=0

Filter="${1:-}"

printf "========================================\n"
printf "Running HomeCA Automated Test Suite\n"
printf "========================================\n"

shopt -s nullglob
test_files=(
  "${TESTS_DIR}"/unit/test_*.sh
  "${TESTS_DIR}"/contract/test_*.sh
  "${TESTS_DIR}"/integration/test_*.sh
)

if [[ ${#test_files[@]} -eq 0 ]]; then
  printf "No test files found under %s\n" "${TESTS_DIR}"
  exit 1
fi

for test_file in "${test_files[@]}"; do
  if [[ -n "${Filter}" && "${test_file}" != *"${Filter}"* ]]; then
    continue
  fi
  TOTAL_SUITES=$((TOTAL_SUITES + 1))
  rel_name="${test_file#${TESTS_DIR}/}"
  printf "\n---> Suite: %s\n" "${rel_name}"
  if bash "${test_file}"; then
    printf "✓ Suite Passed: %s\n" "${rel_name}"
  else
    printf "✗ Suite FAILED: %s\n" "${rel_name}" >&2
    FAILED_SUITES=$((FAILED_SUITES + 1))
  fi
done

printf "\n========================================\n"
printf "Test Suites Summary: %d run, %d failed\n" "${TOTAL_SUITES}" "${FAILED_SUITES}"
printf "========================================\n"

if [[ "${FAILED_SUITES}" -gt 0 ]]; then
  exit 1
fi
exit 0
