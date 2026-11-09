#!/usr/bin/env bash
# Certificate Inventory, Expiration Inspection, and Renewal Workflow for HomeCA (Bash)

# Requires lib/bash/common.sh, lib/bash/cert.sh

renew_status() {
  local filter_ca=""
  local expiring_within="30"
  local only_expiring="0"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --ca) filter_ca="${2:-}"; shift 2 ;;
      --expiring-within) expiring_within="${2:-}"; shift 2 ;;
      --only-expiring) only_expiring="1"; shift ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'renew status': $1" ;;
    esac
  done

  homeca_ensure_workspace_root
  local ws now_epoch
  ws="$(homeca_workspace_dir)"
  now_epoch="$(date -u +"%s")"

  local enriched_json
  enriched_json="$(jq -c \
    --arg ca "${filter_ca}" \
    --argjson now "${now_epoch}" \
    --argjson warn_days "${expiring_within}" \
    --argjson only_exp "${only_expiring}" '
    [
      .items[]
      | select($ca == "" or .ca_id == $ca)
      | (.not_after | fromdateiso8601) as $exp_epoch
      | (($exp_epoch - $now) / 86400 | floor) as $rem_days
      | (
          if .status == "Revoked" then "Revoked"
          elif $now >= $exp_epoch then "Expired"
          elif $rem_days <= $warn_days then "ExpiringSoon"
          else "Active"
          end
        ) as $eff_status
      | . + {remaining_days: $rem_days, effective_status: $eff_status}
      | select($only_exp == 0 or ($eff_status == "ExpiringSoon" or $eff_status == "Expired"))
    ]
  ' "${ws}/inventory.json")"

  if [[ "${HOMECA_OUTPUT_JSON:-0}" == "1" ]]; then
    printf "%s\n" "${enriched_json}" | jq '.'
    return 0
  fi

  local count
  count="$(printf "%s" "${enriched_json}" | jq 'length')"
  if [[ "${count}" -eq 0 ]]; then
    printf "No matching certificates found in %s\n" "${ws}"
    return 0
  fi

  printf "%-14s %-10s %-22s %-10s %-14s %-10s %s\n" "CA" "SERIAL" "NAME/CN" "PROFILE" "STATUS" "DAYS LEFT" "EXPIRES"
  printf "%-14s %-10s %-22s %-10s %-14s %-10s %s\n" "--------------" "----------" "----------------------" "----------" "--------------" "----------" "--------------------"
  printf "%s" "${enriched_json}" | jq -r '.[] | [.ca_id, .serial, .slug, .profile, .effective_status, (.remaining_days | tostring), .not_after] | @tsv' | \
  while IFS=$'\t' read -r ca ser slug prof st days exp; do
    printf "%-14s %-10s %-22s %-10s %-14s %-10s %s\n" "${ca}" "${ser}" "${slug}" "${prof}" "${st}" "${days}" "${exp}"
  done
}

cert_list() {
  renew_status "$@"
}

