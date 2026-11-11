#!/usr/bin/env bash
# Root CA lifecycle, offline storage, and hardware token operations for HomeCA (Bash)

# Requires lib/bash/common.sh, lib/bash/config.sh, lib/bash/hardware.sh

root_resolve_offline_key_path() {
  local input_path="$1"
  if [[ -z "${input_path}" ]]; then
    return 1
  fi
  if [[ -d "${input_path}" && -f "${input_path}/private/ca.key.pem" ]]; then
    printf "%s" "${input_path}/private/ca.key.pem"
    return 0
  elif [[ -f "${input_path}" ]]; then
    printf "%s" "${input_path}"
    return 0
  fi
  return 1
}

root_init() {
  local cn=""
  local org="HomeCA"
  local country="US"
  local key_type="ecdsa-p384"
  local days="3650"
  local no_encrypt="0"
  local hardware=""
  local slot="9c"
  local force="0"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --cn) cn="${2:-}"; shift 2 ;;
      --org) org="${2:-}"; shift 2 ;;
      --country) country="${2:-}"; shift 2 ;;
      --key-type) key_type="${2:-}"; shift 2 ;;
      --days) days="${2:-}"; shift 2 ;;
      --no-encrypt) no_encrypt="1"; shift ;;
      --hardware) hardware="${2:-}"; shift 2 ;;
      --slot) slot="${2:-9c}"; shift 2 ;;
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

  if [[ -n "${hardware}" && "${hardware}" != "yubikey" && "${hardware}" != "smartcard" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Unsupported --hardware provider '${hardware}' (expected yubikey or smartcard)"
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
  local storage_mode="local"
  local key_present="true"
  local hw_provider_json="null"
  local hw_slot_json="null"

  if [[ -n "${hardware}" ]]; then
    hardware_init_root_key "${hardware}" "${slot}" "${key_type}" "${root_dir}/openssl.cnf" "${days}" "${crt_file}"
    storage_mode="${hardware}"
    key_present="false"
    hw_provider_json="\"${hardware}\""
    hw_slot_json="\"${slot}\""
  else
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
  fi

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
  "storage_mode": "${storage_mode}",
  "key_present": ${key_present},
  "offline_path": null,
  "hardware_provider": ${hw_provider_json},
  "hardware_slot": ${hw_slot_json},
  "status": "Active",
  "created_at": "${created_at}"
}
EOF

  homeca_audit_log "root.init" "root" "${serial}" "${subject}" "success" "Initialized Root CA (${key_type}, ${days} days, storage_mode:${storage_mode})"
  if [[ -n "${hardware}" ]]; then
    homeca_audit_log "root.hardware-init" "root" "${serial}" "${subject}" "success" "Generated Root CA key on ${hardware} slot ${slot}"
  fi
  homeca_log_info "Root CA initialized at ${root_dir}"
}

