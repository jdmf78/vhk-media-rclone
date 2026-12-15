#!/usr/bin/env bash
# 07-add-client.sh   (SERVER)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Allows one client to pull (rsync, read-only, from the allowed network).
# install-client.sh prints this command ready to paste, including the
# --trigger-* values so the server triggers the client after each sync.
# Running it again with the same name replaces the entry.
#
# Usage:
#   ./scripts/07-add-client.sh <name> '<ssh public key>' [--from <ip/cidr>]
#        [--trigger-url <url> --trigger-token <token> --trigger-pin <pin>]
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root
[[ -f ${ETC_DIR}/distribution.paths ]] || die "Run ./scripts/06-setup-distribution.sh first"
install_settings "${REPO_DIR}/config/distribution.env" "${ETC_DIR}/distribution.env"
# shellcheck disable=SC1091
source "${ETC_DIR}/distribution.env"
# shellcheck disable=SC1091
source "${ETC_DIR}/distribution.paths"

name="${1:-}"; key="${2:-}"
[[ $# -ge 2 ]] && shift 2
from="${ALLOWED_NETWORK}"; t_url=""; t_token=""; t_pin=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --from)          from="$2"; shift 2 ;;
    --trigger-url)   t_url="$2"; shift 2 ;;
    --trigger-token) t_token="$2"; shift 2 ;;
    --trigger-pin)   t_pin="$2"; shift 2 ;;
    *) die "Unknown option $1" ;;
  esac
done

[[ ${name} =~ ^[A-Za-z0-9._-]+$ ]] || die "Name must be letters, digits, . _ -"
[[ ${from} =~ ^[0-9A-Fa-f:.,/]+$ ]] || die "Invalid --from"
[[ -f ${key} ]] && key="$(head -n1 "${key}")"
read -r ktype kdata _ <<<"${key}"
printf '%s %s\n' "${ktype}" "${kdata}" | ssh-keygen -lf - >/dev/null 2>&1 || die "Not a valid SSH public key"
if [[ -n ${t_url}${t_token}${t_pin} ]]; then
  [[ ${t_url} =~ ^https://[A-Za-z0-9.:_-]+/hooks/vhk-sync$ ]] || die "Invalid --trigger-url"
  [[ ${t_token} =~ ^[0-9a-f]{64}$ ]] || die "Invalid --trigger-token"
  [[ ${t_pin} =~ ^[A-Za-z0-9+/=]{44}$ ]] || die "Invalid --trigger-pin"
fi

# Key line, replacing any previous entry with this name
tmp="$(mktemp)"
grep -v " vhk-client:${name}$" "${KEYS_FILE}" >"${tmp}" || true
echo "restrict,from=\"${from}\",command=\"${RRSYNC} -ro ${EXPORT_PATH}\" ${ktype} ${kdata} vhk-client:${name}" >>"${tmp}"
install -m 644 "${tmp}" "${KEYS_FILE}"
rm -f "${tmp}"
ok "Client '${name}' may pull (read-only, from ${from})"

# Cascade entry (root only)
rm -f "${ETC_DIR}/cascade.d/${name}.env"
if [[ -n ${t_url} ]]; then
  install -d -m 700 "${ETC_DIR}/cascade.d"
  ( umask 077
    printf 'TRIGGER_URL="%s"\nTRIGGER_TOKEN="%s"\nTRIGGER_PIN="%s"\n' "${t_url}" "${t_token}" "${t_pin}" \
      >"${ETC_DIR}/cascade.d/${name}.env" )
  if curl -fsS -X POST --max-time 10 -k --pinnedpubkey "sha256//${t_pin}" \
       -H "X-Token: ${t_token}" "${t_url}" >/dev/null 2>&1; then
    ok "Cascade tested: the server triggers ${name} after each sync"
  else
    warn "Cascade saved, but ${t_url} did not answer (firewall on the client?)"
  fi
fi
