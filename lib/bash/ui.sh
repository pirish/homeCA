#!/usr/bin/env bash
# Interactive Terminal User Interface (TUI) adapter for HomeCA (Bash)
# Uses `gum` when available on PATH, with automatic fallback to native Bash prompts.

ui_has_gum() {
  if [[ "${HOMECA_NO_GUM:-0}" == "1" ]]; then
    return 1
  fi
  if command -v gum >/dev/null 2>&1 && [[ -t 0 ]]; then
    return 0
  fi
  return 1
}

ui_banner() {
  local title="$1"
  if ui_has_gum; then
    gum style --border rounded --padding "0 2" --foreground 212 "${title}" >&2
  else
    printf "\n==================================================\n" >&2
    printf "  %s\n" "${title}" >&2
    printf "==================================================\n" >&2
  fi
}

ui_input_native() {
  local prompt_text="$1"
  local default_val="${2:-}"
  local val=""
  if [[ -n "${default_val}" ]]; then
    printf "%s [%s]: " "${prompt_text}" "${default_val}" >&2
  else
    printf "%s: " "${prompt_text}" >&2
  fi
  IFS= read -r val || true
  if [[ -z "${val}" ]]; then
    val="${default_val}"
  fi
  printf "%s" "${val}"
}

ui_input() {
  local prompt_text="$1"
  local default_val="${2:-}"
  if ui_has_gum; then
    local val
    val="$(gum input --header "${prompt_text}" --value "${default_val}" --placeholder "${default_val}")"
    if [[ -z "${val}" ]]; then
      val="${default_val}"
    fi
    printf "%s" "${val}"
  else
    ui_input_native "${prompt_text}" "${default_val}"
  fi
}

ui_choose_native() {
  local header="$1"
  shift
  local options=("$@")
  printf "\n%s:\n" "${header}" >&2
  local idx=1
  for opt in "${options[@]}"; do
    printf "  %d) %s\n" "${idx}" "${opt}" >&2
    idx=$((idx + 1))
  done
  printf "Select [1-%d]: " "${#options[@]}" >&2
  local sel=""
  if ! IFS= read -r sel; then
    printf "Exit"
    return 0
  fi
  if [[ -z "${sel}" || ! "${sel}" =~ ^[0-9]+$ ]]; then
    sel=1
  fi
  if [[ "${sel}" -lt 1 || "${sel}" -gt "${#options[@]}" ]]; then
    sel=1
  fi
  printf "%s" "${options[$((sel - 1))]}"
}

ui_choose() {
  local header="$1"
  shift
  if ui_has_gum; then
    gum choose --header "${header}" "$@"
  else
    ui_choose_native "${header}" "$@"
  fi
}

ui_confirm() {
  local prompt_text="$1"
  if ui_has_gum; then
    gum confirm "${prompt_text}"
    return $?
  else
    local ans=""
    printf "%s [y/N]: " "${prompt_text}" >&2
    IFS= read -r ans || true
    case "${ans}" in
      y|Y|yes|YES) return 0 ;;
      *) return 1 ;;
    esac
  fi
}

