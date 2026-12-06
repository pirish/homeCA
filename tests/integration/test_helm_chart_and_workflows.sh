#!/usr/bin/env bash
# Integration tests for HomeCA Kubernetes Helm Chart, Dockerfile hardening, and GitHub Actions workflows.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

CHART_DIR="${REPO_ROOT}/charts/homeca"

# 1. Verify Dockerfile includes templates/, non-root user, and healthcheck
dockerfile_text="$(cat "${REPO_ROOT}/Dockerfile")"
assert_contains "${dockerfile_text}" "COPY templates/ /opt/homeca/templates/" "Dockerfile copies templates/ into image"
assert_contains "${dockerfile_text}" "USER 1000:1000" "Dockerfile runs as non-root user"
assert_contains "${dockerfile_text}" "/api/v1/health" "Dockerfile defines healthcheck against /api/v1/health"

# 1b. Verify symlinked homeca entrypoint resolves repo root & templates (matches /usr/local/bin/homeca in container)
setup_test_workspace
trap teardown_test_workspace EXIT
SYMLINK_BIN="${TEST_TMPDIR}/homeca-link"
ln -s "${REPO_ROOT}/bin/homeca" "${SYMLINK_BIN}"
assert_exit_code 0 "Symlinked homeca binary runs root init successfully" \
  "${SYMLINK_BIN}" --non-interactive root init --cn "Symlink Test Root CA" --no-encrypt
assert_exit_code 0 "Symlinked homeca binary runs intermediate init successfully" \
  "${SYMLINK_BIN}" --non-interactive intermediate init --name "int-sym" --cn "Symlink Test Int CA" --no-encrypt

# 2. Verify Helm chart files exist
assert_file_exists "${CHART_DIR}/Chart.yaml" "Chart.yaml exists"
assert_file_exists "${CHART_DIR}/values.yaml" "values.yaml exists"
assert_file_exists "${CHART_DIR}/values.schema.json" "values.schema.json exists"
assert_file_exists "${CHART_DIR}/templates/deployment.yaml" "deployment.yaml template exists"
assert_file_exists "${CHART_DIR}/templates/service.yaml" "service.yaml template exists"
assert_file_exists "${CHART_DIR}/templates/pvc.yaml" "pvc.yaml template exists"
assert_file_exists "${CHART_DIR}/templates/secret.yaml" "secret.yaml template exists"
assert_file_exists "${CHART_DIR}/templates/ingress.yaml" "ingress.yaml template exists"
assert_file_exists "${CHART_DIR}/templates/networkpolicy.yaml" "networkpolicy.yaml template exists"
assert_file_exists "${CHART_DIR}/templates/tests/test-connection.yaml" "Helm test pod template exists"

# 3. Verify GitHub Actions workflows exist and configure Docker + Helm publishing
assert_file_exists "${REPO_ROOT}/.github/workflows/ci.yml" "CI workflow exists"
assert_file_exists "${REPO_ROOT}/.github/workflows/release.yml" "Release workflow exists"

release_wf="$(cat "${REPO_ROOT}/.github/workflows/release.yml")"
assert_contains "${release_wf}" "docker/build-push-action" "Release workflow builds and pushes Docker images"
assert_contains "${release_wf}" "linux/amd64,linux/arm64" "Release workflow builds multi-arch images"
assert_contains "${release_wf}" "helm package charts/homeca" "Release workflow packages the Helm chart"
assert_contains "${release_wf}" "helm push" "Release workflow pushes the Helm chart to GHCR OCI"

# 4. Run Helm lint, schema, and template rendering assertions when helm CLI is installed
if command -v helm >/dev/null 2>&1; then
  assert_exit_code 0 "helm lint --strict passes on charts/homeca" helm lint --strict "${CHART_DIR}"

  default_manifest="$(helm template homeca "${CHART_DIR}")"
  assert_contains "${default_manifest}" "kind: Deployment" "Default render includes Deployment"
  assert_contains "${default_manifest}" "type: Recreate" "Default Deployment uses Recreate strategy for RWO PVC"
  assert_contains "${default_manifest}" "kind: PersistentVolumeClaim" "Default render includes PVC"
  assert_contains "${default_manifest}" "readOnlyRootFilesystem: true" "Default container enables readOnlyRootFilesystem"
  assert_contains "${default_manifest}" "path: /api/v1/health" "Default Deployment configures /api/v1/health probes"
  assert_contains "${default_manifest}" "mountPath: /tmp" "Default Deployment mounts writable /tmp emptyDir"

  full_manifest="$(helm template homeca "${CHART_DIR}" \
    --set homeca.auth.apiToken=my-secret-token \
    --set homeca.passphrase.existingSecret=ca-passphrase \
    --set ingress.enabled=true \
    --set ingress.className=traefik \
    --set networkPolicy.enabled=true \
    --set service.type=NodePort \
    --set service.nodePort=30880)"
  assert_contains "${full_manifest}" "kind: Secret" "Auth token option renders Secret"
  assert_contains "${full_manifest}" "checksum/secret:" "Deployment annotates checksum/secret when managing auth Secret"
  assert_contains "${full_manifest}" "name: HOMECA_API_TOKEN" "Deployment injects HOMECA_API_TOKEN env var"
  assert_contains "${full_manifest}" "name: HOMECA_PASSPHRASE_FILE" "Deployment injects HOMECA_PASSPHRASE_FILE env var"
  assert_contains "${full_manifest}" "kind: Ingress" "Ingress template renders when enabled"
  assert_contains "${full_manifest}" "kind: NetworkPolicy" "NetworkPolicy template renders when enabled"
  assert_contains "${full_manifest}" "nodePort: 30880" "Service renders configured nodePort"

  ephemeral_manifest="$(helm template homeca "${CHART_DIR}" \
    --set persistence.enabled=false \
    --set homeca.auth.existingSecret=external-token-secret)"
  assert_contains "${ephemeral_manifest}" "name: external-token-secret" "Deployment references existingSecret for API token"
  if [[ "${ephemeral_manifest}" == *"kind: PersistentVolumeClaim"* ]]; then
    fail "PVC is omitted when persistence.enabled=false"
  else
    pass "PVC is omitted when persistence.enabled=false"
  fi
  if [[ "${ephemeral_manifest}" == *"kind: Secret"* ]]; then
    fail "Managed Secret is omitted when existingSecret is provided"
  else
    pass "Managed Secret is omitted when existingSecret is provided"
  fi

  assert_exit_code 1 "values.schema.json rejects invalid service.type" \
    helm template homeca "${CHART_DIR}" --set service.type=InvalidType
fi

finish_tests
