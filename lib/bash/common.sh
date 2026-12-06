#!/usr/bin/env bash
# Common utilities for HomeCA (Bash)

HOMECA_ROOT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOMECA_TEMPLATES_DIR="${HOMECA_ROOT_DIR}/templates"

# Exit codes per contracts/cli-contract.md
EXIT_OK=0
EXIT_CRYPTO_ERR=1
EXIT_INVALID_ARGS=2
EXIT_CONFLICT=3
EXIT_OFFLINE_KEY=4
EXIT_HARDWARE_UNAVAILABLE=5
EXIT_TRUST_PRIVILEGE=6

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
      enc_args=(-aes256 -pass "file:${pass_file}")
    else
      # Default passphrase fallback if non-interactive without file
      enc_args=(-aes256 -pass "pass:homeca-default-pass")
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

homeca_base64_encode() {
  local file_path="$1"
  if [[ ! -f "${file_path}" ]]; then
    homeca_die "${EXIT_CRYPTO_ERR}" "Cannot base64-encode missing file: ${file_path}"
  fi
  base64 < "${file_path}" | tr -d '\r\n'
}

homeca_read_private_key_pem() {
  local key_path="$1"
  local pass_file="${2:-${HOMECA_PASSPHRASE_FILE:-}}"

  if [[ ! -f "${key_path}" ]]; then
    return 1
  fi

  if grep -q "ENCRYPTED" "${key_path}" 2>/dev/null; then
    if [[ -n "${pass_file}" && -f "${pass_file}" ]]; then
      openssl pkey -in "${key_path}" -passin "file:${pass_file}" 2>/dev/null && return 0
    fi
    openssl pkey -in "${key_path}" -passin "pass:homeca-default-pass" 2>/dev/null && return 0
    return 1
  else
    openssl pkey -in "${key_path}" 2>/dev/null && return 0
    return 1
  fi
}

homeca_verify_key_matches_cert() {
  local key_path="$1"
  local cert_path="$2"
  local pass_file="${3:-${HOMECA_PASSPHRASE_FILE:-}}"

  if [[ ! -f "${key_path}" || ! -f "${cert_path}" ]]; then
    return 1
  fi

  local key_pub cert_pub
  key_pub="$(homeca_read_private_key_pem "${key_path}" "${pass_file}" | openssl pkey -pubout 2>/dev/null || true)"
  cert_pub="$(openssl x509 -in "${cert_path}" -noout -pubkey 2>/dev/null || true)"

  if [[ -n "${key_pub}" && "${key_pub}" == "${cert_pub}" ]]; then
    return 0
  fi
  return 1
}

homeca_export_private_key() {
  local src_key="$1"
  local dst_key="$2"
  local encrypt_key="${3:-0}"
  local pass_file="${4:-${HOMECA_PASSPHRASE_FILE:-}}"

  if [[ ! -f "${src_key}" ]]; then
    homeca_die "${EXIT_CRYPTO_ERR}" "Source private key not found: ${src_key}"
  fi

  mkdir -p "$(dirname "${dst_key}")"
  local old_umask
  old_umask="$(umask)"
  umask 077

  local passin_args=()
  if grep -q "ENCRYPTED" "${src_key}" 2>/dev/null; then
    if [[ -n "${pass_file}" && -f "${pass_file}" ]]; then
      passin_args=(-passin "file:${pass_file}")
    else
      passin_args=(-passin "pass:homeca-default-pass")
    fi
  fi

  local passout_args=()
  if [[ "${encrypt_key}" == "1" ]]; then
    if [[ -n "${pass_file}" && -f "${pass_file}" ]]; then
      passout_args=(-aes256 -passout "file:${pass_file}")
    else
      passout_args=(-aes256 -passout "pass:homeca-default-pass")
    fi
  fi

  openssl pkey -in "${src_key}" "${passin_args[@]}" "${passout_args[@]}" -out "${dst_key}" >/dev/null 2>&1 \
    || { umask "${old_umask}"; homeca_die "${EXIT_CRYPTO_ERR}" "Failed to export private key to ${dst_key}"; }

  umask "${old_umask}"
  homeca_secure_key_file "${dst_key}"
}