ui_choose_intermediate() {
  local ws ints_dir
  ws="$(homeca_workspace_dir)"
  ints_dir="${ws}/intermediates"
  shopt -s nullglob
  local meta_files=("${ints_dir}"/*/ca-meta.json)
  if [[ ${#meta_files[@]} -eq 0 ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "No Intermediate CAs exist in workspace ${ws}"
  fi
  local names=()
  for mf in "${meta_files[@]}"; do
    names+=("$(jq -r '.id' "${mf}")")
  done
  ui_choose "Select Intermediate Signing CA" "${names[@]}"
}

homeca_tui_main() {
  while true; do
    ui_banner "HomeCA — Certificate Authority & Lifecycle Manager"
    local action
    action="$(ui_choose "Choose an operation" \
      "Initialize Root CA" \
      "Create Intermediate Signing CA (Parallel or Series)" \
      "Issue Leaf Certificate (with optional Full-Chain / PKCS#12)" \
      "Export Full Certificate Chain" \
      "View Certificate Inventory & Renewal Status" \
      "Renew an Existing Certificate" \
      "Exit" \
      "Export Intermediate CA for External Issuer / cert-manager" \
      "Manage Offline Root CA & Hardware Tokens" \
      "Install OS Trust Anchors / Generate Java Keystore / Publish to AD" \
      "Launch Web Application & API Server (serve)")" || break

    case "${action}" in
      "Initialize Root CA")
        local cn org country
        cn="$(ui_input "Root CA Common Name" "HomeCA Root Authority")"
        org="$(ui_input "Organization" "HomeCA")"
        country="$(ui_input "Country (2-letter code)" "US")"
        root_init --cn "${cn}" --org "${org}" --country "${country}" --no-encrypt
        ;;
      "Manage Offline Root CA & Hardware Tokens")
        local hw_op
        hw_op="$(ui_choose "Select Offline Root CA / Hardware Token Action" \
          "Check YubiKey / Smart Card Host Readiness" \
          "Offload Root CA Key to External Storage" \
          "Restore Root CA Key from External Storage" \
          "Import Root CA Key onto YubiKey / Smart Card")"
        case "${hw_op}" in
          "Check YubiKey / Smart Card Host Readiness")
            root_hardware_check --provider auto || true
            ;;
          "Offload Root CA Key to External Storage")
            local target_dir
            target_dir="$(ui_input "Target Offline Storage Directory" "/mnt/usb/homeca-root")"
            root_offload --to "${target_dir}" --force
            ;;
          "Restore Root CA Key from External Storage")
            local src_dir
            src_dir="$(ui_input "Source Offline Storage Directory (leave blank to use recorded path)" "")"
            if [[ -n "${src_dir}" ]]; then
              root_restore --from "${src_dir}"
            else
              root_restore
            fi
            ;;
          "Import Root CA Key onto YubiKey / Smart Card")
            local provider slot
            provider="$(ui_choose "Select Hardware Token Provider" "yubikey" "smartcard")"
            slot="$(ui_input "Hardware Slot / PKCS#11 Key ID" "9c")"
            root_import_to_hardware --provider "${provider}" --slot "${slot}"
            ;;
        esac
        ;;
      "Create Intermediate Signing CA (Parallel or Series)")
        local name cn parent pathlen
        name="$(ui_input "Intermediate CA Identifier Slug" "int-homelab")"
        cn="$(ui_input "Intermediate CA Common Name" "HomeCA ${name} Authority")"
        parent="$(ui_input "Parent Authority ('root' for parallel, or upstream intermediate slug for series)" "root")"
        pathlen="$(ui_input "Basic Constraints pathlen (0 for leaf-signing only, >=1 for series parent)" "0")"
        intermediate_init --name "${name}" --cn "${cn}" --parent "${parent}" --pathlen "${pathlen}" --no-encrypt
        ;;
      "Export Intermediate CA for External Issuer / cert-manager")
        local ca_slug out_dir gen_cm issuer_kind namespace
        ca_slug="$(ui_choose_intermediate)"
        out_dir="$(ui_input "Export Output Directory" "./export-${ca_slug}")"
        if ui_confirm "Generate Kubernetes cert-manager YAML manifest?"; then
          issuer_kind="$(ui_choose "Select cert-manager Issuer Kind" "ClusterIssuer" "Issuer")"
          namespace="$(ui_input "Kubernetes Secret Namespace" "cert-manager")"
          intermediate_export --name "${ca_slug}" --out-dir "${out_dir}" --cert-manager --issuer-kind "${issuer_kind}" --namespace "${namespace}" --force
        else
          intermediate_export --name "${ca_slug}" --out-dir "${out_dir}" --force
        fi
        ;;
      "Issue Leaf Certificate (with optional Full-Chain / PKCS#12)")
        local ca_slug cn sans profile
        ca_slug="$(ui_choose_intermediate)"
        cn="$(ui_input "Certificate Common Name (CN)" "service.home.arpa")"
        sans="$(ui_input "Subject Alternative Names (comma-separated DNS:x,IP:y)" "DNS:${cn}")"
        profile="$(ui_choose "Select Certificate Profile" "server" "client" "both")"
        cert_create --ca "${ca_slug}" --cn "${cn}" --san "${sans}" --profile "${profile}" --full-chain
        ;;
      "Export Full Certificate Chain")
        local ca_slug name out_dir
        ca_slug="$(ui_choose_intermediate)"
        name="$(ui_input "Certificate Name/Slug" "service.home.arpa")"
        out_dir="$(ui_input "Optional Output Directory (leave empty for default workspace)" "")"
        if [[ -n "${out_dir}" ]]; then
          cert_export_chain --ca "${ca_slug}" --name "${name}" --include-root --out-dir "${out_dir}"
        else
          cert_export_chain --ca "${ca_slug}" --name "${name}" --include-root
        fi
        ;;
      "View Certificate Inventory & Renewal Status")
        renew_status --expiring-within 30
        ;;
      "Renew an Existing Certificate")
        local ca_slug name
        ca_slug="$(ui_choose_intermediate)"
        name="$(ui_input "Certificate Name/Slug to Renew" "service.home.arpa")"
        cert_renew --ca "${ca_slug}" --name "${name}" --full-chain
        ;;
      "Install OS Trust Anchors / Generate Java Keystore / Publish to AD")
        local trust_op
        trust_op="$(ui_choose "Select Trust & Keystore Action" \
          "Install CA Trust Anchors into Linux OS (Debian/Ubuntu or RHEL/Rocky)" \
          "Generate Java Truststore / Identity Keystore (.p12 / .jks)" \
          "Publish CA Certificates to Active Directory Domain Controller")"
        case "${trust_op}" in
          "Install CA Trust Anchors into Linux OS (Debian/Ubuntu or RHEL/Rocky)")
            local distro target_root
            distro="$(ui_choose "Select Linux Distribution Family" "auto" "debian" "rhel")"
            target_root="$(ui_input "Target Filesystem Root" "/")"
            trust_install_os --distro "${distro}" --target-root "${target_root}"
            ;;
          "Generate Java Truststore / Identity Keystore (.p12 / .jks)")
            local out_file format storepass
            out_file="$(ui_input "Output Keystore Path" "./homeca-truststore.p12")"
            format="$(ui_choose "Select Keystore Format" "pkcs12" "jks")"
            storepass="$(ui_input "Keystore Password (>= 6 chars)" "changeit")"
            trust_java_keystore --out "${out_file}" --format "${format}" --storepass "${storepass}" --force
            ;;
          "Publish CA Certificates to Active Directory Domain Controller")
            local dc_host
            dc_host="$(ui_input "Target Domain Controller Hostname (leave empty for current domain)" "")"
            if [[ -n "${dc_host}" ]]; then
              trust_publish_ad --dc "${dc_host}" --ntauth
            else
              trust_publish_ad --ntauth
            fi
            ;;
        esac
        ;;
      "Launch Web Application & API Server (serve)")
        local bind_host bind_port
        bind_host="$(ui_input "Bind IP Address" "127.0.0.1")"
        bind_port="$(ui_input "Bind TCP Port" "8080")"
        python3 "${REPO_ROOT}/lib/web/server.py" \
          --dir "$(homeca_workspace_dir)" \
          --homeca-bin "${REPO_ROOT}/bin/homeca" \
          --host "${bind_host}" \
          --port "${bind_port}"
        ;;
      "Exit"|"")
        break
        ;;
    esac
  done
}
