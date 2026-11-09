#!/usr/bin/env bash
# Common utilities for HomeCA (Bash)

HOMECA_ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOMECA_TEMPLATES_DIR="${HOMECA_ROOT_DIR}/templates"

# Exit codes per contracts/cli-contract.md
EXIT_OK=0
EXIT_CRYPTO_ERR=1
EXIT_INVALID_ARGS=2
EXIT_CONFLICT=3
EXIT_OFFLINE_KEY=4

homeca_workspace_dir() {
  printf "%s" "${HOMECA_DIR:-$(pwd)/ca-workspace}"
}

homeca_is_non_interactive() {
  if [[ "${HOMECA_NON_INTERACTIVE:-0}" == "1" ]] || [[ ! -t 0 ]]; then
    return 0
  fi
  return 1
}

homeca_log_info() {
  if [[ "${HOMECA_OUTPUT_JSON:-0}" != "1" ]]; then
    printf "[INFO] %s\n" "$*" >&2
  fi
}

homeca_log_warn() {
  printf "[WARN] %s\n" "$*" >&2
}

homeca_log_error() {
  printf "[ERROR] %s\n" "$*" >&2
}

homeca_die() {
  local code="$1"
  shift
  homeca_log_error "$*"
  exit "${code}"
}

homeca_now_utc() {
  date -u +"%Y-%m-%dT%H:%M:%SZ"
}

homeca_date_to_iso_utc() {
  local raw_date="$1"
  date -u -d "${raw_date}" +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || printf "%s" "${raw_date}"
}

homeca_iso_to_epoch() {
  local iso_date="$1"
  date -u -d "${iso_date}" +"%s"
}

homeca_ensure_workspace_root() {
  local ws
  ws="$(homeca_workspace_dir)"
  mkdir -p "${ws}"
  if [[ ! -f "${ws}/inventory.json" ]]; then
    printf '{\n  "version": "1.0",\n  "items": []\n}\n' > "${ws}/inventory.json"
  fi
  if [[ ! -f "${ws}/audit.jsonl" ]]; then
    touch "${ws}/audit.jsonl"
  fi
}

homeca_secure_dir() {
  local dir_path="$1"
  mkdir -p "${dir_path}"
  chmod 0700 "${dir_path}"
}

homeca_secure_key_file() {
  local key_path="$1"
  if [[ -f "${key_path}" ]]; then
    chmod 0600 "${key_path}"
  fi
}

homeca_audit_log() {
  local action="$1"
  local ca_id="$2"
  local serial="$3"
  local subject="$4"
  local outcome="$5"
  local details="$6"

  homeca_ensure_workspace_root
  local ws ts
  ws="$(homeca_workspace_dir)"
  ts="$(homeca_now_utc)"

  if command -v jq >/dev/null 2>&1; then
    jq -cn \
      --arg timestamp "${ts}" \
      --arg action "${action}" \
      --arg ca_id "${ca_id}" \
      --arg serial "${serial}" \
      --arg subject "${subject}" \
      --arg outcome "${outcome}" \
      --arg details "${details}" \
      '{timestamp: $timestamp, action: $action, ca_id: $ca_id, serial: $serial, subject: $subject, outcome: $outcome, details: $details}' \
      >> "${ws}/audit.jsonl"
  else
    printf '{"timestamp":"%s","action":"%s","ca_id":"%s","serial":"%s","subject":"%s","outcome":"%s","details":"%s"}\n' \
      "${ts}" "${action}" "${ca_id}" "${serial}" "${subject//\"/\\\"}" "${outcome}" "${details//\"/\\\"}" \
      >> "${ws}/audit.jsonl"
  fi
}

homeca_generate_private_key() {
  local key_path="$1"
  local key_type="${2:-ecdsa-p256}"
  local no_encrypt="${3:-1}"
  local pass_file="${4:-${HOMECA_PASSPHRASE_FILE:-}}"

  local parent_dir
  parent_dir="$(dirname "${key_path}")"
  homeca_secure_dir "${parent_dir}"

  local old_umask
  old_umask="$(umask)"
  umask 077

  local enc_args=()
  if [[ "${no_encrypt}" != "1" ]]; then
    if [[ -n "${pass_file}" && -f "${pass_file}" ]]; then
      enc_args=(-aes256 -passout "file:${pass_file}")
    else
      # Default passphrase fallback if non-interactive without file
      enc_args=(-aes256 -passout "pass:homeca-default-pass")
    fi
  fi

  case "${key_type}" in
    ecdsa-p384)
      openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-384 "${enc_args[@]}" -out "${key_path}" >/dev/null 2>&1 \
        || { umask "${old_umask}"; homeca_die "${EXIT_CRYPTO_ERR}" "Failed to generate ECDSA P-384 private key"; }
      ;;
    ecdsa-p256)
      openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 "${enc_args[@]}" -out "${key_path}" >/dev/null 2>&1 \
        || { umask "${old_umask}"; homeca_die "${EXIT_CRYPTO_ERR}" "Failed to generate ECDSA P-256 private key"; }
      ;;
    rsa-4096)
      openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 "${enc_args[@]}" -out "${key_path}" >/dev/null 2>&1 \
        || { umask "${old_umask}"; homeca_die "${EXIT_CRYPTO_ERR}" "Failed to generate RSA-4096 private key"; }
      ;;
    rsa-2048)
      openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 "${enc_args[@]}" -out "${key_path}" >/dev/null 2>&1 \
        || { umask "${old_umask}"; homeca_die "${EXIT_CRYPTO_ERR}" "Failed to generate RSA-2048 private key"; }
      ;;
    *)
      umask "${old_umask}"
      homeca_die "${EXIT_INVALID_ARGS}" "Unsupported key type: ${key_type} (expected ecdsa-p384, ecdsa-p256, rsa-4096, rsa-2048)"
      ;;
  esac

  umask "${old_umask}"
  homeca_secure_key_file "${key_path}"
}

homeca_cert_serial() {
  local cert_path="$1"
  openssl x509 -in "${cert_path}" -noout -serial | cut -d= -f2
}

homeca_cert_not_before_iso() {
  local cert_path="$1"
  local raw
  raw="$(openssl x509 -in "${cert_path}" -noout -startdate | cut -d= -f2)"
  homeca_date_to_iso_utc "${raw}"
}

homeca_cert_not_after_iso() {
  local cert_path="$1"
  local raw
  raw="$(openssl x509 -in "${cert_path}" -noout -enddate | cut -d= -f2)"
  homeca_date_to_iso_utc "${raw}"
}
