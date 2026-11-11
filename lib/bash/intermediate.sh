#!/usr/bin/env bash
# Intermediate Signing CA lifecycle operations for HomeCA (Bash)

# Requires lib/bash/common.sh, lib/bash/config.sh, lib/bash/root.sh

intermediate_init() {
  local name=""
  local cn=""
  local parent="root"
  local pathlen="0"
  local days="1825"
  local key_type="ecdsa-p256"
  local offline_csr="0"
  local offline_key=""
  local hardware=""
  local slot=""
  local no_encrypt="0"
  local force="0"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --name) name="${2:-}"; shift 2 ;;
      --cn) cn="${2:-}"; shift 2 ;;
      --parent) parent="${2:-}"; shift 2 ;;
      --pathlen) pathlen="${2:-}"; shift 2 ;;
      --days) days="${2:-}"; shift 2 ;;
      --key-type) key_type="${2:-}"; shift 2 ;;
      --offline-csr) offline_csr="1"; shift ;;
      --offline-key) offline_key="${2:-}"; shift 2 ;;
      --hardware) hardware="${2:-}"; shift 2 ;;
      --slot) slot="${2:-}"; shift 2 ;;
      --no-encrypt) no_encrypt="1"; shift ;;
      --force) force="1"; shift ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'intermediate init': $1" ;;
    esac
  done

  if [[ -z "${name}" ]]; then
    if homeca_is_non_interactive; then
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --name for 'intermediate init'"
    elif declare -F ui_input >/dev/null 2>&1; then
      name="$(ui_input "Intermediate CA Identifier Slug" "int-homelab")"
    else
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --name for 'intermediate init'"
    fi
  fi

  if [[ -z "${cn}" ]]; then
    if homeca_is_non_interactive; then
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --cn for 'intermediate init'"
    elif declare -F ui_input >/dev/null 2>&1; then
      cn="$(ui_input "Intermediate CA Common Name (CN)" "HomeCA ${name} Intermediate")"
    else
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --cn for 'intermediate init'"
    fi
  fi

  homeca_ensure_workspace_root
  local ws root_dir int_dir
  ws="$(homeca_workspace_dir)"
  root_dir="${ws}/root"
  int_dir="${ws}/intermediates/${name}"

  if [[ -d "${int_dir}" && "${force}" != "1" ]]; then
    homeca_die "${EXIT_CONFLICT}" "Intermediate CA '${name}' already exists at ${int_dir}. Use --force to overwrite."
  fi
  if [[ "${force}" == "1" && -d "${int_dir}" ]]; then
    rm -rf "${int_dir}"
  fi

  local parent_type="root"
  local org="HomeCA"
  local country="US"

  if [[ -f "${root_dir}/ca-meta.json" ]]; then
    org="$(jq -r '.org // "HomeCA"' "${root_dir}/ca-meta.json")"
    country="$(jq -r '.country // "US"' "${root_dir}/ca-meta.json")"
  fi

  # Validate parent authority
  if [[ "${parent}" == "root" ]]; then
    parent_type="root"
    if [[ "${offline_csr}" != "1" ]]; then
      if [[ ! -f "${root_dir}/certs/ca.crt.pem" ]]; then
        homeca_die "${EXIT_INVALID_ARGS}" "Root CA is not initialized"
      fi
      local root_storage_mode="local"
      if [[ -f "${root_dir}/ca-meta.json" ]]; then
        root_storage_mode="$(jq -r '.storage_mode // "local"' "${root_dir}/ca-meta.json")"
      fi
      if [[ ! -f "${root_dir}/private/ca.key.pem" && -z "${offline_key}" && -z "${hardware}" && "${root_storage_mode}" != "yubikey" && "${root_storage_mode}" != "smartcard" ]]; then
        homeca_die "${EXIT_OFFLINE_KEY}" "Root CA private key is offline (${root_dir}/private/ca.key.pem missing). Re-run with --offline-key <path> or --offline-csr."
      fi
    fi
  else
    parent_type="intermediate"
    local parent_dir="${ws}/intermediates/${parent}"
    if [[ ! -f "${parent_dir}/ca-meta.json" ]]; then
      homeca_die "${EXIT_INVALID_ARGS}" "Parent Intermediate CA '${parent}' does not exist"
    fi
    local parent_status parent_pathlen
    parent_status="$(jq -r '.status' "${parent_dir}/ca-meta.json")"
    parent_pathlen="$(jq -r '.pathlen' "${parent_dir}/ca-meta.json")"

    if [[ "${parent_status}" != "Active" ]]; then
      homeca_die "${EXIT_INVALID_ARGS}" "Parent Intermediate CA '${parent}' is not Active (status: ${parent_status})"
    fi

    if [[ "${parent_pathlen}" != "null" && "${parent_pathlen}" != "none" ]]; then
      if [[ "${parent_pathlen}" -le 0 ]]; then
        homeca_die "${EXIT_INVALID_ARGS}" "Parent Intermediate CA '${parent}' has pathlen:${parent_pathlen} and cannot sign subordinate series intermediates"
      fi
      if [[ "${pathlen}" == "none" || "${pathlen}" == "null" ]]; then
        homeca_die "${EXIT_INVALID_ARGS}" "Subordinate Intermediate CA cannot have unconstrained pathlen when parent '${parent}' has pathlen:${parent_pathlen}"
      fi
      if [[ "${pathlen}" -ge "${parent_pathlen}" ]]; then
        homeca_die "${EXIT_INVALID_ARGS}" "Subordinate Intermediate CA pathlen (${pathlen}) must be strictly less than parent '${parent}' pathlen (${parent_pathlen})"
      fi
    fi
  fi

  mkdir -p "${int_dir}/certs" "${int_dir}/crl" "${int_dir}/csr" "${int_dir}/newcerts" "${int_dir}/issued"
  homeca_secure_dir "${int_dir}/private"
  : > "${int_dir}/index.txt"
  printf "1000\n" > "${int_dir}/serial"
  printf "1000\n" > "${int_dir}/crlnumber"

  render_intermediate_config "${int_dir}" "${cn}" "${org}" "${country}" "${days}" "${pathlen}" "${int_dir}/openssl.cnf"

  local key_file="${int_dir}/private/intermediate.key.pem"
  local csr_file="${int_dir}/csr/intermediate.csr.pem"
  local crt_file="${int_dir}/certs/intermediate.crt.pem"

  homeca_generate_private_key "${key_file}" "${key_type}" "${no_encrypt}"

  local pass_args=()
  if [[ "${no_encrypt}" != "1" ]]; then
    if [[ -n "${HOMECA_PASSPHRASE_FILE:-}" && -f "${HOMECA_PASSPHRASE_FILE}" ]]; then
      pass_args=(-passin "file:${HOMECA_PASSPHRASE_FILE}")
    else
      pass_args=(-passin "pass:homeca-default-pass")
    fi
  fi

  openssl req -config "${int_dir}/openssl.cnf" -new -sha256 \
    -key "${key_file}" \
    "${pass_args[@]}" \
    -out "${csr_file}" >/dev/null 2>&1 \
    || homeca_die "${EXIT_CRYPTO_ERR}" "Failed to generate CSR for Intermediate CA '${name}'"

  local created_at subject json_pathlen
  created_at="$(homeca_now_utc)"
  subject="/C=${country}/O=${org}/CN=${cn}"
  if [[ "${pathlen}" == "none" || "${pathlen}" == "null" ]]; then
    json_pathlen="null"
  else
    json_pathlen="${pathlen}"
  fi

  if [[ "${offline_csr}" == "1" ]]; then
    cat > "${int_dir}/ca-meta.json" <<EOF
{
  "id": "${name}",
  "type": "intermediate",
  "parent_type": "${parent_type}",
  "parent_id": "${parent}",
  "subject": "${subject}",
  "common_name": "${cn}",
  "org": "${org}",
  "country": "${country}",
  "key_type": "${key_type}",
  "pathlen": ${json_pathlen},
  "serial": null,
  "not_before": null,
  "not_after": null,
  "no_encrypt": ${no_encrypt},
  "status": "PendingCSR",
  "created_at": "${created_at}"
}
EOF
    homeca_audit_log "intermediate.init" "${name}" "CSR" "${subject}" "success" "Generated offline CSR for Intermediate CA '${name}' at ${csr_file}"
    homeca_log_info "Generated offline CSR for '${name}' at ${csr_file} (status: PendingCSR)"
    return 0
  fi

  # Direct signing by Root CA or upstream parent Intermediate CA
  if [[ "${parent}" == "root" ]]; then
    local sign_extra_args=()
    [[ -n "${offline_key}" ]] && sign_extra_args+=(--offline-key "${offline_key}")
    [[ -n "${hardware}" ]] && sign_extra_args+=(--hardware "${hardware}")
    [[ -n "${slot}" ]] && sign_extra_args+=(--slot "${slot}")
    root_sign_intermediate --csr "${csr_file}" --out "${crt_file}" --days "${days}" --pathlen "${pathlen}" "${sign_extra_args[@]}"
  else
    local parent_dir="${ws}/intermediates/${parent}"
    local parent_cn parent_org parent_country parent_no_encrypt
    parent_cn="$(jq -r '.common_name' "${parent_dir}/ca-meta.json")"
    parent_org="$(jq -r '.org // "HomeCA"' "${parent_dir}/ca-meta.json")"
    parent_country="$(jq -r '.country // "US"' "${parent_dir}/ca-meta.json")"
    parent_no_encrypt="$(jq -r '.no_encrypt // 1' "${parent_dir}/ca-meta.json")"

    local parent_sign_cnf="${parent_dir}/openssl.sign.cnf"
    render_intermediate_config "${parent_dir}" "${parent_cn}" "${parent_org}" "${parent_country}" "${days}" "${pathlen}" "${parent_sign_cnf}"

    local parent_pass_args=()
    if [[ "${parent_no_encrypt}" != "1" ]]; then
      if [[ -n "${HOMECA_PASSPHRASE_FILE:-}" && -f "${HOMECA_PASSPHRASE_FILE}" ]]; then
        parent_pass_args=(-passin "file:${HOMECA_PASSPHRASE_FILE}")
      else
        parent_pass_args=(-passin "pass:homeca-default-pass")
      fi
    fi

    openssl ca -batch -config "${parent_sign_cnf}" \
      "${parent_pass_args[@]}" \
      -extensions v3_intermediate_ca \
      -days "${days}" -notext -md sha256 \
      -in "${csr_file}" \
      -out "${crt_file}" >/dev/null 2>&1 \
      || { rm -f "${parent_sign_cnf}"; homeca_die "${EXIT_CRYPTO_ERR}" "Parent Intermediate CA '${parent}' failed to sign '${name}'"; }

    rm -f "${parent_sign_cnf}"
    chmod 0644 "${crt_file}"
  fi

  intermediate_finalize_active "${name}" "${parent_type}" "${parent}" "${subject}" "${cn}" "${org}" "${country}" "${key_type}" "${json_pathlen}" "${no_encrypt}" "${created_at}"
}

