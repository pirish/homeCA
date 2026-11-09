#!/usr/bin/env bash
# Root CA lifecycle operations for HomeCA (Bash)

# Requires lib/bash/common.sh and lib/bash/config.sh

root_init() {
  local cn=""
  local org="HomeCA"
  local country="US"
  local key_type="ecdsa-p384"
  local days="3650"
  local no_encrypt="0"
  local force="0"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --cn) cn="${2:-}"; shift 2 ;;
      --org) org="${2:-}"; shift 2 ;;
      --country) country="${2:-}"; shift 2 ;;
      --key-type) key_type="${2:-}"; shift 2 ;;
      --days) days="${2:-}"; shift 2 ;;
      --no-encrypt) no_encrypt="1"; shift ;;
      --force) force="1"; shift ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'root init': $1" ;;
    esac
  done

  if [[ -z "${cn}" ]]; then
    if homeca_is_non_interactive; then
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --cn for 'root init'"
    elif declare -F ui_input >/dev/null 2>&1; then
      cn="$(ui_input "Root CA Common Name (CN)" "HomeCA Root Authority")"
    else
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --cn for 'root init'"
    fi
  fi

  homeca_ensure_workspace_root
  local ws root_dir
  ws="$(homeca_workspace_dir)"
  root_dir="${ws}/root"

  if [[ -f "${root_dir}/certs/ca.crt.pem" && "${force}" != "1" ]]; then
    homeca_die "${EXIT_CONFLICT}" "Root CA already exists at ${root_dir}. Use --force to overwrite."
  fi

  if [[ "${force}" == "1" && -d "${root_dir}" ]]; then
    rm -rf "${root_dir}"
  fi

  mkdir -p "${root_dir}/certs" "${root_dir}/crl" "${root_dir}/newcerts"
  homeca_secure_dir "${root_dir}/private"
  : > "${root_dir}/index.txt"
  printf "1000\n" > "${root_dir}/serial"
  printf "1000\n" > "${root_dir}/crlnumber"

  render_root_config "${root_dir}" "${cn}" "${org}" "${country}" "${days}" "0" "${root_dir}/openssl.cnf"

  local key_file="${root_dir}/private/ca.key.pem"
  local crt_file="${root_dir}/certs/ca.crt.pem"

  homeca_generate_private_key "${key_file}" "${key_type}" "${no_encrypt}"

  local pass_args=()
  if [[ "${no_encrypt}" != "1" ]]; then
    if [[ -n "${HOMECA_PASSPHRASE_FILE:-}" && -f "${HOMECA_PASSPHRASE_FILE}" ]]; then
      pass_args=(-passin "file:${HOMECA_PASSPHRASE_FILE}")
    else
      pass_args=(-passin "pass:homeca-default-pass")
    fi
  fi

  openssl req -config "${root_dir}/openssl.cnf" \
    -key "${key_file}" \
    "${pass_args[@]}" \
    -new -x509 -days "${days}" -sha384 -extensions v3_ca \
    -out "${crt_file}" >/dev/null 2>&1 \
    || homeca_die "${EXIT_CRYPTO_ERR}" "Failed to generate Root CA self-signed certificate"

  chmod 0644 "${crt_file}"

  local serial not_before not_after created_at subject
  serial="$(homeca_cert_serial "${crt_file}")"
  not_before="$(homeca_cert_not_before_iso "${crt_file}")"
  not_after="$(homeca_cert_not_after_iso "${crt_file}")"
  created_at="$(homeca_now_utc)"
  subject="/C=${country}/O=${org}/CN=${cn}"

  cat > "${root_dir}/ca-meta.json" <<EOF
{
  "id": "root",
  "type": "root",
  "parent_type": "self",
  "parent_id": "root",
  "subject": "${subject}",
  "common_name": "${cn}",
  "org": "${org}",
  "country": "${country}",
  "key_type": "${key_type}",
  "pathlen": null,
  "serial": "${serial}",
  "not_before": "${not_before}",
  "not_after": "${not_after}",
  "no_encrypt": ${no_encrypt},
  "status": "Active",
  "created_at": "${created_at}"
}
EOF

  homeca_audit_log "root.init" "root" "${serial}" "${subject}" "success" "Initialized Root CA (${key_type}, ${days} days)"
  homeca_log_info "Root CA initialized at ${root_dir}"
}

