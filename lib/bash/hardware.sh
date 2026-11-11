#!/usr/bin/env bash
# Smart Card (PKCS#11) & YubiKey (PIV) hardware token provider adapter for HomeCA (Bash)

# Requires lib/bash/common.sh

hardware_resolve_yk_tool() {
  if [[ -n "${HOMECA_YK_PIV_TOOL:-}" ]]; then
    if [[ -x "${HOMECA_YK_PIV_TOOL}" ]]; then
      printf "%s" "${HOMECA_YK_PIV_TOOL}"
      return 0
    elif command -v "${HOMECA_YK_PIV_TOOL}" >/dev/null 2>&1; then
      command -v "${HOMECA_YK_PIV_TOOL}"
      return 0
    fi
    return 1
  fi

  if command -v yubico-piv-tool >/dev/null 2>&1; then
    command -v yubico-piv-tool
    return 0
  fi
  if command -v ykman >/dev/null 2>&1; then
    command -v ykman
    return 0
  fi
  return 1
}

hardware_resolve_pkcs11_tool() {
  if [[ -n "${HOMECA_PKCS11_TOOL:-}" ]]; then
    if [[ -x "${HOMECA_PKCS11_TOOL}" ]]; then
      printf "%s" "${HOMECA_PKCS11_TOOL}"
      return 0
    elif command -v "${HOMECA_PKCS11_TOOL}" >/dev/null 2>&1; then
      command -v "${HOMECA_PKCS11_TOOL}"
      return 0
    fi
    return 1
  fi

  if command -v pkcs11-tool >/dev/null 2>&1; then
    command -v pkcs11-tool
    return 0
  fi
  return 1
}

hardware_check() {
  local provider="auto"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --provider) provider="${2:-auto}"; shift 2 ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'root hardware-check': $1" ;;
    esac
  done

  if [[ "${provider}" != "auto" && "${provider}" != "yubikey" && "${provider}" != "smartcard" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Invalid --provider '${provider}' (expected auto, yubikey, or smartcard)"
  fi

  local yk_bin="" p11_bin=""
  local yk_ok="false" p11_ok="false"

  if yk_bin="$(hardware_resolve_yk_tool)"; then
    yk_ok="true"
  fi
  if p11_bin="$(hardware_resolve_pkcs11_tool)"; then
    p11_ok="true"
  fi

  local ready="false"
  case "${provider}" in
    yubikey)
      [[ "${yk_ok}" == "true" ]] && ready="true"
      ;;
    smartcard)
      [[ "${p11_ok}" == "true" ]] && ready="true"
      ;;
    auto)
      if [[ "${yk_ok}" == "true" || "${p11_ok}" == "true" ]]; then
        ready="true"
      fi
      ;;
  esac

  if [[ "${HOMECA_OUTPUT_JSON:-0}" == "1" ]]; then
    printf '{"provider":"%s","ready":%s,"yubikey_available":%s,"smartcard_available":%s,"yubikey_tool":"%s","pkcs11_tool":"%s"}\n' \
      "${provider}" "${ready}" "${yk_ok}" "${p11_ok}" "${yk_bin}" "${p11_bin}"
  fi

  if [[ "${ready}" != "true" ]]; then
    homeca_log_error "Hardware token support (${provider}) is unavailable on this host."
    homeca_log_error "Missing required host tools/libraries:"
    if [[ "${yk_ok}" != "true" ]]; then
      homeca_log_error "  - YubiKey PIV: install 'yubico-piv-tool' (or 'ykman') and 'libykcs11'"
    fi
    if [[ "${p11_ok}" != "true" ]]; then
      homeca_log_error "  - Smart Card PKCS#11: install 'opensc' ('pkcs11-tool' + 'opensc-pkcs11.so') and 'libengine-pkcs11-openssl'"
    fi
    exit "${EXIT_HARDWARE_UNAVAILABLE}"
  fi

  homeca_log_info "Hardware token provider (${provider}) is available (yubikey=${yk_ok}, smartcard=${p11_ok})"
  return 0
}

hardware_resolve_provider_bin() {
  local provider="$1"
  local bin=""
  case "${provider}" in
    yubikey)
      bin="$(hardware_resolve_yk_tool)" || homeca_die "${EXIT_HARDWARE_UNAVAILABLE}" "YubiKey PIV tool ('yubico-piv-tool' / 'ykman') is not installed"
      ;;
    smartcard)
      bin="$(hardware_resolve_pkcs11_tool)" || homeca_die "${EXIT_HARDWARE_UNAVAILABLE}" "Smart card PKCS#11 tool ('pkcs11-tool') is not installed"
      ;;
    *)
      homeca_die "${EXIT_INVALID_ARGS}" "Unsupported hardware provider '${provider}' (expected yubikey or smartcard)"
      ;;
  esac
  printf "%s" "${bin}"
}

