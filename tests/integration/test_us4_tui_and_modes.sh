#!/usr/bin/env bash
# Integration & contract tests for User Story 4 (T033): CLI vs TUI mode switching, gum detection, and native fallback

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

# 1. Verify UI adapter functions and gum / native fallback detection
if [[ ! -f "${REPO_ROOT}/lib/bash/ui.sh" ]]; then
  fail "lib/bash/ui.sh exists" "file missing"
  finish_tests
fi

# shellcheck source=../../lib/bash/common.sh
source "${REPO_ROOT}/lib/bash/common.sh"
# shellcheck source=../../lib/bash/ui.sh
source "${REPO_ROOT}/lib/bash/ui.sh"

# 2. Test --no-gum forces native fallback even when gum is installed on host
export HOMECA_NO_GUM=1
if ui_has_gum; then
  fail "HOMECA_NO_GUM=1 disables gum backend" "ui_has_gum returned true"
else
  pass "HOMECA_NO_GUM=1 disables gum backend and activates native fallback"
fi

# 3. Test native fallback input and choice reading from piped input
val="$(printf "Custom Value\n" | ui_input_native "Enter Name" "Default Value")"
assert_eq "Custom Value" "${val}" "ui_input_native reads provided line from stdin"

default_val="$(printf "\n" | ui_input_native "Enter Name" "Fallback Default")"
assert_eq "Fallback Default" "${default_val}" "ui_input_native uses default value on empty input"

choice_val="$(printf "2\n" | ui_choose_native "Select Item" "Option One" "Option Two" "Option Three")"
assert_eq "Option Two" "${choice_val}" "ui_choose_native selects option by number"

# 4. Test full interactive TUI menu loop driving Root CA init + Intermediate CA init + Exit via native fallback
export HOMECA_NON_INTERACTIVE=0
export HOMECA_NO_GUM=1

# Menu flow:
# 1) Initialize Root CA -> CN: "TUI Root CA" -> Org: "TUI Org" -> Country: "US"
# 2) Create Intermediate CA -> Name: "int-tui" -> CN: "TUI Intermediate CA" -> Parent: "root" -> Pathlen: "0"
# 7) Exit
tui_input="$(cat <<'EOF'
1
TUI Root CA
TUI Org
US
2
int-tui
TUI Intermediate CA
root
0
7
EOF
)"

printf "%s\n" "${tui_input}" | "${HOMECA_BIN}" --no-gum tui >/dev/null 2>&1
assert_file_exists "${HOMECA_DIR}/root/certs/ca.crt.pem" "Interactive TUI (native fallback) initialized Root CA"
assert_file_exists "${HOMECA_DIR}/intermediates/int-tui/certs/intermediate.crt.pem" "Interactive TUI (native fallback) created Intermediate CA"

# 5. Test Feature 002 TUI workflow: Export Intermediate CA for External Issuer / cert-manager (option 8)
tui_export_dir="${TEST_TMPDIR}/tui-export-k8s"
tui_export_input="$(cat <<EOF
8
1
${tui_export_dir}
y
1
cert-manager
7
EOF
)"
printf "%s\n" "${tui_export_input}" | "${HOMECA_BIN}" --no-gum tui >/dev/null 2>&1
assert_file_exists "${tui_export_dir}/cert-manager-issuer.yaml" "Interactive TUI exported cert-manager-issuer.yaml"

finish_tests