homeca_resolve_trust_ca_list() {
  local root_only="${1:-0}"
  local ca_filter="${2:-}"

  local ws root_dir
  ws="$(homeca_workspace_dir)"
  root_dir="${ws}/root"

  if [[ ! -f "${root_dir}/certs/ca.crt.pem" || ! -f "${root_dir}/ca-meta.json" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Root CA is not initialized in ${root_dir}"
  fi

  if [[ -n "${ca_filter}" ]]; then
    if [[ "${ca_filter}" == "root" ]]; then
      local r_ser r_sub
      r_ser="$(jq -r '.serial // "NONE"' "${root_dir}/ca-meta.json")"
      r_sub="$(jq -r '.subject // "Root CA"' "${root_dir}/ca-meta.json")"
      printf "root|%s|%s|%s\n" "${root_dir}/certs/ca.crt.pem" "${r_ser}" "${r_sub}"
      return 0
    fi
    local int_dir="${ws}/intermediates/${ca_filter}"
    if [[ ! -f "${int_dir}/ca-meta.json" ]]; then
      homeca_die "${EXIT_INVALID_ARGS}" "Intermediate CA '${ca_filter}' does not exist"
    fi
    local st ser sub
    st="$(jq -r '.status' "${int_dir}/ca-meta.json")"
    if [[ "${st}" != "Active" ]]; then
      homeca_die "${EXIT_INVALID_ARGS}" "Intermediate CA '${ca_filter}' is not Active (status: ${st})"
    fi
    ser="$(jq -r '.serial // "NONE"' "${int_dir}/ca-meta.json")"
    sub="$(jq -r '.subject // "Intermediate CA"' "${int_dir}/ca-meta.json")"
    printf "%s|%s|%s|%s\n" "${ca_filter}" "${int_dir}/certs/intermediate.crt.pem" "${ser}" "${sub}"
    return 0
  fi

  local r_ser r_sub
  r_ser="$(jq -r '.serial // "NONE"' "${root_dir}/ca-meta.json")"
  r_sub="$(jq -r '.subject // "Root CA"' "${root_dir}/ca-meta.json")"
  printf "root|%s|%s|%s\n" "${root_dir}/certs/ca.crt.pem" "${r_ser}" "${r_sub}"

  if [[ "${root_only}" == "1" ]]; then
    return 0
  fi

  shopt -s nullglob
  local meta_files=("${ws}/intermediates"/*/ca-meta.json)
  for mf in "${meta_files[@]}"; do
    local id st ser sub int_crt
    id="$(jq -r '.id' "${mf}")"
    st="$(jq -r '.status' "${mf}")"
    if [[ "${st}" == "Active" ]]; then
      ser="$(jq -r '.serial // "NONE"' "${mf}")"
      sub="$(jq -r '.subject // "Intermediate CA"' "${mf}")"
      int_crt="$(dirname "${mf}")/certs/intermediate.crt.pem"
      if [[ -f "${int_crt}" ]]; then
        printf "%s|%s|%s|%s\n" "${id}" "${int_crt}" "${ser}" "${sub}"
      fi
    fi
  done
}

# Execute a command while holding an exclusive workspace advisory lock ($HOMECA_DIR/.homeca.lock).
# Re-entrant safe via HOMECA_LOCK_HELD=1.
homeca_with_lock() {
  local ws
  ws="$(homeca_workspace_dir)"
  mkdir -p "${ws}"
  if [[ "${HOMECA_LOCK_HELD:-0}" == "1" ]]; then
    "$@"
    return $?
  fi
  local lock_file="${ws}/.homeca.lock"
  if command -v flock >/dev/null 2>&1; then
    (
      flock -x 200
      export HOMECA_LOCK_HELD=1
      "$@"
    ) 200>"${lock_file}"
    return $?
  else
    export HOMECA_LOCK_HELD=1
    "$@"
    return $?
  fi
}
