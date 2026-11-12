#!/usr/bin/env bash
# OS Trust Store (Debian & RHEL), Java Keystore/Truststore, and Active Directory Distribution for HomeCA (Bash)

# Requires lib/bash/common.sh

trust_detect_linux_distro() {
  local requested="${1:-auto}"
  local target_root="${2:-/}"

  if [[ "${requested}" == "debian" || "${requested}" == "rhel" ]]; then
    printf "%s" "${requested}"
    return 0
  fi
  if [[ "${requested}" != "auto" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Unsupported --distro '${requested}' (expected auto, debian, or rhel)"
  fi

  local os_release="${target_root%/}/etc/os-release"
  if [[ -f "${os_release}" ]]; then
    local id_line
    id_line="$(grep -E '^(ID|ID_LIKE)=' "${os_release}" 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)"
    if [[ "${id_line}" =~ (debian|ubuntu|mint|kali|pop|raspbian) ]]; then
      printf "debian"
      return 0
    elif [[ "${id_line}" =~ (rhel|fedora|centos|rocky|almalinux|ol|amzn) ]]; then
      printf "rhel"
      return 0
    fi
  fi

  if [[ -d "${target_root%/}/etc/pki/ca-trust/source/anchors" ]] || command -v update-ca-trust >/dev/null 2>&1; then
    printf "rhel"
    return 0
  fi
  if [[ -d "${target_root%/}/usr/local/share/ca-certificates" ]] || command -v update-ca-certificates >/dev/null 2>&1; then
    printf "debian"
    return 0
  fi

  homeca_die "${EXIT_TRUST_PRIVILEGE}" "Could not auto-detect supported Linux trust store (Debian update-ca-certificates or RHEL update-ca-trust). Specify --distro <debian|rhel> and/or --target-root <path>."
}

trust_validate_java_storepass() {
  local storepass="$1"
  if [[ ${#storepass} -lt 6 ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Java keystore password (--storepass) must be at least 6 characters long"
  fi
}

trust_install_os() {
  local distro="auto"
  local target_root="/"
  local root_only="0"
  local ca_filter=""
  local prefix="homeca"
  local no_update="0"
  local win_scope=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --distro) distro="${2:-}"; shift 2 ;;
      --target-root) target_root="${2:-/}"; shift 2 ;;
      --root-only) root_only="1"; shift ;;
      --ca) ca_filter="${2:-}"; shift 2 ;;
      --prefix) prefix="${2:-homeca}"; shift 2 ;;
      --no-update) no_update="1"; shift ;;
      --scope) win_scope="${2:-}"; shift 2 ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'trust install-os': $1" ;;
    esac
  done

  if [[ -n "${win_scope}" && "${win_scope}" != "LocalMachine" && "${win_scope}" != "CurrentUser" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Invalid Windows Certificate Store --scope '${win_scope}' (expected LocalMachine or CurrentUser)"
  fi

  local ca_entries
  ca_entries="$(homeca_resolve_trust_ca_list "${root_only}" "${ca_filter}")"

  # Windows Certificate Store path (when --scope or HOMECA_WIN_STORE_MOCK_DIR is set)
  if [[ -n "${win_scope}" || -n "${HOMECA_WIN_STORE_MOCK_DIR:-}" ]]; then
    local scope="${win_scope:-LocalMachine}"
    while IFS='|' read -r ca_id cert_path serial subject; do
      [[ -z "${ca_id}" ]] && continue
      local store_name="CA"
      [[ "${ca_id}" == "root" ]] && store_name="Root"

      if [[ -n "${HOMECA_WIN_STORE_MOCK_DIR:-}" ]]; then
        local mock_store="${HOMECA_WIN_STORE_MOCK_DIR}/${scope}/${store_name}"
        mkdir -p "${mock_store}" \
          || homeca_die "${EXIT_TRUST_PRIVILEGE}" "Insufficient privileges to write to Windows store ${mock_store}"
        cp "${cert_path}" "${mock_store}/${ca_id}.crt.pem"
        chmod 0644 "${mock_store}/${ca_id}.crt.pem"
      elif command -v powershell.exe >/dev/null 2>&1; then
        powershell.exe -NoProfile -Command "Import-Certificate -FilePath '${cert_path}' -CertStoreLocation 'Cert:\\${scope}\\${store_name}' | Out-Null" \
          || homeca_die "${EXIT_TRUST_PRIVILEGE}" "Failed to import '${ca_id}' into Windows Cert:\\${scope}\\${store_name}"
      else
        homeca_die "${EXIT_TRUST_PRIVILEGE}" "Windows Certificate Store is not available on this host"
      fi

      homeca_audit_log "trust.install-os" "${ca_id}" "${serial}" "${subject}" "success" "Imported CA '${ca_id}' into Windows Cert:\\${scope}\\${store_name}"
      homeca_log_info "Imported '${ca_id}' into Windows Cert:\\${scope}\\${store_name}"
    done <<< "${ca_entries}"
    return 0
  fi

  # Linux OS Trust Anchor installation (Debian & RHEL families)
  local resolved_distro
  resolved_distro="$(trust_detect_linux_distro "${distro}" "${target_root}")"

  local anchor_dir=""
  case "${resolved_distro}" in
    debian)
      anchor_dir="${target_root%/}/usr/local/share/ca-certificates"
      ;;
    rhel)
      anchor_dir="${target_root%/}/etc/pki/ca-trust/source/anchors"
      ;;
  esac

  if [[ -d "${anchor_dir}" ]]; then
    if [[ ! -w "${anchor_dir}" ]]; then
      homeca_die "${EXIT_TRUST_PRIVILEGE}" "Insufficient privileges to write to OS trust anchor directory ${anchor_dir}. Re-run with sudo or specify --target-root <path>."
    fi
  else
    mkdir -p "${anchor_dir}" 2>/dev/null \
      || homeca_die "${EXIT_TRUST_PRIVILEGE}" "Insufficient privileges to create OS trust anchor directory ${anchor_dir}. Re-run with sudo or specify --target-root <path>."
  fi

  while IFS='|' read -r ca_id cert_path serial subject; do
    [[ -z "${ca_id}" ]] && continue
    local dest_file="${anchor_dir}/${prefix}-${ca_id}.crt"
    cp "${cert_path}" "${dest_file}" \
      || homeca_die "${EXIT_TRUST_PRIVILEGE}" "Failed to write trust anchor ${dest_file}"
    chmod 0644 "${dest_file}"
    homeca_audit_log "trust.install-os" "${ca_id}" "${serial}" "${subject}" "success" "Installed ${resolved_distro} OS trust anchor at ${dest_file}"
    homeca_log_info "Installed ${resolved_distro} trust anchor: ${dest_file}"
  done <<< "${ca_entries}"

  if [[ "${no_update}" != "1" ]]; then
    if [[ -n "${HOMECA_UPDATE_CA_BIN:-}" ]]; then
      if [[ "${resolved_distro}" == "rhel" ]]; then
        "${HOMECA_UPDATE_CA_BIN}" extract \
          || homeca_die "${EXIT_CRYPTO_ERR}" "Failed to run RHEL trust update command: ${HOMECA_UPDATE_CA_BIN} extract"
      else
        "${HOMECA_UPDATE_CA_BIN}" \
          || homeca_die "${EXIT_CRYPTO_ERR}" "Failed to run Debian trust update command: ${HOMECA_UPDATE_CA_BIN}"
      fi
    elif [[ "${target_root}" == "/" ]]; then
      if [[ "${resolved_distro}" == "rhel" ]]; then
        update-ca-trust extract \
          || homeca_die "${EXIT_CRYPTO_ERR}" "Failed to execute 'update-ca-trust extract'"
      else
        update-ca-certificates \
          || homeca_die "${EXIT_CRYPTO_ERR}" "Failed to execute 'update-ca-certificates'"
      fi
    fi
  fi
}

