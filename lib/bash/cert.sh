#!/usr/bin/env bash
# End-entity Leaf Certificate operations for HomeCA (Bash)

# Requires lib/bash/common.sh, lib/bash/config.sh

cert_create() {
  local ca_slug=""
  local name=""
  local cn=""
  local raw_sans=""
  local profile="server"
  local days="397"
  local key_type="ecdsa-p256"
  local full_chain="0"
  local include_root="0"
  local out_dir=""
  local pkcs12="0"
  local pkcs12_pass=""
  local no_encrypt="1"
  local force="0"
  local reuse_key_path=""
  local replaces_serial=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --ca) ca_slug="${2:-}"; shift 2 ;;
      --name) name="${2:-}"; shift 2 ;;
      --cn) cn="${2:-}"; shift 2 ;;
      --san)
        if [[ -z "${raw_sans}" ]]; then
          raw_sans="${2:-}"
        else
          raw_sans="${raw_sans},${2:-}"
        fi
        shift 2
        ;;
      --profile) profile="${2:-}"; shift 2 ;;
      --days) days="${2:-}"; shift 2 ;;
      --key-type) key_type="${2:-}"; shift 2 ;;
      --full-chain) full_chain="1"; shift ;;
      --include-root) include_root="1"; shift ;;
      --out-dir) out_dir="${2:-}"; shift 2 ;;
      --pkcs12|--pfx) pkcs12="1"; shift ;;
      --pkcs12-pass) pkcs12_pass="${2:-}"; shift 2 ;;
      --no-encrypt) no_encrypt="1"; shift ;;
      --force) force="1"; shift ;;
      --internal-reuse-key) reuse_key_path="${2:-}"; shift 2 ;;
      --internal-replaces-serial) replaces_serial="${2:-}"; shift 2 ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'cert create': $1" ;;
    esac
  done

  if [[ -z "${ca_slug}" ]]; then
    if homeca_is_non_interactive; then
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --ca for 'cert create'"
    elif declare -F ui_choose_intermediate >/dev/null 2>&1; then
      ca_slug="$(ui_choose_intermediate)"
    else
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --ca for 'cert create'"
    fi
  fi

  if [[ -z "${cn}" ]]; then
    if homeca_is_non_interactive; then
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --cn for 'cert create'"
    elif declare -F ui_input >/dev/null 2>&1; then
      cn="$(ui_input "Certificate Common Name (CN)" "service.home.arpa")"
    else
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --cn for 'cert create'"
    fi
  fi

  if [[ -z "${name}" ]]; then
    name="${cn}"
  fi

  homeca_ensure_workspace_root
  local ws int_dir
  ws="$(homeca_workspace_dir)"
  int_dir="${ws}/intermediates/${ca_slug}"

  if [[ ! -f "${int_dir}/ca-meta.json" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Intermediate CA '${ca_slug}' does not exist"
  fi

  local int_status int_not_after int_org int_country int_no_encrypt
  int_status="$(jq -r '.status' "${int_dir}/ca-meta.json")"
  if [[ "${int_status}" != "Active" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Intermediate CA '${ca_slug}' is not Active (status: ${int_status})"
  fi

  int_not_after="$(jq -r '.not_after' "${int_dir}/ca-meta.json")"
  int_org="$(jq -r '.org // "HomeCA"' "${int_dir}/ca-meta.json")"
  int_country="$(jq -r '.country // "US"' "${int_dir}/ca-meta.json")"
  int_no_encrypt="$(jq -r '.no_encrypt // 1' "${int_dir}/ca-meta.json")"

  # Check requested validity against issuing Intermediate CA remaining validity
  local now_epoch int_end_epoch req_end_epoch
  now_epoch="$(date -u +"%s")"
  int_end_epoch="$(homeca_iso_to_epoch "${int_not_after}")"
  if [[ "${now_epoch}" -ge "${int_end_epoch}" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Intermediate CA '${ca_slug}' is expired (${int_not_after})"
  fi
  req_end_epoch=$((now_epoch + days * 86400))
  # Allow 1 day clock tolerance
  if [[ "${req_end_epoch}" -gt $((int_end_epoch + 86400)) ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Requested validity (${days} days) exceeds remaining validity of Intermediate CA '${ca_slug}' (expires ${int_not_after})"
  fi

  local san_normalized
  san_normalized="$(homeca_validate_and_normalize_sans "${raw_sans}" "${cn}")"

  local cert_dir="${int_dir}/issued/${name}"
  if [[ -d "${cert_dir}" && "${force}" != "1" && -z "${replaces_serial}" ]]; then
    homeca_die "${EXIT_CONFLICT}" "Certificate '${name}' already exists under '${ca_slug}'. Use --force or 'cert renew'."
  fi

  mkdir -p "${cert_dir}/certs" "${cert_dir}/csr"
  homeca_secure_dir "${cert_dir}/private"

  local key_file="${cert_dir}/private/${name}.key.pem"
  local csr_file="${cert_dir}/csr/${name}.csr.pem"
  local crt_file="${cert_dir}/certs/${name}.crt.pem"
  local ext_file="${cert_dir}/ext.cnf"

  if [[ -n "${reuse_key_path}" && -f "${reuse_key_path}" ]]; then
    if [[ "${reuse_key_path}" != "${key_file}" ]]; then
      cp "${reuse_key_path}" "${key_file}"
    fi
    homeca_secure_key_file "${key_file}"
  else
    homeca_generate_private_key "${key_file}" "${key_type}" "${no_encrypt}"
  fi

  render_leaf_ext "${profile}" "${san_normalized}" "${ext_file}"

  local subject="/C=${int_country}/O=${int_org}/CN=${cn}"
  openssl req -config "${int_dir}/openssl.cnf" -new -sha256 \
    -key "${key_file}" \
    -subj "${subject}" \
    -out "${csr_file}" >/dev/null 2>&1 \
    || homeca_die "${EXIT_CRYPTO_ERR}" "Failed to generate CSR for '${name}'"

  local pass_args=()
  if [[ "${int_no_encrypt}" != "1" ]]; then
    if [[ -n "${HOMECA_PASSPHRASE_FILE:-}" && -f "${HOMECA_PASSPHRASE_FILE}" ]]; then
      pass_args=(-passin "file:${HOMECA_PASSPHRASE_FILE}")
    else
      pass_args=(-passin "pass:homeca-default-pass")
    fi
  fi

  openssl ca -batch -config "${int_dir}/openssl.cnf" \
    "${pass_args[@]}" \
    -extfile "${ext_file}" \
    -days "${days}" -notext -md sha256 \
    -in "${csr_file}" \
    -out "${crt_file}" >/dev/null 2>&1 \
    || homeca_die "${EXIT_CRYPTO_ERR}" "Failed to sign leaf certificate '${name}'"

  chmod 0644 "${crt_file}"

  local fullchain_rel="null"
  local pkcs12_rel="null"

  if [[ "${full_chain}" == "1" || "${include_root}" == "1" || "${pkcs12}" == "1" || -n "${out_dir}" ]]; then
    local export_args=(--ca "${ca_slug}" --name "${name}")
    [[ "${include_root}" == "1" ]] && export_args+=(--include-root)
    [[ "${pkcs12}" == "1" ]] && export_args+=(--pkcs12 --pkcs12-pass "${pkcs12_pass}")
    [[ -n "${out_dir}" ]] && export_args+=(--out-dir "${out_dir}")
    cert_export_chain "${export_args[@]}" --internal-quiet
  fi

  if [[ -f "${cert_dir}/certs/${name}.fullchain.pem" ]]; then
    fullchain_rel="\"intermediates/${ca_slug}/issued/${name}/certs/${name}.fullchain.pem\""
  fi
  if [[ -f "${cert_dir}/certs/${name}.p12" ]]; then
    pkcs12_rel="\"intermediates/${ca_slug}/issued/${name}/certs/${name}.p12\""
  fi

  local serial not_before not_after
  serial="$(homeca_cert_serial "${crt_file}")"
  not_before="$(homeca_cert_not_before_iso "${crt_file}")"
  not_after="$(homeca_cert_not_after_iso "${crt_file}")"

  # Build JSON array of SANs
  local sans_json
  sans_json="$(printf "%s" "${san_normalized}" | jq -R 'split(", ")')"
  local replaces_json="null"
  if [[ -n "${replaces_serial}" ]]; then
    replaces_json="\"${replaces_serial}\""
  fi

  local record_json
  record_json="$(cat <<EOF
{
  "cert_id": "${ca_slug}:${serial}",
  "slug": "${name}",
  "serial": "${serial}",
  "ca_id": "${ca_slug}",
  "profile": "${profile}",
  "subject": "${subject}",
  "common_name": "${cn}",
  "sans": ${sans_json},
  "key_type": "${key_type}",
  "days": ${days},
  "not_before": "${not_before}",
  "not_after": "${not_after}",
  "status": "Active",
  "revoked_at": null,
  "revocation_reason": null,
  "replaces_serial": ${replaces_json},
  "replaced_by_serial": null,
  "cert_path": "intermediates/${ca_slug}/issued/${name}/certs/${name}.crt.pem",
  "key_path": "intermediates/${ca_slug}/issued/${name}/private/${name}.key.pem",
  "fullchain_path": ${fullchain_rel},
  "pkcs12_path": ${pkcs12_rel}
}
EOF
)"

  printf "%s\n" "${record_json}" > "${cert_dir}/cert-meta.json"

  # Append record to $HOMECA_DIR/inventory.json
  local tmp_inv="${ws}/inventory.json.tmp"
  jq --argjson rec "${record_json}" '.items += [$rec]' "${ws}/inventory.json" > "${tmp_inv}"
  mv "${tmp_inv}" "${ws}/inventory.json"

  homeca_audit_log "cert.issue" "${ca_slug}" "${serial}" "${subject}" "success" "Issued ${profile} certificate '${name}' (${days} days)"
  homeca_log_info "Issued certificate '${name}' (serial: ${serial}) under '${ca_slug}'"
}

cert_export_chain() {
  local ca_slug=""
  local name=""
  local include_root="0"
  local pkcs12="0"
  local pkcs12_pass=""
  local out_dir=""
  local quiet="0"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --ca) ca_slug="${2:-}"; shift 2 ;;
      --name) name="${2:-}"; shift 2 ;;
      --include-root) include_root="1"; shift ;;
      --pkcs12|--pfx) pkcs12="1"; shift ;;
      --pkcs12-pass) pkcs12_pass="${2:-}"; shift 2 ;;
      --out-dir) out_dir="${2:-}"; shift 2 ;;
      --internal-quiet) quiet="1"; shift ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'cert export-chain': $1" ;;
    esac
  done

  if [[ -z "${ca_slug}" || -z "${name}" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Both --ca and --name are required for 'cert export-chain'"
  fi

  local ws int_dir cert_dir
  ws="$(homeca_workspace_dir)"
  int_dir="${ws}/intermediates/${ca_slug}"
  cert_dir="${int_dir}/issued/${name}"

  local crt_file="${cert_dir}/certs/${name}.crt.pem"
  local key_file="${cert_dir}/private/${name}.key.pem"
  local fullchain_file="${cert_dir}/certs/${name}.fullchain.pem"
  local fullchain_root_file="${cert_dir}/certs/${name}.fullchain-root.pem"
  local p12_file="${cert_dir}/certs/${name}.p12"

  if [[ ! -f "${crt_file}" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Certificate '${name}' not found under Intermediate CA '${ca_slug}'"
  fi

  # Assemble fullchain.pem (leaf + intermediate chain)
  cat "${crt_file}" "${int_dir}/certs/chain.pem" > "${fullchain_file}"
  chmod 0644 "${fullchain_file}"

  if [[ "${include_root}" == "1" ]]; then
    cat "${crt_file}" "${int_dir}/certs/root-chain.pem" > "${fullchain_root_file}"
    chmod 0644 "${fullchain_root_file}"
  fi

  if [[ "${pkcs12}" == "1" ]]; then
    openssl pkcs12 -export \
      -inkey "${key_file}" \
      -in "${crt_file}" \
      -certfile "${int_dir}/certs/root-chain.pem" \
      -passout "pass:${pkcs12_pass}" \
      -out "${p12_file}" >/dev/null 2>&1 \
      || homeca_die "${EXIT_CRYPTO_ERR}" "Failed to export PKCS#12 archive for '${name}'"
    chmod 0600 "${p12_file}"
  fi

  if [[ -n "${out_dir}" ]]; then
    mkdir -p "${out_dir}"
    cp "${crt_file}" "${out_dir}/"
    cp "${key_file}" "${out_dir}/"
    chmod 0600 "${out_dir}/$(basename "${key_file}")"
    cp "${fullchain_file}" "${out_dir}/"
    [[ -f "${fullchain_root_file}" ]] && cp "${fullchain_root_file}" "${out_dir}/"
    [[ -f "${p12_file}" ]] && cp "${p12_file}" "${out_dir}/" && chmod 0600 "${out_dir}/$(basename "${p12_file}")"
  fi

  # Update inventory.json paths if record already exists
  if [[ -f "${ws}/inventory.json" ]]; then
    local serial fc_rel p12_rel tmp_inv
    serial="$(homeca_cert_serial "${crt_file}")"
    fc_rel="intermediates/${ca_slug}/issued/${name}/certs/${name}.fullchain.pem"
    p12_rel=""
    [[ -f "${p12_file}" ]] && p12_rel="intermediates/${ca_slug}/issued/${name}/certs/${name}.p12"
    tmp_inv="${ws}/inventory.json.tmp"
    jq --arg cid "${ca_slug}:${serial}" --arg fc "${fc_rel}" --arg p12 "${p12_rel}" '
      .items |= map(
        if .cert_id == $cid then
          .fullchain_path = $fc |
          (if $p12 != "" then .pkcs12_path = $p12 else . end)
        else . end
      )
    ' "${ws}/inventory.json" > "${tmp_inv}"
    mv "${tmp_inv}" "${ws}/inventory.json"
  fi

  if [[ "${quiet}" != "1" ]]; then
    local serial subject
    serial="$(homeca_cert_serial "${crt_file}")"
    subject="$(openssl x509 -in "${crt_file}" -noout -subject | sed 's/^subject=//')"
    homeca_audit_log "cert.export-chain" "${ca_slug}" "${serial}" "${subject}" "success" "Exported full chain for '${name}'"
    homeca_log_info "Exported chain bundle for '${name}' at ${fullchain_file}"
  fi
}

cert_revoke() {
  local ca_slug=""
  local name=""
  local serial=""
  local reason="unspecified"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --ca) ca_slug="${2:-}"; shift 2 ;;
      --name) name="${2:-}"; shift 2 ;;
      --serial) serial="${2:-}"; shift 2 ;;
      --reason) reason="${2:-}"; shift 2 ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'cert revoke': $1" ;;
    esac
  done

  if [[ -z "${ca_slug}" ]] || [[ -z "${name}" && -z "${serial}" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Both --ca and (--name or --serial) are required for 'cert revoke'"
  fi

  local ws int_dir
  ws="$(homeca_workspace_dir)"
  int_dir="${ws}/intermediates/${ca_slug}"

  if [[ ! -f "${int_dir}/ca-meta.json" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Intermediate CA '${ca_slug}' does not exist"
  fi

  local target_crt=""
  if [[ -n "${serial}" ]]; then
    target_crt="${int_dir}/newcerts/${serial}.pem"
  else
    # Find latest active cert record for slug in inventory.json
    serial="$(jq -r --arg ca "${ca_slug}" --arg slug "${name}" '
      [.items[] | select(.ca_id == $ca and .slug == $slug and .status == "Active")] | last | .serial // empty
    ' "${ws}/inventory.json")"
    if [[ -n "${serial}" && -f "${int_dir}/newcerts/${serial}.pem" ]]; then
      target_crt="${int_dir}/newcerts/${serial}.pem"
    elif [[ -f "${int_dir}/issued/${name}/certs/${name}.crt.pem" ]]; then
      target_crt="${int_dir}/issued/${name}/certs/${name}.crt.pem"
      serial="$(homeca_cert_serial "${target_crt}")"
    fi
  fi

  if [[ -z "${target_crt}" || ! -f "${target_crt}" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Target certificate not found for revocation under '${ca_slug}'"
  fi

  local int_no_encrypt
  int_no_encrypt="$(jq -r '.no_encrypt // 1' "${int_dir}/ca-meta.json")"
  local pass_args=()
  if [[ "${int_no_encrypt}" != "1" ]]; then
    if [[ -n "${HOMECA_PASSPHRASE_FILE:-}" && -f "${HOMECA_PASSPHRASE_FILE}" ]]; then
      pass_args=(-passin "file:${HOMECA_PASSPHRASE_FILE}")
    else
      pass_args=(-passin "pass:homeca-default-pass")
    fi
  fi

  openssl ca -batch -config "${int_dir}/openssl.cnf" \
    "${pass_args[@]}" \
    -revoke "${target_crt}" \
    -crl_reason "${reason}" >/dev/null 2>&1 \
    || homeca_die "${EXIT_CRYPTO_ERR}" "Failed to revoke certificate ${serial}"

  openssl ca -batch -config "${int_dir}/openssl.cnf" \
    "${pass_args[@]}" \
    -gencrl -out "${int_dir}/crl/intermediate.crl.pem" >/dev/null 2>&1 \
    || homeca_die "${EXIT_CRYPTO_ERR}" "Failed to regenerate CRL for '${ca_slug}'"

  local revoked_at tmp_inv
  revoked_at="$(homeca_now_utc)"
  tmp_inv="${ws}/inventory.json.tmp"
  jq --arg cid "${ca_slug}:${serial}" --arg rat "${revoked_at}" --arg rsn "${reason}" '
    .items |= map(
      if .cert_id == $cid then
        .status = "Revoked" | .revoked_at = $rat | .revocation_reason = $rsn
      else . end
    )
  ' "${ws}/inventory.json" > "${tmp_inv}"
  mv "${tmp_inv}" "${ws}/inventory.json"

  homeca_audit_log "cert.revoke" "${ca_slug}" "${serial}" "${name:-${serial}}" "success" "Revoked certificate (reason: ${reason}) and updated CRL"
  homeca_log_info "Revoked certificate ${serial} under '${ca_slug}' (reason: ${reason})"
}
