#!/usr/bin/env bash
# OpenSSL configuration template rendering engine for HomeCA (Bash)

# Requires lib/bash/common.sh to be sourced first

homeca_format_basic_constraints() {
  local pathlen="${1:-0}"
  if [[ -z "${pathlen}" || "${pathlen}" == "none" || "${pathlen}" == "null" ]]; then
    printf "CA:true"
  elif [[ "${pathlen}" =~ ^[0-9]+$ ]]; then
    printf "CA:true, pathlen:%s" "${pathlen}"
  else
    homeca_die "${EXIT_INVALID_ARGS}" "Invalid pathlen value '${pathlen}' (expected non-negative integer or 'none')"
  fi
}

render_root_config() {
  local ca_dir="$1"
  local cn="$2"
  local org="${3:-HomeCA}"
  local country="${4:-US}"
  local default_days="${5:-3650}"
  local int_pathlen="${6:-0}"
  local out_file="${7:-${ca_dir}/openssl.cnf}"

  local bc
  bc="$(homeca_format_basic_constraints "${int_pathlen}")"

  local tpl="${HOMECA_TEMPLATES_DIR}/root-openssl.cnf.tpl"
  if [[ ! -f "${tpl}" ]]; then
    homeca_die "${EXIT_CRYPTO_ERR}" "Missing template: ${tpl}"
  fi

  sed \
    -e "s|__CA_DIR__|${ca_dir}|g" \
    -e "s|__CN__|${cn}|g" \
    -e "s|__ORG__|${org}|g" \
    -e "s|__COUNTRY__|${country}|g" \
    -e "s|__DEFAULT_DAYS__|${default_days}|g" \
    -e "s|__BASIC_CONSTRAINTS__|${bc}|g" \
    "${tpl}" > "${out_file}"
}

render_intermediate_config() {
  local ca_dir="$1"
  local cn="$2"
  local org="${3:-HomeCA}"
  local country="${4:-US}"
  local default_days="${5:-1825}"
  local pathlen="${6:-0}"
  local out_file="${7:-${ca_dir}/openssl.cnf}"

  local bc
  bc="$(homeca_format_basic_constraints "${pathlen}")"

  local tpl="${HOMECA_TEMPLATES_DIR}/intermediate-openssl.cnf.tpl"
  if [[ ! -f "${tpl}" ]]; then
    homeca_die "${EXIT_CRYPTO_ERR}" "Missing template: ${tpl}"
  fi

  sed \
    -e "s|__CA_DIR__|${ca_dir}|g" \
    -e "s|__CN__|${cn}|g" \
    -e "s|__ORG__|${org}|g" \
    -e "s|__COUNTRY__|${country}|g" \
    -e "s|__DEFAULT_DAYS__|${default_days}|g" \
    -e "s|__BASIC_CONSTRAINTS__|${bc}|g" \
    "${tpl}" > "${out_file}"
}

homeca_validate_and_normalize_sans() {
  local raw_sans="$1"
  local default_cn="${2:-}"

  if [[ -z "${raw_sans}" && -n "${default_cn}" ]]; then
    raw_sans="DNS:${default_cn}"
  fi

  IFS=',' read -r -a entries <<< "${raw_sans}"
  local normalized=()
  for entry in "${entries[@]}"; do
    entry="${entry#"${entry%%[![:space:]]*}"}"
    entry="${entry%"${entry##*[![:space:]]}"}"
    [[ -z "${entry}" ]] && continue
    if [[ "${entry}" =~ ^DNS:[A-Za-z0-9.*_-]+$ ]]; then
      normalized+=("${entry}")
    elif [[ "${entry}" =~ ^IP:[0-9a-fA-F.:]+$ ]]; then
      normalized+=("${entry}")
    else
      homeca_die "${EXIT_INVALID_ARGS}" "Invalid SAN entry '${entry}'. Must be formatted as DNS:<hostname> or IP:<address>"
    fi
  done

  if [[ ${#normalized[@]} -eq 0 ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "At least one valid SAN entry is required"
  fi

  local joined=""
  for item in "${normalized[@]}"; do
    if [[ -z "${joined}" ]]; then
      joined="${item}"
    else
      joined="${joined}, ${item}"
    fi
  done
  printf "%s" "${joined}"
}

render_leaf_ext() {
  local profile="$1"
  local san_list="$2"
  local out_file="$3"

  local ns_cert_type=""
  local key_usage=""
  local ext_key_usage=""

  case "${profile}" in
    server)
      ns_cert_type="server"
      key_usage="digitalSignature, keyEncipherment"
      ext_key_usage="serverAuth"
      ;;
    client)
      ns_cert_type="client, email"
      key_usage="digitalSignature"
      ext_key_usage="clientAuth"
      ;;
    both)
      ns_cert_type="server, client"
      key_usage="digitalSignature, keyEncipherment"
      ext_key_usage="serverAuth, clientAuth"
      ;;
    *)
      homeca_die "${EXIT_INVALID_ARGS}" "Unsupported certificate profile '${profile}' (expected server, client, or both)"
      ;;
  esac

  local tpl="${HOMECA_TEMPLATES_DIR}/leaf-ext.cnf.tpl"
  if [[ ! -f "${tpl}" ]]; then
    homeca_die "${EXIT_CRYPTO_ERR}" "Missing template: ${tpl}"
  fi

  sed \
    -e "s|__NS_CERT_TYPE__|${ns_cert_type}|g" \
    -e "s|__KEY_USAGE__|${key_usage}|g" \
    -e "s|__EXTENDED_KEY_USAGE__|${ext_key_usage}|g" \
    -e "s|__SAN_LIST__|${san_list}|g" \
    "${tpl}" > "${out_file}"
}