root_sign_intermediate() {
  local csr_file=""
  local out_file=""
  local days="1825"
  local pathlen="0"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --csr) csr_file="${2:-}"; shift 2 ;;
      --out) out_file="${2:-}"; shift 2 ;;
      --days) days="${2:-}"; shift 2 ;;
      --pathlen) pathlen="${2:-}"; shift 2 ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'root sign-intermediate': $1" ;;
    esac
  done

  if [[ -z "${csr_file}" || -z "${out_file}" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Both --csr and --out are required for 'root sign-intermediate'"
  fi
  if [[ ! -f "${csr_file}" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "CSR file not found: ${csr_file}"
  fi

  local ws root_dir
  ws="$(homeca_workspace_dir)"
  root_dir="${ws}/root"

  if [[ ! -f "${root_dir}/certs/ca.crt.pem" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Root CA is not initialized in ${root_dir}"
  fi
  if [[ ! -f "${root_dir}/private/ca.key.pem" ]]; then
    homeca_die "${EXIT_OFFLINE_KEY}" "Root CA private key is offline (missing ${root_dir}/private/ca.key.pem)"
  fi

  # Extract org, country, cn from root ca-meta.json to re-render signing config with requested pathlen
  local root_cn root_org root_country no_encrypt
  root_cn="$(jq -r '.common_name // "HomeCA Root"' "${root_dir}/ca-meta.json")"
  root_org="$(jq -r '.org // "HomeCA"' "${root_dir}/ca-meta.json")"
  root_country="$(jq -r '.country // "US"' "${root_dir}/ca-meta.json")"
  no_encrypt="$(jq -r '.no_encrypt // 1' "${root_dir}/ca-meta.json")"

  local sign_cnf="${root_dir}/openssl.sign.cnf"
  render_root_config "${root_dir}" "${root_cn}" "${root_org}" "${root_country}" "${days}" "${pathlen}" "${sign_cnf}"

  local pass_args=()
  if [[ "${no_encrypt}" != "1" ]]; then
    if [[ -n "${HOMECA_PASSPHRASE_FILE:-}" && -f "${HOMECA_PASSPHRASE_FILE}" ]]; then
      pass_args=(-passin "file:${HOMECA_PASSPHRASE_FILE}")
    else
      pass_args=(-passin "pass:homeca-default-pass")
    fi
  fi

  mkdir -p "$(dirname "${out_file}")"
  openssl ca -batch -config "${sign_cnf}" \
    "${pass_args[@]}" \
    -extensions v3_intermediate_ca \
    -days "${days}" -notext -md sha384 \
    -in "${csr_file}" \
    -out "${out_file}" >/dev/null 2>&1 \
    || { rm -f "${sign_cnf}"; homeca_die "${EXIT_CRYPTO_ERR}" "Root CA failed to sign Intermediate CSR"; }

  rm -f "${sign_cnf}"
  chmod 0644 "${out_file}"

  local serial subject
  serial="$(homeca_cert_serial "${out_file}")"
  subject="$(openssl x509 -in "${out_file}" -noout -subject | sed 's/^subject=//')"
  homeca_audit_log "root.sign-intermediate" "root" "${serial}" "${subject}" "success" "Signed Intermediate CSR (pathlen:${pathlen}, ${days} days)"
}

root_gen_crl() {
  local ws root_dir
  ws="$(homeca_workspace_dir)"
  root_dir="${ws}/root"

  if [[ ! -f "${root_dir}/openssl.cnf" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Root CA is not initialized"
  fi
  if [[ ! -f "${root_dir}/private/ca.key.pem" ]]; then
    homeca_die "${EXIT_OFFLINE_KEY}" "Root CA private key is offline"
  fi

  local no_encrypt
  no_encrypt="$(jq -r '.no_encrypt // 1' "${root_dir}/ca-meta.json")"
  local pass_args=()
  if [[ "${no_encrypt}" != "1" ]]; then
    if [[ -n "${HOMECA_PASSPHRASE_FILE:-}" && -f "${HOMECA_PASSPHRASE_FILE}" ]]; then
      pass_args=(-passin "file:${HOMECA_PASSPHRASE_FILE}")
    else
      pass_args=(-passin "pass:homeca-default-pass")
    fi
  fi

  openssl ca -config "${root_dir}/openssl.cnf" "${pass_args[@]}" -gencrl -out "${root_dir}/crl/ca.crl.pem" >/dev/null 2>&1 \
    || homeca_die "${EXIT_CRYPTO_ERR}" "Failed to generate Root CA CRL"

  homeca_audit_log "root.crl" "root" "CRL" "Root CA" "success" "Generated Root CA CRL"
  homeca_log_info "Generated Root CA CRL at ${root_dir}/crl/ca.crl.pem"
}