hardware_init_root_key() {
  local provider="$1"
  local slot="${2:-9c}"
  local key_type="$3"
  local cnf_file="$4"
  local days="$5"
  local crt_out="$6"

  hardware_check --provider "${provider}" >/dev/null
  local bin
  bin="$(hardware_resolve_provider_bin "${provider}")"

  local pub_tmp
  pub_tmp="$(mktemp "${TMPDIR:-/tmp}/homeca-hw-pub.XXXXXX")"

  if [[ -n "${HOMECA_YK_PIV_TOOL:-}" || -n "${HOMECA_PKCS11_TOOL:-}" ]]; then
    "${bin}" generate-key "${slot}" "${key_type}" "${pub_tmp}" \
      || { rm -f "${pub_tmp}"; homeca_die "${EXIT_CRYPTO_ERR}" "Hardware token failed to generate key in slot ${slot}"; }
    "${bin}" self-sign-root "${slot}" "${cnf_file}" "${days}" "${crt_out}" \
      || { rm -f "${pub_tmp}"; homeca_die "${EXIT_CRYPTO_ERR}" "Hardware token failed to self-sign Root CA certificate in slot ${slot}"; }
  else
    local alg="ECCP384"
    [[ "${key_type}" == "ecdsa-p256" ]] && alg="ECCP256"
    [[ "${key_type}" == "rsa-2048" ]] && alg="RSA2048"
    if [[ "${provider}" == "yubikey" ]]; then
      "${bin}" -s "${slot}" -a generate -A "${alg}" -o "${pub_tmp}" >/dev/null 2>&1 \
        || { rm -f "${pub_tmp}"; homeca_die "${EXIT_CRYPTO_ERR}" "YubiKey failed to generate key in slot ${slot}"; }
      "${bin}" -s "${slot}" -a verify-pin -a selfsign-certificate -S "/CN=HomeCA Root/" --valid-days="${days}" -i "${pub_tmp}" -o "${crt_out}" >/dev/null 2>&1 \
        || { rm -f "${pub_tmp}"; homeca_die "${EXIT_CRYPTO_ERR}" "YubiKey failed to self-sign Root CA certificate"; }
    else
      "${bin}" --keypairgen --key-type "EC:secp384r1" --id "${slot}" --label "HomeCA-Root" >/dev/null 2>&1 \
        || { rm -f "${pub_tmp}"; homeca_die "${EXIT_CRYPTO_ERR}" "Smart card failed to generate key in slot ${slot}"; }
    fi
  fi

  rm -f "${pub_tmp}"
  chmod 0644 "${crt_out}"
}

hardware_import_root_key() {
  local provider="$1"
  local slot="${2:-9c}"
  local key_in="$3"
  local crt_in="$4"

  hardware_check --provider "${provider}" >/dev/null
  local bin
  bin="$(hardware_resolve_provider_bin "${provider}")"

  local tmp_unenc
  tmp_unenc="$(mktemp "${TMPDIR:-/tmp}/homeca-hw-import.XXXXXX")"
  homeca_export_private_key "${key_in}" "${tmp_unenc}" "0"

  if [[ -n "${HOMECA_YK_PIV_TOOL:-}" || -n "${HOMECA_PKCS11_TOOL:-}" ]]; then
    "${bin}" import-key "${slot}" "${tmp_unenc}" "${crt_in}" \
      || { rm -f "${tmp_unenc}"; homeca_die "${EXIT_CRYPTO_ERR}" "Hardware token failed to import Root CA key into slot ${slot}"; }
  else
    if [[ "${provider}" == "yubikey" ]]; then
      "${bin}" -s "${slot}" -a import-key -i "${tmp_unenc}" >/dev/null 2>&1 \
        || { rm -f "${tmp_unenc}"; homeca_die "${EXIT_CRYPTO_ERR}" "YubiKey failed to import private key into slot ${slot}"; }
      "${bin}" -s "${slot}" -a import-certificate -i "${crt_in}" >/dev/null 2>&1 \
        || { rm -f "${tmp_unenc}"; homeca_die "${EXIT_CRYPTO_ERR}" "YubiKey failed to import certificate into slot ${slot}"; }
    else
      "${bin}" --write-object "${tmp_unenc}" --type privkey --id "${slot}" --label "HomeCA-Root" >/dev/null 2>&1 \
        || { rm -f "${tmp_unenc}"; homeca_die "${EXIT_CRYPTO_ERR}" "Smart card failed to import private key into slot ${slot}"; }
    fi
  fi

  rm -f "${tmp_unenc}"
}

hardware_sign_csr() {
  local provider="$1"
  local slot="${2:-9c}"
  local cnf_file="$3"
  local days="$4"
  local csr_in="$5"
  local crt_out="$6"

  hardware_check --provider "${provider}" >/dev/null
  local bin
  bin="$(hardware_resolve_provider_bin "${provider}")"

  if [[ -n "${HOMECA_YK_PIV_TOOL:-}" || -n "${HOMECA_PKCS11_TOOL:-}" ]]; then
    "${bin}" sign-csr "${slot}" "${cnf_file}" "${days}" "${csr_in}" "${crt_out}" \
      || homeca_die "${EXIT_CRYPTO_ERR}" "Hardware token (${provider} slot ${slot}) failed to sign Intermediate CSR"
  else
    openssl ca -batch -config "${cnf_file}" \
      -engine pkcs11 -keyform engine -keyfile "slot_${slot}" \
      -extensions v3_intermediate_ca \
      -days "${days}" -notext -md sha384 \
      -in "${csr_in}" \
      -out "${crt_out}" >/dev/null 2>&1 \
      || homeca_die "${EXIT_CRYPTO_ERR}" "Hardware token (${provider} slot ${slot}) failed to sign Intermediate CSR"
  fi

  chmod 0644 "${crt_out}"
}
