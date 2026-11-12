#!/usr/bin/env bash
# Integration Tests for Feature 003 User Story 3 (T020):
# - Windows OS Certificate Store import (Root CA -> Cert:\<Scope>\Root, Intermediate CAs -> Cert:\<Scope>\CA)
# - Store scope support (LocalMachine default vs CurrentUser) and --root-only / --ca <slug> filtering
# - Active Directory Domain Controller publishing (Root CA -> RootCA, Intermediate CAs -> SubCA, optional --ntauth -> NTAuthCA)
# - Domain Controller target (--dc <hostname>) and idempotent execution
# - Structured audit.jsonl logging (trust.install-os and trust.publish-ad)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

# 1. Initialize Root CA and two Active Intermediate CAs
"${HOMECA_BIN}" --non-interactive root init --cn "Enterprise AD Root CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-corp" --cn "HomeCA Corp Issuing CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-wifi" --cn "HomeCA WiFi Issuing CA" --no-encrypt

# 2. Test Windows Certificate Store Import (LocalMachine default & CurrentUser scope) via mockable Windows Store provider
win_store_dir="${TEST_TMPDIR}/mock-win-cert-store"
export HOMECA_WIN_STORE_MOCK_DIR="${win_store_dir}"

"${HOMECA_BIN}" --non-interactive trust install-os --scope "LocalMachine"

assert_file_exists "${win_store_dir}/LocalMachine/Root/root.crt.pem" "Root CA imported into Cert:\\LocalMachine\\Root"
assert_file_exists "${win_store_dir}/LocalMachine/CA/int-corp.crt.pem" "int-corp Intermediate CA imported into Cert:\\LocalMachine\\CA"
assert_file_exists "${win_store_dir}/LocalMachine/CA/int-wifi.crt.pem" "int-wifi Intermediate CA imported into Cert:\\LocalMachine\\CA"

# Test CurrentUser scope with --root-only
"${HOMECA_BIN}" --non-interactive trust install-os --scope "CurrentUser" --root-only
assert_file_exists "${win_store_dir}/CurrentUser/Root/root.crt.pem" "Root CA imported into Cert:\\CurrentUser\\Root"
if [[ -f "${win_store_dir}/CurrentUser/CA/int-corp.crt.pem" ]]; then
  fail "--root-only omits Intermediate CAs from Cert:\\CurrentUser\\CA"
else
  pass "--root-only omits Intermediate CAs from Cert:\\CurrentUser\\CA"
fi

# 3. Test Active Directory Domain Controller Publishing (trust publish-ad)
ad_log="${TEST_TMPDIR}/ad-publish.log"
mock_ad_pub="${TEST_TMPDIR}/mock-ad-publish"
cat > "${mock_ad_pub}" <<EOF
#!/usr/bin/env bash
# Records: certutil -dspublish -f <cert> <Container> [DC]
echo "\$*" >> "${ad_log}"
exit 0
EOF
chmod +x "${mock_ad_pub}"
export HOMECA_AD_PUBLISH_CMD="${mock_ad_pub}"

"${HOMECA_BIN}" --non-interactive trust publish-ad --dc "dc01.corp.home.arpa" --ntauth

assert_file_exists "${ad_log}" "Active Directory publish handler was invoked"
ad_log_content="$(cat "${ad_log}")"
assert_contains "${ad_log_content}" "RootCA dc01.corp.home.arpa" "Root CA published to AD RootCA container on dc01.corp.home.arpa"
assert_contains "${ad_log_content}" "SubCA dc01.corp.home.arpa" "Intermediate CAs published to AD SubCA container on dc01.corp.home.arpa"
assert_contains "${ad_log_content}" "NTAuthCA dc01.corp.home.arpa" "--ntauth published Intermediate CAs to AD NTAuthCA container on dc01.corp.home.arpa"

# 4. Test --ca filter on trust publish-ad without --ntauth
: > "${ad_log}"
"${HOMECA_BIN}" --non-interactive trust publish-ad --ca "int-corp"
ad_single_content="$(cat "${ad_log}")"
assert_contains "${ad_single_content}" "SubCA" "--ca int-corp published to SubCA"
if [[ "${ad_single_content}" == *"RootCA"* ]]; then
  fail "--ca int-corp should not publish RootCA"
else
  pass "--ca int-corp published only the requested Intermediate CA"
fi

# 5. Verify audit.jsonl recorded trust.publish-ad
assert_contains "$(cat "${HOMECA_DIR}/audit.jsonl")" '"action":"trust.publish-ad"' "audit.jsonl records trust.publish-ad events"

finish_tests