root_offload() {
  local to_dir=""
  local force="0"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --to) to_dir="${2:-}"; shift 2 ;;
      --force) force="1"; shift ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'root offload': $1" ;;
    esac
  done

  if [[ -z "${to_dir}" ]]; then
    if homeca_is_non_interactive; then
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --to for 'root offload'"
    elif declare -F ui_input >/dev/null 2>&1; then
      to_dir="$(ui_input "Target Offline Storage Directory Path" "/mnt/usb/homeca-root")"
    else
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --to for 'root offload'"
    fi
  fi

  local ws root_dir
  ws="$(homeca_workspace_dir)"
  root_dir="${ws}/root"

  if [[ ! -f "${root_dir}/certs/ca.crt.pem" || ! -f "${root_dir}/ca-meta.json" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Root CA is not initialized in ${root_dir}"
  fi
  local local_key="${root_dir}/private/ca.key.pem"
  if [[ ! -f "${local_key}" ]]; then
    homeca_die "${EXIT_OFFLINE_KEY}" "Root CA private key is already offline or stored on hardware (missing ${local_key})"
  fi

  if [[ -f "${to_dir}/private/ca.key.pem" && "${force}" != "1" ]]; then
    homeca_die "${EXIT_CONFLICT}" "Offline Root CA key already exists at ${to_dir}/private/ca.key.pem. Use --force to overwrite."
  fi

  if ! homeca_verify_key_matches_cert "${local_key}" "${root_dir}/certs/ca.crt.pem"; then
    homeca_die "${EXIT_CRYPTO_ERR}" "Local Root CA private key does not match ${root_dir}/certs/ca.crt.pem"
  fi

  mkdir -p "${to_dir}/certs" "${to_dir}/crl" "${to_dir}/newcerts"
  homeca_secure_dir "${to_dir}/private"

  local old_umask
  old_umask="$(umask)"
  umask 077
  cp "${local_key}" "${to_dir}/private/ca.key.pem"
  umask "${old_umask}"
  homeca_secure_key_file "${to_dir}/private/ca.key.pem"

  cp "${root_dir}/certs/ca.crt.pem" "${to_dir}/certs/ca.crt.pem"
  chmod 0644 "${to_dir}/certs/ca.crt.pem"
  cp "${root_dir}/index.txt" "${to_dir}/index.txt"
  cp "${root_dir}/serial" "${to_dir}/serial"
  cp "${root_dir}/crlnumber" "${to_dir}/crlnumber"

  local root_cn root_org root_country
  root_cn="$(jq -r '.common_name // "HomeCA Root"' "${root_dir}/ca-meta.json")"
  root_org="$(jq -r '.org // "HomeCA"' "${root_dir}/ca-meta.json")"
  root_country="$(jq -r '.country // "US"' "${root_dir}/ca-meta.json")"
  render_root_config "${to_dir}" "${root_cn}" "${root_org}" "${root_country}" "3650" "0" "${to_dir}/openssl.cnf"

  if ! homeca_verify_key_matches_cert "${to_dir}/private/ca.key.pem" "${to_dir}/certs/ca.crt.pem"; then
    homeca_die "${EXIT_CRYPTO_ERR}" "Verification of offloaded Root CA private key at ${to_dir} failed; aborting local deletion"
  fi

  cp "${root_dir}/ca-meta.json" "${to_dir}/ca-meta.json"

  # Safely remove local private key
  rm -f "${local_key}"

  # Update workspace ca-meta.json
  local tmp_meta="${root_dir}/ca-meta.json.tmp"
  jq --arg path "${to_dir}" \
    '.storage_mode = "offline-media" | .key_present = false | .offline_path = $path' \
    "${root_dir}/ca-meta.json" > "${tmp_meta}" && mv "${tmp_meta}" "${root_dir}/ca-meta.json"

  local serial subject
  serial="$(jq -r '.serial // "NONE"' "${root_dir}/ca-meta.json")"
  subject="$(jq -r '.subject // "Root CA"' "${root_dir}/ca-meta.json")"
  homeca_audit_log "root.offload" "root" "${serial}" "${subject}" "success" "Offloaded Root CA private key and state to ${to_dir}"
  homeca_log_info "Root CA private key offloaded to ${to_dir} and removed from local workspace"
}

root_restore() {
  local from_path=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --from) from_path="${2:-}"; shift 2 ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'root restore': $1" ;;
    esac
  done

  local ws root_dir
  ws="$(homeca_workspace_dir)"
  root_dir="${ws}/root"

  if [[ ! -f "${root_dir}/ca-meta.json" || ! -f "${root_dir}/certs/ca.crt.pem" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Root CA is not initialized in ${root_dir}"
  fi

  if [[ -z "${from_path}" ]]; then
    from_path="$(jq -r '.offline_path // empty' "${root_dir}/ca-meta.json")"
  fi
  if [[ -z "${from_path}" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Missing --from path and no offline_path recorded in ${root_dir}/ca-meta.json"
  fi

  local resolved_key=""
  resolved_key="$(root_resolve_offline_key_path "${from_path}")" \
    || homeca_die "${EXIT_OFFLINE_KEY}" "Offline Root CA private key not found at ${from_path}"

  if ! homeca_verify_key_matches_cert "${resolved_key}" "${root_dir}/certs/ca.crt.pem"; then
    homeca_die "${EXIT_CRYPTO_ERR}" "Offline private key at ${resolved_key} does not match Root CA certificate"
  fi

  homeca_secure_dir "${root_dir}/private"
  local old_umask
  old_umask="$(umask)"
  umask 077
  cp "${resolved_key}" "${root_dir}/private/ca.key.pem"
  umask "${old_umask}"
  homeca_secure_key_file "${root_dir}/private/ca.key.pem"

  local tmp_meta="${root_dir}/ca-meta.json.tmp"
  jq '.storage_mode = "local" | .key_present = true' "${root_dir}/ca-meta.json" > "${tmp_meta}" \
    && mv "${tmp_meta}" "${root_dir}/ca-meta.json"

  local serial subject
  serial="$(jq -r '.serial // "NONE"' "${root_dir}/ca-meta.json")"
  subject="$(jq -r '.subject // "Root CA"' "${root_dir}/ca-meta.json")"
  homeca_audit_log "root.restore" "root" "${serial}" "${subject}" "success" "Restored Root CA private key from ${from_path}"
  homeca_log_info "Restored Root CA private key to ${root_dir}/private/ca.key.pem"
}

root_hardware_check() {
  hardware_check "$@"
}

root_import_to_hardware() {
  local provider=""
  local slot="9c"
  local offline_key=""
  local remove_local="0"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --provider) provider="${2:-}"; shift 2 ;;
      --slot) slot="${2:-9c}"; shift 2 ;;
      --offline-key) offline_key="${2:-}"; shift 2 ;;
      --remove-local) remove_local="1"; shift ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'root import-to-hardware': $1" ;;
    esac
  done

  if [[ -z "${provider}" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --provider <yubikey|smartcard> for 'root import-to-hardware'"
  fi
  if [[ "${provider}" != "yubikey" && "${provider}" != "smartcard" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Invalid --provider '${provider}' (expected yubikey or smartcard)"
  fi

  local ws root_dir
  ws="$(homeca_workspace_dir)"
  root_dir="${ws}/root"

  if [[ ! -f "${root_dir}/certs/ca.crt.pem" || ! -f "${root_dir}/ca-meta.json" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Root CA is not initialized in ${root_dir}"
  fi

  local src_key="${root_dir}/private/ca.key.pem"
  if [[ -n "${offline_key}" ]]; then
    src_key="$(root_resolve_offline_key_path "${offline_key}")" \
      || homeca_die "${EXIT_OFFLINE_KEY}" "Offline Root CA private key not found at ${offline_key}"
  elif [[ ! -f "${src_key}" ]]; then
    homeca_die "${EXIT_OFFLINE_KEY}" "Root CA private key is offline (missing ${src_key}); specify --offline-key <path>"
  fi

  if ! homeca_verify_key_matches_cert "${src_key}" "${root_dir}/certs/ca.crt.pem"; then
    homeca_die "${EXIT_CRYPTO_ERR}" "Root CA private key does not match ${root_dir}/certs/ca.crt.pem"
  fi

  hardware_import_root_key "${provider}" "${slot}" "${src_key}" "${root_dir}/certs/ca.crt.pem"

  if [[ "${remove_local}" == "1" && -f "${root_dir}/private/ca.key.pem" ]]; then
    rm -f "${root_dir}/private/ca.key.pem"
  fi

  local key_present="false"
  if [[ -f "${root_dir}/private/ca.key.pem" ]]; then
    key_present="true"
  fi

  local tmp_meta="${root_dir}/ca-meta.json.tmp"
  jq --arg prov "${provider}" --arg slot "${slot}" --argjson kp "${key_present}" \
    '.storage_mode = $prov | .hardware_provider = $prov | .hardware_slot = $slot | .key_present = $kp' \
    "${root_dir}/ca-meta.json" > "${tmp_meta}" && mv "${tmp_meta}" "${root_dir}/ca-meta.json"

  local serial subject
  serial="$(jq -r '.serial // "NONE"' "${root_dir}/ca-meta.json")"
  subject="$(jq -r '.subject // "Root CA"' "${root_dir}/ca-meta.json")"
  homeca_audit_log "root.hardware-import" "root" "${serial}" "${subject}" "success" "Imported Root CA key to ${provider} slot ${slot} (remove_local:${remove_local})"
  homeca_log_info "Imported Root CA private key to ${provider} (slot ${slot})"
}

root_sign_intermediate() {
  local csr_file=""
  local out_file=""
  local days="1825"
  local pathlen="0"
  local offline_key=""
  local hardware=""
  local slot=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --csr) csr_file="${2:-}"; shift 2 ;;
      --out) out_file="${2:-}"; shift 2 ;;
      --days) days="${2:-}"; shift 2 ;;
      --pathlen) pathlen="${2:-}"; shift 2 ;;
      --offline-key) offline_key="${2:-}"; shift 2 ;;
      --hardware) hardware="${2:-}"; shift 2 ;;
      --slot) slot="${2:-}"; shift 2 ;;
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

  if [[ ! -f "${root_dir}/certs/ca.crt.pem" || ! -f "${root_dir}/ca-meta.json" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Root CA is not initialized in ${root_dir}"
  fi

  local root_cn root_org root_country no_encrypt storage_mode meta_hw meta_slot
  root_cn="$(jq -r '.common_name // "HomeCA Root"' "${root_dir}/ca-meta.json")"
  root_org="$(jq -r '.org // "HomeCA"' "${root_dir}/ca-meta.json")"
  root_country="$(jq -r '.country // "US"' "${root_dir}/ca-meta.json")"
  no_encrypt="$(jq -r '.no_encrypt // 1' "${root_dir}/ca-meta.json")"
  storage_mode="$(jq -r '.storage_mode // "local"' "${root_dir}/ca-meta.json")"
  meta_hw="$(jq -r '.hardware_provider // empty' "${root_dir}/ca-meta.json")"
  meta_slot="$(jq -r '.hardware_slot // "9c"' "${root_dir}/ca-meta.json")"

  if [[ -z "${hardware}" && -z "${offline_key}" && ! -f "${root_dir}/private/ca.key.pem" ]]; then
    if [[ "${storage_mode}" == "yubikey" || "${storage_mode}" == "smartcard" ]]; then
      hardware="${meta_hw:-${storage_mode}}"
    fi
  fi
  if [[ -z "${slot}" ]]; then
    slot="${meta_slot:-9c}"
  fi

  local sign_cnf="${root_dir}/openssl.sign.cnf"
  render_root_config "${root_dir}" "${root_cn}" "${root_org}" "${root_country}" "${days}" "${pathlen}" "${sign_cnf}"
  mkdir -p "$(dirname "${out_file}")"

  if [[ -n "${hardware}" ]]; then
    hardware_sign_csr "${hardware}" "${slot}" "${sign_cnf}" "${days}" "${csr_file}" "${out_file}"
    rm -f "${sign_cnf}"
  else
    local key_to_use="${root_dir}/private/ca.key.pem"
    if [[ -n "${offline_key}" ]]; then
      key_to_use="$(root_resolve_offline_key_path "${offline_key}")" \
        || { rm -f "${sign_cnf}"; homeca_die "${EXIT_OFFLINE_KEY}" "Offline Root CA private key not found at ${offline_key}"; }
      if ! homeca_verify_key_matches_cert "${key_to_use}" "${root_dir}/certs/ca.crt.pem"; then
        rm -f "${sign_cnf}"
        homeca_die "${EXIT_CRYPTO_ERR}" "Offline private key at ${key_to_use} does not match Root CA certificate"
      fi
      sed -i "s|^private_key.*|private_key = ${key_to_use}|g" "${sign_cnf}"
    elif [[ ! -f "${key_to_use}" ]]; then
      rm -f "${sign_cnf}"
      homeca_die "${EXIT_OFFLINE_KEY}" "Root CA private key is offline (missing ${key_to_use}). Provide --offline-key <path> or --offline-csr."
    fi

    local pass_args=()
    if grep -q "ENCRYPTED" "${key_to_use}" 2>/dev/null || [[ "${no_encrypt}" != "1" ]]; then
      if [[ -n "${HOMECA_PASSPHRASE_FILE:-}" && -f "${HOMECA_PASSPHRASE_FILE}" ]]; then
        pass_args=(-passin "file:${HOMECA_PASSPHRASE_FILE}")
      else
        pass_args=(-passin "pass:homeca-default-pass")
      fi
    fi

    openssl ca -batch -config "${sign_cnf}" \
      "${pass_args[@]}" \
      -extensions v3_intermediate_ca \
      -days "${days}" -notext -md sha384 \
      -in "${csr_file}" \
      -out "${out_file}" >/dev/null 2>&1 \
      || { rm -f "${sign_cnf}"; homeca_die "${EXIT_CRYPTO_ERR}" "Root CA failed to sign Intermediate CSR"; }

    rm -f "${sign_cnf}"
    chmod 0644 "${out_file}"

    if [[ -n "${offline_key}" && -d "${offline_key}" && -f "${offline_key}/index.txt" ]]; then
      cp "${root_dir}/index.txt" "${offline_key}/index.txt"
      cp "${root_dir}/serial" "${offline_key}/serial"
    fi
  fi

  local serial subject
  serial="$(homeca_cert_serial "${out_file}")"
  subject="$(openssl x509 -in "${out_file}" -noout -subject | sed 's/^subject=//')"
  homeca_audit_log "root.sign-intermediate" "root" "${serial}" "${subject}" "success" "Signed Intermediate CSR (pathlen:${pathlen}, ${days} days)"
}

root_gen_crl() {
  local offline_key=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --offline-key) offline_key="${2:-}"; shift 2 ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'root crl': $1" ;;
    esac
  done

  local ws root_dir
  ws="$(homeca_workspace_dir)"
  root_dir="${ws}/root"

  if [[ ! -f "${root_dir}/openssl.cnf" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Root CA is not initialized"
  fi

  local key_to_use="${root_dir}/private/ca.key.pem"
  local crl_cnf="${root_dir}/openssl.cnf"
  local tmp_cnf=""

  if [[ -n "${offline_key}" ]]; then
    key_to_use="$(root_resolve_offline_key_path "${offline_key}")" \
      || homeca_die "${EXIT_OFFLINE_KEY}" "Offline Root CA private key not found at ${offline_key}"
    tmp_cnf="${root_dir}/openssl.crl.cnf"
    sed "s|^private_key.*|private_key = ${key_to_use}|g" "${root_dir}/openssl.cnf" > "${tmp_cnf}"
    crl_cnf="${tmp_cnf}"
  elif [[ ! -f "${key_to_use}" ]]; then
    homeca_die "${EXIT_OFFLINE_KEY}" "Root CA private key is offline"
  fi

  local no_encrypt
  no_encrypt="$(jq -r '.no_encrypt // 1' "${root_dir}/ca-meta.json")"
  local pass_args=()
  if grep -q "ENCRYPTED" "${key_to_use}" 2>/dev/null || [[ "${no_encrypt}" != "1" ]]; then
    if [[ -n "${HOMECA_PASSPHRASE_FILE:-}" && -f "${HOMECA_PASSPHRASE_FILE}" ]]; then
      pass_args=(-passin "file:${HOMECA_PASSPHRASE_FILE}")
    else
      pass_args=(-passin "pass:homeca-default-pass")
    fi
  fi

  openssl ca -config "${crl_cnf}" "${pass_args[@]}" -gencrl -out "${root_dir}/crl/ca.crl.pem" >/dev/null 2>&1 \
    || { [[ -n "${tmp_cnf}" ]] && rm -f "${tmp_cnf}"; homeca_die "${EXIT_CRYPTO_ERR}" "Failed to generate Root CA CRL"; }

  [[ -n "${tmp_cnf}" ]] && rm -f "${tmp_cnf}"
  homeca_audit_log "root.crl" "root" "CRL" "Root CA" "success" "Generated Root CA CRL"
  homeca_log_info "Generated Root CA CRL at ${root_dir}/crl/ca.crl.pem"
}