intermediate_finalize_active() {
  local name="$1"
  local parent_type="$2"
  local parent="$3"
  local subject="$4"
  local cn="$5"
  local org="$6"
  local country="$7"
  local key_type="$8"
  local json_pathlen="$9"
  local no_encrypt="${10}"
  local created_at="${11}"

  local ws root_dir int_dir crt_file
  ws="$(homeca_workspace_dir)"
  root_dir="${ws}/root"
  int_dir="${ws}/intermediates/${name}"
  crt_file="${int_dir}/certs/intermediate.crt.pem"

  # Assemble chain.pem (ordered intermediates: this intermediate -> parent intermediate(s))
  # and root-chain.pem (this intermediate -> parent intermediate(s) -> Root CA)
  if [[ "${parent}" == "root" ]]; then
    cp "${crt_file}" "${int_dir}/certs/chain.pem"
    if [[ -f "${root_dir}/certs/ca.crt.pem" ]]; then
      cat "${crt_file}" "${root_dir}/certs/ca.crt.pem" > "${int_dir}/certs/root-chain.pem"
    else
      cp "${crt_file}" "${int_dir}/certs/root-chain.pem"
    fi
  else
    local parent_dir="${ws}/intermediates/${parent}"
    cat "${crt_file}" "${parent_dir}/certs/chain.pem" > "${int_dir}/certs/chain.pem"
    cat "${crt_file}" "${parent_dir}/certs/root-chain.pem" > "${int_dir}/certs/root-chain.pem"
  fi
  chmod 0644 "${int_dir}/certs/chain.pem" "${int_dir}/certs/root-chain.pem"

  local serial not_before not_after
  serial="$(homeca_cert_serial "${crt_file}")"
  not_before="$(homeca_cert_not_before_iso "${crt_file}")"
  not_after="$(homeca_cert_not_after_iso "${crt_file}")"

  cat > "${int_dir}/ca-meta.json" <<EOF
{
  "id": "${name}",
  "type": "intermediate",
  "parent_type": "${parent_type}",
  "parent_id": "${parent}",
  "subject": "${subject}",
  "common_name": "${cn}",
  "org": "${org}",
  "country": "${country}",
  "key_type": "${key_type}",
  "pathlen": ${json_pathlen},
  "serial": "${serial}",
  "not_before": "${not_before}",
  "not_after": "${not_after}",
  "no_encrypt": ${no_encrypt},
  "status": "Active",
  "created_at": "${created_at}"
}
EOF

  # Generate initial Intermediate CRL
  local pass_args=()
  if [[ "${no_encrypt}" != "1" ]]; then
    if [[ -n "${HOMECA_PASSPHRASE_FILE:-}" && -f "${HOMECA_PASSPHRASE_FILE}" ]]; then
      pass_args=(-passin "file:${HOMECA_PASSPHRASE_FILE}")
    else
      pass_args=(-passin "pass:homeca-default-pass")
    fi
  fi
  openssl ca -config "${int_dir}/openssl.cnf" "${pass_args[@]}" -gencrl -out "${int_dir}/crl/intermediate.crl.pem" >/dev/null 2>&1 || true

  homeca_audit_log "intermediate.init" "${name}" "${serial}" "${subject}" "success" "Initialized Intermediate CA '${name}' under '${parent}' (pathlen:${json_pathlen})"
  homeca_log_info "Intermediate CA '${name}' active at ${int_dir}"
}

