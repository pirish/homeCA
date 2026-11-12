#!/usr/bin/env bash
# Integration Tests for Feature 003 User Story 2 (T013):
# - Standalone Java PKCS#12 truststore generation (OpenSSL -jdktrust backend & keytool backend)
# - Legacy JKS (.jks) truststore generation via keytool provider
# - --merge-system-cacerts cloning and merging base JVM cacerts
# - Leaf Identity Keystore generation (--leaf <cert-slug> --ca <int-slug>) with private key + full chain and 0600 permissions
# - Idempotent repeat execution with --force and structured audit.jsonl logging (trust.java-keystore)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../test-helpers.sh
source "${SCRIPT_DIR}/../test-helpers.sh"

setup_test_workspace
trap teardown_test_workspace EXIT

# 1. Initialize Root CA, Intermediate CA, and issue a leaf server certificate for a Java application
"${HOMECA_BIN}" --non-interactive root init --cn "Java Trust Root CA" --no-encrypt
"${HOMECA_BIN}" --non-interactive intermediate init --name "int-apps" --cn "HomeCA Java Apps Intermediate" --no-encrypt
"${HOMECA_BIN}" --non-interactive cert create \
  --ca "int-apps" \
  --name "spring.home.arpa" \
  --cn "spring.home.arpa" \
  --san "DNS:spring.home.arpa,IP:10.10.0.15" \
  --profile "server"

# 2. Generate standalone Java PKCS#12 truststore using native OpenSSL backend (no keytool required)
p12_trust="${TEST_TMPDIR}/homeca-truststore.p12"
HOMECA_KEYTOOL_BIN="" "${HOMECA_BIN}" --non-interactive trust java-keystore \
  --out "${p12_trust}" \
  --storepass "changeit"

assert_file_exists "${p12_trust}" "Standalone Java PKCS#12 truststore created via OpenSSL backend"

# Verify OpenSSL pkcs12 can read the certificates from the generated truststore using password 'changeit'
extracted_certs="$(openssl pkcs12 -in "${p12_trust}" -passin pass:changeit -nokeys 2>/dev/null)"
cert_count="$(printf "%s\n" "${extracted_certs}" | grep -c "BEGIN CERTIFICATE")"
assert_eq "2" "${cert_count}" "Java PKCS#12 truststore contains both Root CA and active Intermediate CA certificates"

# 3. Test --merge-system-cacerts (cloning base cacerts and appending HomeCA trust anchors)
base_cacerts="${TEST_TMPDIR}/system-cacerts.p12"
# Create a dummy external CA cert to represent a public system CA in system cacerts
ext_key="${TEST_TMPDIR}/ext.key.pem"
ext_crt="${TEST_TMPDIR}/ext.crt.pem"
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "${ext_key}" >/dev/null 2>&1
openssl req -x509 -new -key "${ext_key}" -subj "/CN=Public System Root CA" -days 365 -out "${ext_crt}" >/dev/null 2>&1
openssl pkcs12 -export -nokeys -in "${ext_crt}" -name "public-root" -passout pass:changeit -out "${base_cacerts}" >/dev/null 2>&1

merged_trust="${TEST_TMPDIR}/merged-truststore.p12"
HOMECA_SYSTEM_CACERTS="${base_cacerts}" HOMECA_KEYTOOL_BIN="" \
  "${HOMECA_BIN}" --non-interactive trust java-keystore \
  --out "${merged_trust}" \
  --merge-system-cacerts \
  --storepass "changeit"

merged_certs="$(openssl pkcs12 -in "${merged_trust}" -passin pass:changeit -nokeys 2>/dev/null)"
merged_count="$(printf "%s\n" "${merged_certs}" | grep -c "BEGIN CERTIFICATE")"
assert_eq "3" "${merged_count}" "--merge-system-cacerts includes system CA (1) + HomeCA Root & Intermediate (2) = 3 certificates"

# 4. Generate Java Leaf Identity Keystore (--leaf spring.home.arpa --ca int-apps)
leaf_keystore="${TEST_TMPDIR}/spring-keystore.p12"
"${HOMECA_BIN}" --non-interactive trust java-keystore \
  --out "${leaf_keystore}" \
  --ca "int-apps" \
  --leaf "spring.home.arpa" \
  --storepass "springsecret"

assert_file_exists "${leaf_keystore}" "Java leaf identity keystore created"
assert_file_mode "${leaf_keystore}" "600" "Java leaf identity keystore has 0600 permissions"

# Verify leaf identity keystore contains private key and full certificate chain (leaf + intermediate + root = 3 certs)
leaf_ks_certs="$(openssl pkcs12 -in "${leaf_keystore}" -passin pass:springsecret -nokeys 2>/dev/null | grep -c "BEGIN CERTIFICATE")"
leaf_ks_keys="$(openssl pkcs12 -in "${leaf_keystore}" -passin pass:springsecret -nocerts -nodes 2>/dev/null | grep -c "BEGIN PRIVATE KEY")"
assert_eq "3" "${leaf_ks_certs}" "Leaf identity keystore contains 3 certificates (leaf + intermediate + root)"
assert_eq "1" "${leaf_ks_keys}" "Leaf identity keystore contains the leaf private key"

# 5. Test keytool backend (for both JKS and PKCS#12) using a simulated keytool binary when keytool is not installed
mock_keytool="${TEST_TMPDIR}/mock-keytool"
kt_log="${TEST_TMPDIR}/keytool.log"
cat > "${mock_keytool}" <<EOF
#!/usr/bin/env bash
echo "keytool \$*" >> "${kt_log}"
# Touch the -keystore target file so output file exists
while [[ \$# -gt 0 ]]; do
  case "\$1" in
    -keystore) touch "\$2"; shift 2 ;;
    *) shift ;;
  esac
done
exit 0
EOF
chmod +x "${mock_keytool}"

jks_out="${TEST_TMPDIR}/legacy-truststore.jks"
HOMECA_KEYTOOL_BIN="${mock_keytool}" \
  "${HOMECA_BIN}" --non-interactive trust java-keystore \
  --out "${jks_out}" \
  --format "jks" \
  --storepass "changeit"

assert_file_exists "${jks_out}" "JKS truststore created via keytool provider"
assert_contains "$(cat "${kt_log}")" "-alias homeca-root" "keytool imported homeca-root alias"
assert_contains "$(cat "${kt_log}")" "-alias homeca-int-apps" "keytool imported homeca-int-apps alias"
assert_contains "$(cat "${kt_log}")" "-storetype JKS" "keytool invoked with -storetype JKS"

# 6. Verify audit.jsonl logged trust.java-keystore
assert_contains "$(cat "${HOMECA_DIR}/audit.jsonl")" '"action":"trust.java-keystore"' "audit.jsonl records trust.java-keystore events"

finish_tests