render_cert_manager_manifest() {
  local secret_name="$1"
  local secret_namespace="$2"
  local issuer_kind="$3"
  local issuer_name="$4"
  local tls_crt_file="$5"
  local tls_key_file="$6"
  local ca_crt_file="$7"
  local out_file="$8"
  local pass_file="${9:-${HOMECA_PASSPHRASE_FILE:-}}"

  if [[ "${issuer_kind}" != "ClusterIssuer" && "${issuer_kind}" != "Issuer" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "Invalid --issuer-kind '${issuer_kind}' (expected ClusterIssuer or Issuer)"
  fi

  local tpl="${HOMECA_TEMPLATES_DIR}/cert-manager-issuer.yaml.tpl"
  if [[ ! -f "${tpl}" ]]; then
    homeca_die "${EXIT_CRYPTO_ERR}" "Missing template: ${tpl}"
  fi

  local tls_crt_b64 ca_crt_b64 tls_key_b64
  tls_crt_b64="$(homeca_base64_encode "${tls_crt_file}")"
  ca_crt_b64="$(homeca_base64_encode "${ca_crt_file}")"

  # Ensure tls.key in Kubernetes Secret is always unencrypted PEM
  local unenc_key_pem
  unenc_key_pem="$(homeca_read_private_key_pem "${tls_key_file}" "${pass_file}")" \
    || homeca_die "${EXIT_CRYPTO_ERR}" "Failed to read private key for cert-manager Secret: ${tls_key_file}"
  tls_key_b64="$(printf "%s\n" "${unenc_key_pem}" | base64 | tr -d '\r\n')"

  mkdir -p "$(dirname "${out_file}")"
  local old_umask
  old_umask="$(umask)"
  umask 077

  if [[ "${issuer_kind}" == "Issuer" ]]; then
    sed \
      -e "s|__SECRET_NAME__|${secret_name}|g" \
      -e "s|__SECRET_NAMESPACE__|${secret_namespace}|g" \
      -e "s|__TLS_CRT_B64__|${tls_crt_b64}|g" \
      -e "s|__TLS_KEY_B64__|${tls_key_b64}|g" \
      -e "s|__CA_CRT_B64__|${ca_crt_b64}|g" \
      -e "s|__ISSUER_KIND__|${issuer_kind}|g" \
      -e "s|__ISSUER_NAME__|${issuer_name}|g" \
      -e "s|__ISSUER_NAMESPACE_LINE__|  namespace: ${secret_namespace}\n|g" \
      "${tpl}" > "${out_file}"
  else
    sed \
      -e "s|__SECRET_NAME__|${secret_name}|g" \
      -e "s|__SECRET_NAMESPACE__|${secret_namespace}|g" \
      -e "s|__TLS_CRT_B64__|${tls_crt_b64}|g" \
      -e "s|__TLS_KEY_B64__|${tls_key_b64}|g" \
      -e "s|__CA_CRT_B64__|${ca_crt_b64}|g" \
      -e "s|__ISSUER_KIND__|${issuer_kind}|g" \
      -e "s|__ISSUER_NAME__|${issuer_name}|g" \
      -e "s|__ISSUER_NAMESPACE_LINE__||g" \
      "${tpl}" > "${out_file}"
  fi

  umask "${old_umask}"
  homeca_secure_key_file "${out_file}"
}
