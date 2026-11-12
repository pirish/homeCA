#!/usr/bin/env bash
# Integration tests for Feature 004 User Story 3 (T016):
# Mobile Device (Android & iOS/iPadOS) Trust Onboarding Endpoint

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

# 1. Initialize Root CA and two Active Intermediate CAs
"${HOMECA_BIN}" --non-interactive root init --cn "Mobile Trust Root CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-apps" --cn "Mobile Apps Intermediate CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-media" --cn "Mobile Media Intermediate CA" --no-encrypt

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

# 2. Verify /enroll HTML page contains iOS, Android, and QR code onboarding elements
enroll_html="$(curl -s "${BASE_URL}/enroll")"
assert_contains "${enroll_html}" "/enroll/ios.mobileconfig" "Onboarding page links to iOS .mobileconfig profile"
assert_contains "${enroll_html}" "/enroll/android/root.crt" "Onboarding page links to Android Root CA .crt"
assert_contains "${enroll_html}" "/enroll/android/int-apps.crt" "Onboarding page links to Android int-apps .crt"
assert_contains "${enroll_html}" "/enroll/qr.svg" "Onboarding page embeds SVG QR code"

# 3. Download and validate Apple .mobileconfig profile (Root CA + 2 Intermediate CAs = 3 payloads)
curl -s -o "${TEST_TMPDIR}/homeca.mobileconfig" "${BASE_URL}/enroll/ios.mobileconfig"
plist_check="$(python3 -c "
import plistlib, subprocess, tempfile
with open('${TEST_TMPDIR}/homeca.mobileconfig', 'rb') as f:
    pl = plistlib.load(f)
assert pl['PayloadType'] == 'Configuration'
items = pl['PayloadContent']
# Verify each embedded DER certificate parses cleanly with openssl x509 -inform DER
subjects = []
for item in items:
    p = subprocess.run(['openssl', 'x509', '-inform', 'DER', '-noout', '-subject'], input=item['PayloadContent'], capture_output=True, check=True)
    subjects.append(p.stdout.decode().strip())
print(f'{len(items)}|' + ';'.join(subjects))
")"

assert_contains "${plist_check}" "3|" "Downloaded .mobileconfig contains 3 valid DER certificate payloads (Root + 2 Intermediates)"
assert_contains "${plist_check}" "Mobile Trust Root CA" "Downloaded .mobileconfig DER payload verified for Root CA"
assert_contains "${plist_check}" "Mobile Apps Intermediate CA" "Downloaded .mobileconfig DER payload verified for int-apps"
assert_contains "${plist_check}" "Mobile Media Intermediate CA" "Downloaded .mobileconfig DER payload verified for int-media"

# 4. Download and validate Android CA certificates (/enroll/android/root.crt, int-apps.crt, bundle.crt)
curl -s -o "${TEST_TMPDIR}/android-root.crt" "${BASE_URL}/enroll/android/root.crt"
root_subj="$(openssl x509 -in "${TEST_TMPDIR}/android-root.crt" -noout -subject)"
assert_contains "${root_subj}" "Mobile Trust Root CA" "Android root.crt is a valid X.509 certificate"

curl -s -o "${TEST_TMPDIR}/android-int-apps.crt" "${BASE_URL}/enroll/android/int-apps.crt"
int_subj="$(openssl x509 -in "${TEST_TMPDIR}/android-int-apps.crt" -noout -subject)"
assert_contains "${int_subj}" "Mobile Apps Intermediate CA" "Android int-apps.crt is a valid X.509 certificate"

bundle_count="$(curl -s "${BASE_URL}/enroll/android/bundle.crt" | grep -c "BEGIN CERTIFICATE" || true)"
assert_eq "3" "${bundle_count}" "Android bundle.crt contains all 3 CA certificates"

# 5. Verify SVG QR code endpoint renders valid SVG
qr_svg="$(curl -s "${BASE_URL}/enroll/qr.svg")"
assert_contains "${qr_svg}" "<svg" "GET /enroll/qr.svg returns SVG markup"
assert_contains "${qr_svg}" "</svg>" "GET /enroll/qr.svg closes SVG tag"

finish_tests