cert_renew() {
  local ca_slug=""
  local name=""
  local days=""
  local reuse_key="0"
  local revoke_old="0"
  local full_chain="0"
  local include_root="0"
  local pkcs12="0"
  local pkcs12_pass=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --ca) ca_slug="${2:-}"; shift 2 ;;
      --name) name="${2:-}"; shift 2 ;;
      --days) days="${2:-}"; shift 2 ;;
      --reuse-key) reuse_key="1"; shift ;;
      --revoke-old) revoke_old="1"; shift ;;
      --full-chain) full_chain="1"; shift ;;
      --include-root) include_root="1"; shift ;;
      --pkcs12|--pfx) pkcs12="1"; shift ;;
      --pkcs12-pass) pkcs12_pass="${2:-}"; shift 2 ;;
      *) homeca_die "${EXIT_INVALID_ARGS}" "Unknown option for 'cert renew': $1" ;;
    esac
  done

  if [[ -z "${name}" ]]; then
    if homeca_is_non_interactive; then
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --name for 'cert renew'"
    elif declare -F ui_input >/dev/null 2>&1; then
      name="$(ui_input "Certificate Name/Slug to Renew" "")"
    else
      homeca_die "${EXIT_INVALID_ARGS}" "Missing required flag --name for 'cert renew'"
    fi
  fi

  homeca_ensure_workspace_root
  local ws
  ws="$(homeca_workspace_dir)"

  # Locate latest record for slug (and optional ca_slug)
  local prev_rec
  prev_rec="$(jq -c --arg ca "${ca_slug}" --arg slug "${name}" '
    [.items[] | select(($ca == "" or .ca_id == $ca) and .slug == $slug and .replaced_by_serial == null)] | last // empty
  ' "${ws}/inventory.json")"

  if [[ -z "${prev_rec}" || "${prev_rec}" == "null" ]]; then
    homeca_die "${EXIT_INVALID_ARGS}" "No active/renewable certificate record found for '${name}'"
  fi

  local rec_ca old_serial cn profile key_type rec_days sans_csv old_key_rel old_fc old_p12
  rec_ca="$(printf "%s" "${prev_rec}" | jq -r '.ca_id')"
  old_serial="$(printf "%s" "${prev_rec}" | jq -r '.serial')"
  cn="$(printf "%s" "${prev_rec}" | jq -r '.common_name')"
  profile="$(printf "%s" "${prev_rec}" | jq -r '.profile')"
  key_type="$(printf "%s" "${prev_rec}" | jq -r '.key_type')"
  rec_days="$(printf "%s" "${prev_rec}" | jq -r '.days')"
  sans_csv="$(printf "%s" "${prev_rec}" | jq -r '.sans | join(",")')"
  old_key_rel="$(printf "%s" "${prev_rec}" | jq -r '.key_path')"
  old_fc="$(printf "%s" "${prev_rec}" | jq -r '.fullchain_path // empty')"
  old_p12="$(printf "%s" "${prev_rec}" | jq -r '.pkcs12_path // empty')"

  if [[ -z "${days}" ]]; then
    days="${rec_days}"
  fi

  local create_args=(
    --ca "${rec_ca}"
    --name "${name}"
    --cn "${cn}"
    --san "${sans_csv}"
    --profile "${profile}"
    --days "${days}"
    --key-type "${key_type}"
    --internal-replaces-serial "${old_serial}"
  )

  if [[ "${reuse_key}" == "1" ]]; then
    local saved_key="${ws}/${old_key_rel}.reuse.tmp"
    cp "${ws}/${old_key_rel}" "${saved_key}"
    chmod 0600 "${saved_key}"
    create_args+=(--internal-reuse-key "${saved_key}")
  fi

  if [[ "${full_chain}" == "1" || -n "${old_fc}" ]]; then
    create_args+=(--full-chain)
  fi
  if [[ "${include_root}" == "1" ]]; then
    create_args+=(--include-root)
  fi
  if [[ "${pkcs12}" == "1" || -n "${old_p12}" ]]; then
    create_args+=(--pkcs12 --pkcs12-pass "${pkcs12_pass}")
  fi

  cert_create "${create_args[@]}"
  rm -f "${ws}/${old_key_rel}.reuse.tmp"

  local new_serial
  new_serial="$(jq -r --arg ca "${rec_ca}" --arg slug "${name}" '
    [.items[] | select(.ca_id == $ca and .slug == $slug)] | last | .serial
  ' "${ws}/inventory.json")"

  # Link old record's replaced_by_serial to new_serial
  local tmp_inv="${ws}/inventory.json.tmp"
  jq --arg cid "${rec_ca}:${old_serial}" --arg nser "${new_serial}" '
    .items |= map(
      if .cert_id == $cid then .replaced_by_serial = $nser else . end
    )
  ' "${ws}/inventory.json" > "${tmp_inv}"
  mv "${tmp_inv}" "${ws}/inventory.json"

  if [[ "${revoke_old}" == "1" ]]; then
    cert_revoke --ca "${rec_ca}" --serial "${old_serial}" --reason "superseded"
  fi

  homeca_audit_log "cert.renew" "${rec_ca}" "${new_serial}" "/CN=${cn}" "success" "Renewed '${name}' (replaces serial ${old_serial}, reuse_key:${reuse_key}, revoke_old:${revoke_old})"
  homeca_log_info "Renewed certificate '${name}': old serial ${old_serial} -> new serial ${new_serial}"
}
