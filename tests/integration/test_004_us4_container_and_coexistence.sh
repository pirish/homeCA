#!/usr/bin/env bash
# Integration tests for Feature 004 User Story 4 (T018):
# Containerized Deployment with Mounted Workspace Volume & CLI/TUI Coexistence

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
SERVER_PID=""
cleanup() {
  if [[ -n "${SERVER_PID}" ]]; then
    kill "${SERVER_PID}" >/dev/null 2>&1 || true
    wait "${SERVER_PID}" >/dev/null 2>&1 || true
  fi
  teardown_test_workspace
}
trap cleanup EXIT

# 1. Verify Dockerfile, compose.yaml, and .dockerignore exist and configure /var/lib/homeca volume + port 8080
assert_file_exists "${REPO_ROOT}/Dockerfile" "Dockerfile exists at repository root"
assert_file_exists "${REPO_ROOT}/compose.yaml" "compose.yaml exists at repository root"
assert_file_exists "${REPO_ROOT}/.dockerignore" ".dockerignore exists at repository root"

dockerfile_text="$(cat "${REPO_ROOT}/Dockerfile")"
assert_contains "${dockerfile_text}" "HOMECA_DIR=/var/lib/homeca" "Dockerfile sets HOMECA_DIR=/var/lib/homeca"
assert_contains "${dockerfile_text}" "EXPOSE 8080" "Dockerfile exposes port 8080"
assert_contains "${dockerfile_text}" "python3" "Dockerfile installs python3"

compose_text="$(cat "${REPO_ROOT}/compose.yaml")"
assert_contains "${compose_text}" ":/var/lib/homeca" "compose.yaml mounts workspace volume at /var/lib/homeca"
assert_contains "${compose_text}" "8080:8080" "compose.yaml maps port 8080:8080"

# 2. Initialize workspace via CLI, start Web/API server, and execute concurrent CLI + API operations
"${HOMECA_BIN}" --non-interactive root init --cn "Coexistence Root CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-shared" --cn "Coexistence Int CA" --no-encrypt

PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
"${HOMECA_BIN}" serve --host 127.0.0.1 --port "${PORT}" >"${TEST_TMPDIR}/server.log" 2>&1 &
SERVER_PID=$!

for _ in $(seq 1 30); do
  if curl -s "http://127.0.0.1:${PORT}/api/v1/health" >/dev/null 2>&1; then
    break
  fi
  sleep 0.1
done
BASE_URL="http://127.0.0.1:${PORT}"

# 3. Issue certificates concurrently via CLI and REST API against the same $HOMECA_DIR workspace
(
  "${HOMECA_BIN}" --non-interactive cert create \
    --ca "int-shared" \
    --name "cli-node-1.home.arpa" \
    --cn "cli-node-1.home.arpa" \
    --san "DNS:cli-node-1.home.arpa" >/dev/null
) &
PID_CLI_1=$!

(
  curl -s -X POST "${BASE_URL}/api/v1/certs" \
    -H "Content-Type: application/json" \
    -d '{"ca":"int-shared","name":"api-node-1.home.arpa","cn":"api-node-1.home.arpa","san":"DNS:api-node-1.home.arpa"}' >/dev/null
) &
PID_API_1=$!

(
  "${HOMECA_BIN}" --non-interactive cert create \
    --ca "int-shared" \
    --name "cli-node-2.home.arpa" \
    --cn "cli-node-2.home.arpa" \
    --san "DNS:cli-node-2.home.arpa" >/dev/null
) &
PID_CLI_2=$!

(
  curl -s -X POST "${BASE_URL}/api/v1/certs" \
    -H "Content-Type: application/json" \
    -d '{"ca":"int-shared","name":"api-node-2.home.arpa","cn":"api-node-2.home.arpa","san":"DNS:api-node-2.home.arpa"}' >/dev/null
) &
PID_API_2=$!

wait "${PID_CLI_1}" "${PID_API_1}" "${PID_CLI_2}" "${PID_API_2}"

# 4. Verify all 4 concurrent certificates exist in both CLI (`renew status`) and API (`GET /api/v1/certs`)
cli_count="$("${HOMECA_BIN}" --json renew status | jq 'length')"
api_count="$(curl -s "${BASE_URL}/api/v1/certs" | jq 'length')"
unique_serials="$(jq -r '.items[].serial' "${HOMECA_DIR}/inventory.json" | sort -u | wc -l | tr -d ' ')"

assert_eq "4" "${cli_count}" "CLI sees all 4 concurrently issued certificates"
assert_eq "4" "${api_count}" "REST API sees all 4 concurrently issued certificates"
assert_eq "4" "${unique_serials}" "All 4 concurrent certificates received unique serial numbers without collision"

finish_tests