trust_resolve_keytool() {
  if [[ "${HOMECA_KEYTOOL_BIN+x}" == "x" ]]; then
    if [[ -n "${HOMECA_KEYTOOL_BIN}" && -x "${HOMECA_KEYTOOL_BIN}" ]]; then
      printf "%s" "${HOMECA_KEYTOOL_BIN}"
      return 0
    fi
    return 1
  fi
  if command -v keytool >/dev/null 2>&1; then
    command -v keytool
    return 0
  fi
  return 1
}

trust_resolve_system_cacerts() {
  if [[ -n "${HOMECA_SYSTEM_CACERTS:-}" && -f "${HOMECA_SYSTEM_CACERTS}" ]]; then
    printf "%s" "${HOMECA_SYSTEM_CACERTS}"
    return 0
  fi
  local candidates=(
    "${JAVA_HOME:-}/lib/security/cacerts"
    "/etc/pki/java/cacerts"
    "/etc/ssl/certs/java/cacerts"
  )
  for c in "${candidates[@]}"; do
    if [[ -n "${c}" && -f "${c}" ]]; then
      printf "%s" "${c}"
      return 0
    fi
  done
  return 1
}

trust_java_keystore() {
  local out_file=""
  local format="pkcs12"
  local storepass="changeit"
  local root_only="0"
  local ca_filter=""
  local leaf_slug=""
  local custom_alias=""
  local merge_system="0"
  local force="0"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --out) out_file="${2:-}"; shift 2 ;;
      --format) format="${2:-}"; shift 2 ;;
      --storepass) storepass="${2:-}"; shift 2 ;;
      --root-only) root_only="1"; shift ;;
      --ca) ca_filter="${2:-}"; shift 2 ;;
      --leaf) leaf_slug="${2:-}"; shift 2 ;;
      --alias) custom_alias="${2:-}"; shift 2 ;;
      --merge-system-cacerts) merge_system="1"; shift ;;
      --force) force="1"; shift ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'trust java-keystore': $1" ;;
    esac
  done

  if [[ -z "${out_file}" ]]; then
    if homeca_is_non_interactive; then
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --out for 'trust java-keystore'"
    elif declare -F ui_input >/dev/null 2>&1; then
      out_file="$(ui_input "Output Java Keystore/Truststore File" "./homeca-truststore.p12")"
    else
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --out for 'trust java-keystore'"
    fi
  fi

  trust_validate_java_storepass "${storepass}"

  format="$(printf "%s" "${format}" | tr '[:upper:]' '[:lower:]')"
  if [[ "${format}" != "pkcs12" && "${format}" != "jks" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Unsupported --format '${format}' (expected pkcs12 or jks)"
  fi

  if [[ -f "${out_file}" && "${force}" != "1" ]]; then
    homeca_die "${EXIT_CONFLICT}" "Keystore file already exists at ${out_file}. Use --force to overwrite."
  fi

  local kt_bin=""
  kt_bin="$(trust_resolve_keytool || true)"

  if [[ "${format}" == "jks" && -z "${kt_bin}" ]]; then
    homeca_die "${EXIT_CRYPTO_ERR}" "Java 'keytool' binary is required for --format jks. Install a JRE/JDK or use --format pkcs12."
  fi

  mkdir -p "$(dirname "${out_file}")"

  # Mode 1: Leaf Identity Keystore (--leaf <cert-slug> --ca <int-slug>)
  if [[ -n "${leaf_slug}" ]]; then
    if [[ -z "${ca_filter}" ]]; then
      homeca_die "${EXIT_INVALID_ARGS}" "--ca <intermediate-slug> is required when --leaf <cert-slug> is specified"
    fi
    local ws int_dir issued_dir leaf_crt leaf_key root_chain
    ws="$(homeca_workspace_dir)"
    int_dir="${ws}/intermediates/${ca_filter}"
    issued_dir="${int_dir}/issued/${leaf_slug}"
    leaf_crt="${issued_dir}/certs/${leaf_slug}.crt.pem"
    leaf_key="${issued_dir}/private/${leaf_slug}.key.pem"
    root_chain="${int_dir}/certs/root-chain.pem"

    if [[ ! -f "${leaf_crt}" || ! -f "${leaf_key}" ]]; then
      homeca_die "${EXIT_INVALID_ARGS}" "Issued leaf certificate '${leaf_slug}' not found under Intermediate CA '${ca_filter}'"
    fi

    local entry_alias="${custom_alias:-${leaf_slug}}"
    local tmp_key
    tmp_key="$(mktemp "${TMPDIR:-/tmp}/homeca-jks-key.XXXXXX")"
    homeca_export_private_key "${leaf_key}" "${tmp_key}" "0"

    local old_umask
    old_umask="$(umask)"
    umask 077
    openssl pkcs12 -export \
      -inkey "${tmp_key}" \
      -in "${leaf_crt}" \
      -certfile "${root_chain}" \
      -name "${entry_alias}" \
      -passout "pass:${storepass}" \
      -out "${out_file}" >/dev/null 2>&1 \
      || { rm -f "${tmp_key}"; umask "${old_umask}"; homeca_die "${EXIT_CRYPTO_ERR}" "Failed to generate Java identity keystore at ${out_file}"; }
    rm -f "${tmp_key}"
    umask "${old_umask}"
    homeca_secure_key_file "${out_file}"

    local serial subject
    serial="$(homeca_cert_serial "${leaf_crt}")"
    subject="$(openssl x509 -in "${leaf_crt}" -noout -subject | sed 's/^subject=//')"
    homeca_audit_log "trust.java-keystore" "${ca_filter}" "${serial}" "${subject}" "success" "Generated Java identity keystore for '${leaf_slug}' at ${out_file}"
    homeca_log_info "Generated Java identity keystore at ${out_file}"
    return 0
  fi

  # Mode 2: CA Truststore (Root CA + Active Intermediate CAs by default)
  local ca_entries
  ca_entries="$(homeca_resolve_trust_ca_list "${root_only}" "${ca_filter}")"

  if [[ -n "${kt_bin}" ]]; then
    rm -f "${out_file}"
    if [[ "${merge_system}" == "1" ]]; then
      local sys_cacerts=""
      sys_cacerts="$(trust_resolve_system_cacerts)" \
        || homeca_die "${EXIT_CRYPTO_ERR}" "Could not locate system JVM cacerts file for --merge-system-cacerts"
      cp "${sys_cacerts}" "${out_file}"
      chmod 0644 "${out_file}"
    fi

    local store_type="PKCS12"
    [[ "${format}" == "jks" ]] && store_type="JKS"

    while IFS='|' read -r ca_id cert_path serial subject; do
      [[ -z "${ca_id}" ]] && continue
      local entry_alias="${custom_alias:-homeca-${ca_id}}"
      "${kt_bin}" -delete -alias "${entry_alias}" -keystore "${out_file}" -storetype "${store_type}" -storepass "${storepass}" >/dev/null 2>&1 || true
      "${kt_bin}" -importcert -noprompt -trustcacerts \
        -alias "${entry_alias}" \
        -file "${cert_path}" \
        -keystore "${out_file}" \
        -storetype "${store_type}" \
        -storepass "${storepass}" >/dev/null 2>&1 \
        || homeca_die "${EXIT_CRYPTO_ERR}" "keytool failed to import '${ca_id}' into ${out_file}"
    done <<< "${ca_entries}"
  else
    # OpenSSL PKCS#12 truststore backend (uses -jdktrust anyExtendedKeyUsage when supported by OpenSSL 3.2+)
    local combined_pem
    combined_pem="$(mktemp "${TMPDIR:-/tmp}/homeca-trust-pem.XXXXXX")"

    if [[ "${merge_system}" == "1" ]]; then
      local sys_cacerts=""
      sys_cacerts="$(trust_resolve_system_cacerts)" \
        || { rm -f "${combined_pem}"; homeca_die "${EXIT_CRYPTO_ERR}" "Could not locate system JVM cacerts file for --merge-system-cacerts"; }
      if grep -q "BEGIN CERTIFICATE" "${sys_cacerts}" 2>/dev/null; then
        cat "${sys_cacerts}" >> "${combined_pem}"
      else
        openssl pkcs12 -in "${sys_cacerts}" -passin "pass:changeit" -nokeys 2>/dev/null >> "${combined_pem}" \
          || { rm -f "${combined_pem}"; homeca_die "${EXIT_CRYPTO_ERR}" "Failed to extract certificates from system cacerts ${sys_cacerts}"; }
      fi
    fi

    while IFS='|' read -r ca_id cert_path serial subject; do
      [[ -z "${ca_id}" ]] && continue
      cat "${cert_path}" >> "${combined_pem}"
    done <<< "${ca_entries}"

    local entry_alias="${custom_alias:-homeca-trust}"
    if openssl pkcs12 -help 2>&1 | grep -q -- "-jdktrust"; then
      openssl pkcs12 -export -nokeys -jdktrust anyExtendedKeyUsage \
        -in "${combined_pem}" \
        -name "${entry_alias}" \
        -passout "pass:${storepass}" \
        -out "${out_file}" >/dev/null 2>&1 \
        || { rm -f "${combined_pem}"; homeca_die "${EXIT_CRYPTO_ERR}" "Failed to generate Java PKCS#12 truststore at ${out_file}"; }
    else
      openssl pkcs12 -export -nokeys \
        -in "${combined_pem}" \
        -name "${entry_alias}" \
        -passout "pass:${storepass}" \
        -out "${out_file}" >/dev/null 2>&1 \
        || { rm -f "${combined_pem}"; homeca_die "${EXIT_CRYPTO_ERR}" "Failed to generate Java PKCS#12 truststore at ${out_file}"; }
    fi
    rm -f "${combined_pem}"
  fi

  if [[ "${storepass}" != "changeit" ]]; then
    homeca_secure_key_file "${out_file}"
  else
    chmod 0644 "${out_file}"
  fi

  homeca_audit_log "trust.java-keystore" "${ca_filter:-all}" "TRUSTSTORE" "Java Truststore (${format})" "success" "Generated Java ${format} truststore at ${out_file} (merge_system:${merge_system})"
  homeca_log_info "Generated Java ${format} truststore at ${out_file}"
}

trust_publish_ad() {
  local dc_host=""
  local root_only="0"
  local ca_filter=""
  local ntauth="0"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dc) dc_host="${2:-}"; shift 2 ;;
      --root-only) root_only="1"; shift ;;
      --ca) ca_filter="${2:-}"; shift 2 ;;
      --ntauth) ntauth="1"; shift ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'trust publish-ad': $1" ;;
    esac
  done

  local ca_entries
  ca_entries="$(homeca_resolve_trust_ca_list "${root_only}" "${ca_filter}")"

  local pub_cmd="${HOMECA_AD_PUBLISH_CMD:-}"
  if [[ -z "${pub_cmd}" ]]; then
    if command -v certutil.exe >/dev/null 2>&1; then
      pub_cmd="$(command -v certutil.exe)"
    elif command -v certutil >/dev/null 2>&1; then
      pub_cmd="$(command -v certutil)"
    else
      homeca_die "${EXIT_CRYPTO_ERR}" "Active Directory publishing tool ('certutil.exe') is not available on this host"
    fi
  fi

  while IFS='|' read -r ca_id cert_path serial subject; do
    [[ -z "${ca_id}" ]] && continue
    local container="SubCA"
    [[ "${ca_id}" == "root" ]] && container="RootCA"

    local dc_args=()
    [[ -n "${dc_host}" ]] && dc_args=("${dc_host}")

    if ! "${pub_cmd}" -dspublish -f "${cert_path}" "${container}" "${dc_args[@]}" >/dev/null 2>&1; then
      homeca_audit_log "trust.publish-ad" "${ca_id}" "${serial}" "${subject}" "failure" "Failed to publish '${ca_id}' to AD ${container} (dc:${dc_host:-local})"
      homeca_die "${EXIT_CRYPTO_ERR}" "Failed to publish '${ca_id}' to Active Directory container '${container}'${dc_host:+ on ${dc_host}}"
    fi
    homeca_audit_log "trust.publish-ad" "${ca_id}" "${serial}" "${subject}" "success" "Published '${ca_id}' to AD ${container} (dc:${dc_host:-local})"
    homeca_log_info "Published '${ca_id}' to Active Directory container '${container}'${dc_host:+ on ${dc_host}}"

    if [[ "${ca_id}" != "root" && "${ntauth}" == "1" ]]; then
      if ! "${pub_cmd}" -dspublish -f "${cert_path}" "NTAuthCA" "${dc_args[@]}" >/dev/null 2>&1; then
        homeca_audit_log "trust.publish-ad" "${ca_id}" "${serial}" "${subject}" "failure" "Failed to publish '${ca_id}' to AD NTAuthCA (dc:${dc_host:-local})"
        homeca_die "${EXIT_CRYPTO_ERR}" "Failed to publish '${ca_id}' to Active Directory container 'NTAuthCA'${dc_host:+ on ${dc_host}}"
      fi
      homeca_audit_log "trust.publish-ad" "${ca_id}" "${serial}" "${subject}" "success" "Published '${ca_id}' to AD NTAuthCA (dc:${dc_host:-local})"
      homeca_log_info "Published '${ca_id}' to Active Directory container 'NTAuthCA'${dc_host:+ on ${dc_host}}"
    fi
  done <<< "${ca_entries}"
}
