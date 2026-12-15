#!/usr/bin/env bash
# trigger/manage-keys.sh   (SERVER and CLIENT)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# SSH keys that may trigger a sync here. A key can only request a sync:
# no shell, no files, no forwarding, only from the allowed network.
#
# Usage:
#   ./trigger/manage-keys.sh --add <name> '<ssh public key>'
#   ./trigger/manage-keys.sh --list
#   ./trigger/manage-keys.sh --remove <name>
#   ./trigger/manage-keys.sh --new-token     (new webhook token, old one stops working)
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root
[[ -f /etc/vhk-trigger/trigger.env ]] || die "Run ./trigger/setup-trigger.sh first"
# shellcheck disable=SC1091
source /etc/vhk-trigger/trigger.env
KEYS="/etc/ssh/vhk-trigger/${TRIGGER_USER}"

remove() {
  local tmp; tmp="$(mktemp)"
  grep -v " vhk-trigger:$1$" "${KEYS}" >"${tmp}" || true
  install -m 644 "${tmp}" "${KEYS}"; rm -f "${tmp}"
}

case "${1:-}" in
  --add)
    name="${2:-}"; key="${3:-}"
    [[ ${name} =~ ^[A-Za-z0-9._-]+$ ]] || die "Name must be letters, digits, . _ -"
    [[ -f ${key} ]] && key="$(head -n1 "${key}")"
    read -r ktype kdata _ <<<"${key}"
    printf '%s %s\n' "${ktype}" "${kdata}" | ssh-keygen -lf - >/dev/null 2>&1 || die "Not a valid SSH public key"
    remove "${name}"
    echo "restrict,from=\"${ALLOWED_NETWORK}\" ${ktype} ${kdata} vhk-trigger:${name}" >>"${KEYS}"
    ok "Trigger key '${name}' added (from ${ALLOWED_NETWORK})"
    ;;
  --list)    grep -o 'vhk-trigger:.*$' "${KEYS}" | cut -d: -f2 || echo "(none)" ;;
  --remove)  grep -q " vhk-trigger:${2:-}$" "${KEYS}" || die "No key named '${2:-}'"
             remove "$2"; ok "Trigger key '$2' removed" ;;
  --new-token)
    rm -f /etc/vhk-trigger/token
    role=client; [[ -f ${ETC_SETTINGS} ]] && role=server
    "$(dirname "$0")/setup-trigger.sh" --role "${role}" >/dev/null
    ok "New token. Update Power Automate, and on the server re-add this client (07-add-client.sh)."
    "$(dirname "$0")/show-trigger.sh"
    ;;
  *) die "Use --add <name> '<key>' | --list | --remove <name> | --new-token" ;;
esac