intermediate_import_cert() {
  local name=""
  local cert_path=""
  local root_cert_path=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --name) name="${2:-}"; shift 2 ;;
      --cert) cert_path="${2:-}"; shift 2 ;;
      --root-cert) root_cert_path="${2:-}"; shift 2 ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'intermediate import-cert': $1" ;;
    esac
  done

  if [[ -z "${name}" || -z "${cert_path}" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Both --name and --cert are required for 'intermediate import-cert'"
  fi
  if [[ ! -f "${cert_path}" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Certificate file not found: ${cert_path}"
  fi

  local ws root_dir int_dir
  ws="$(homeca_workspace_dir)"
  root_dir="${ws}/root"
  int_dir="${ws}/intermediates/${name}"

  if [[ ! -f "${int_dir}/ca-meta.json" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Intermediate CA '${name}' does not exist"
  fi

  if [[ -n "${root_cert_path}" && -f "${root_cert_path}" ]]; then
    mkdir -p "${root_dir}/certs"
    cp "${root_cert_path}" "${root_dir}/certs/ca.crt.pem"
  fi

  cp "${cert_path}" "${int_dir}/certs/intermediate.crt.pem"
  chmod 0644 "${int_dir}/certs/intermediate.crt.pem"

  local parent_type parent subject cn org country key_type json_pathlen no_encrypt created_at
  parent_type="$(jq -r '.parent_type' "${int_dir}/ca-meta.json")"
  parent="$(jq -r '.parent_id' "${int_dir}/ca-meta.json")"
  subject="$(jq -r '.subject' "${int_dir}/ca-meta.json")"
  cn="$(jq -r '.common_name' "${int_dir}/ca-meta.json")"
  org="$(jq -r '.org // "HomeCA"' "${int_dir}/ca-meta.json")"
  country="$(jq -r '.country // "US"' "${int_dir}/ca-meta.json")"
  key_type="$(jq -r '.key_type' "${int_dir}/ca-meta.json")"
  json_pathlen="$(jq -r '.pathlen' "${int_dir}/ca-meta.json")"
  no_encrypt="$(jq -r '.no_encrypt // 1' "${int_dir}/ca-meta.json")"
  created_at="$(jq -r '.created_at' "${int_dir}/ca-meta.json")"

  intermediate_finalize_active "${name}" "${parent_type}" "${parent}" "${subject}" "${cn}" "${org}" "${country}" "${key_type}" "${json_pathlen}" "${no_encrypt}" "${created_at}"
  homeca_audit_log "intermediate.import-cert" "${name}" "$(homeca_cert_serial "${int_dir}/certs/intermediate.crt.pem")" "${subject}" "success" "Imported signed certificate for Intermediate CA '${name}'"
}

intermediate_list() {
  local ws
  ws="$(homeca_workspace_dir)"
  local ints_dir="${ws}/intermediates"

  shopt -s nullglob
  local meta_files=("${ints_dir}"/*/ca-meta.json)

  if [[ "${HOMECA_OUTPUT_JSON:-0}" == "1" ]]; then
    if [[ ${#meta_files[@]} -eq 0 ]]; then
      printf "[]\n"
    else
      jq -s '.' "${meta_files[@]}"
    fi
    return 0
  fi

  if [[ ${#meta_files[@]} -eq 0 ]]; then
    printf "No Intermediate CAs configured in %s\n" "${ws}"
    return 0
  fi

  printf "%-18s %-12s %-16s %-8s %-12s %-22s %s\n" "NAME" "TOPOLOGY" "PARENT" "PATHLEN" "STATUS" "EXPIRES" "COMMON NAME"
  printf "%-18s %-12s %-16s %-8s %-12s %-22s %s\n" "------------------" "------------" "----------------" "--------" "------------" "----------------------" "--------------------"
  for mf in "${meta_files[@]}"; do
    local id ptype pid plen status exp cn topo
    id="$(jq -r '.id' "${mf}")"
    ptype="$(jq -r '.parent_type' "${mf}")"
    pid="$(jq -r '.parent_id' "${mf}")"
    plen="$(jq -r '.pathlen // "none"' "${mf}")"
    status="$(jq -r '.status' "${mf}")"
    exp="$(jq -r '.not_after // "N/A"' "${mf}")"
    cn="$(jq -r '.common_name' "${mf}")"
    if [[ "${ptype}" == "root" ]]; then
      topo="parallel"
    else
      topo="series"
    fi
    printf "%-18s %-12s %-16s %-8s %-12s %-22s %s\n" "${id}" "${topo}" "${pid}" "${plen}" "${status}" "${exp}" "${cn}"
  done
}

intermediate_export() {
  local name=""
  local out_dir=""
  local exclude_root="0"
  local encrypt_key="0"
  local pkcs12="0"
  local pkcs12_pass=""
  local cert_manager="0"
  local manifest_out=""
  local issuer_kind="ClusterIssuer"
  local issuer_name=""
  local secret_name=""
  local namespace=""
  local force="0"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --name) name="${2:-}"; shift 2 ;;
      --out-dir) out_dir="${2:-}"; shift 2 ;;
      --exclude-root) exclude_root="1"; shift ;;
      --encrypt-key) encrypt_key="1"; shift ;;
      --pkcs12|--pfx) pkcs12="1"; shift ;;
      --pkcs12-pass) pkcs12_pass="${2:-}"; shift 2 ;;
      --cert-manager) cert_manager="1"; shift ;;
      --manifest-out) manifest_out="${2:-}"; cert_manager="1"; shift 2 ;;
      --issuer-kind) issuer_kind="${2:-}"; shift 2 ;;
      --issuer-name) issuer_name="${2:-}"; shift 2 ;;
      --secret-name) secret_name="${2:-}"; shift 2 ;;
      --namespace) namespace="${2:-}"; shift 2 ;;
      --force) force="1"; shift ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'intermediate export': $1" ;;
    esac
  done

  if [[ -z "${name}" ]]; then
    if homeca_is_non_interactive; then
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --name for 'intermediate export'"
    elif declare -F ui_choose_intermediate >/dev/null 2>&1; then
      name="$(ui_choose_intermediate)"
    else
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --name for 'intermediate export'"
    fi
  fi

  if [[ -z "${out_dir}" && -z "${manifest_out}" ]]; then
    if homeca_is_non_interactive; then
      homeca_die "${EXIT_INVALID_ARGS}" "Either --out-dir or --manifest-out is required for 'intermediate export'"
    elif declare -F ui_input >/dev/null 2>&1; then
      out_dir="$(ui_input "Output directory for exported Intermediate CA bundle" "./export-${name}")"
    else
      homeca_die "${EXIT_INVALID_ARGS}" "Either --out-dir or --manifest-out is required for 'intermediate export'"
    fi
  fi

  if [[ "${issuer_kind}" != "ClusterIssuer" && "${issuer_kind}" != "Issuer" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Invalid --issuer-kind '${issuer_kind}' (expected ClusterIssuer or Issuer)"
  fi

  local ws root_dir int_dir
  ws="$(homeca_workspace_dir)"
  root_dir="${ws}/root"
  int_dir="${ws}/intermediates/${name}"

  if [[ ! -f "${int_dir}/ca-meta.json" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Intermediate CA '${name}' does not exist"
  fi

  local status subject serial
  status="$(jq -r '.status' "${int_dir}/ca-meta.json")"
  subject="$(jq -r '.subject' "${int_dir}/ca-meta.json")"
  serial="$(jq -r '.serial // "NONE"' "${int_dir}/ca-meta.json")"

  if [[ "${status}" != "Active" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Intermediate CA '${name}' is not Active (status: ${status})"
  fi

  local src_crt="${int_dir}/certs/intermediate.crt.pem"
  local src_key="${int_dir}/private/intermediate.key.pem"
  local src_root_crt="${root_dir}/certs/ca.crt.pem"
  local src_chain="${int_dir}/certs/root-chain.pem"
  if [[ "${exclude_root}" == "1" ]]; then
    src_chain="${int_dir}/certs/chain.pem"
  fi

  if [[ ! -f "${src_crt}" || ! -f "${src_key}" || ! -f "${src_chain}" || ! -f "${src_root_crt}" ]]; then
    homeca_die "${EXIT_CRYPTO_ERR}" "Intermediate CA '${name}' is missing required certificate, key, or chain files"
  fi

  if [[ -z "${issuer_name}" ]]; then
    issuer_name="${name}-ca-issuer"
  fi
  if [[ -z "${secret_name}" ]]; then
    secret_name="${name}-ca-secret"
  fi
  if [[ -z "${namespace}" ]]; then
    if [[ "${issuer_kind}" == "ClusterIssuer" ]]; then
      namespace="cert-manager"
    else
      namespace="default"
    fi
  fi
  if [[ "${cert_manager}" == "1" && -z "${manifest_out}" && -n "${out_dir}" ]]; then
    manifest_out="${out_dir}/cert-manager-issuer.yaml"
  fi

  # Check conflict protection
  if [[ "${force}" != "1" ]]; then
    if [[ -n "${out_dir}" ]]; then
      for target_file in \
        "${out_dir}/intermediate.crt.pem" \
        "${out_dir}/intermediate.key.pem" \
        "${out_dir}/fullchain.pem" \
        "${out_dir}/ca.crt.pem"; do
        if [[ -f "${target_file}" ]]; then
          homeca_die "${EXIT_CONFLICT}" "Export file already exists: ${target_file}. Use --force to overwrite."
        fi
      done
      if [[ "${pkcs12}" == "1" && -f "${out_dir}/intermediate.p12" ]]; then
        homeca_die "${EXIT_CONFLICT}" "Export file already exists: ${out_dir}/intermediate.p12. Use --force to overwrite."
      fi
    fi
    if [[ -n "${manifest_out}" && -f "${manifest_out}" ]]; then
      homeca_die "${EXIT_CONFLICT}" "Manifest file already exists: ${manifest_out}. Use --force to overwrite."
    fi
  fi

  # Export directory bundle if --out-dir is specified
  if [[ -n "${out_dir}" ]]; then
    mkdir -p "${out_dir}"
    cp "${src_crt}" "${out_dir}/intermediate.crt.pem"
    cp "${src_chain}" "${out_dir}/fullchain.pem"
    cp "${src_root_crt}" "${out_dir}/ca.crt.pem"
    chmod 0644 "${out_dir}/intermediate.crt.pem" "${out_dir}/fullchain.pem" "${out_dir}/ca.crt.pem"

    homeca_export_private_key "${src_key}" "${out_dir}/intermediate.key.pem" "${encrypt_key}"

    if [[ "${pkcs12}" == "1" ]]; then
      local tmp_unenc="${out_dir}/.tmp.key.pem"
      homeca_export_private_key "${src_key}" "${tmp_unenc}" "0"
      local old_umask
      old_umask="$(umask)"
      umask 077
      openssl pkcs12 -export \
        -inkey "${tmp_unenc}" \
        -in "${src_crt}" \
        -certfile "${src_chain}" \
        -passout "pass:${pkcs12_pass}" \
        -out "${out_dir}/intermediate.p12" >/dev/null 2>&1 \
        || { rm -f "${tmp_unenc}"; umask "${old_umask}"; homeca_die "${EXIT_CRYPTO_ERR}" "Failed to export PKCS#12 archive for '${name}'"; }
      rm -f "${tmp_unenc}"
      umask "${old_umask}"
      homeca_secure_key_file "${out_dir}/intermediate.p12"
    fi
    homeca_log_info "Exported Intermediate CA '${name}' issuer bundle to ${out_dir}"
  fi

  # Render cert-manager YAML manifest if requested
  if [[ "${cert_manager}" == "1" && -n "${manifest_out}" ]]; then
    render_cert_manager_manifest \
      "${secret_name}" \
      "${namespace}" \
      "${issuer_kind}" \
      "${issuer_name}" \
      "${src_chain}" \
      "${src_key}" \
      "${src_root_crt}" \
      "${manifest_out}"
    homeca_log_info "Exported cert-manager ${issuer_kind} manifest to ${manifest_out}"
  fi

  homeca_audit_log "intermediate.export" "${name}" "${serial}" "${subject}" "success" "Exported Intermediate CA '${name}' (out_dir:${out_dir:-none}, cert_manager:${cert_manager}, manifest:${manifest_out:-none})"
}
