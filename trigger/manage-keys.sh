#!/usr/bin/env bash
# trigger/manage-keys.sh   (SERVER and CLIENT)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Manage the SSH keys that may trigger a sync on this machine.
# A key can ONLY request a sync. No shell, no files, no forwarding.
#
# Usage:
#   ./trigger/manage-keys.sh --add <name> '<ssh public key>' [--from <ip/cidr>]
#   ./trigger/manage-keys.sh --list
#   ./trigger/manage-keys.sh --remove <name>
#   ./trigger/manage-keys.sh --new-token        (new webhook token, old one stops working)
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root

TETC="/etc/vhk-trigger"
[[ -f ${TETC}/trigger.env ]] || die "Trigger not set up. Run ./trigger/setup-trigger.sh"
ensure_setting "${TETC}/trigger.env" "${REPO_DIR}/config/trigger.env" ALLOWED_NETWORK
# shellcheck disable=SC1091
source "${TETC}/trigger.env"
KEYS="/etc/ssh/vhk-trigger/${TRIGGER_USER}"
re='(ssh-ed25519|ecdsa-sha2-nistp[0-9]+|ssh-rsa) ([A-Za-z0-9+/=]+) vhk-trigger:([^ ]+)$'

case "${1:-}" in
  --add)
    name="${2:-}"; key="${3:-}"; from=""
    [[ ${4:-} == "--from" ]] && from="${5:-}"
    [[ ${name} =~ ^[A-Za-z0-9._-]+$ ]] || die "Name must be letters, digits, . _ -"
    [[ -n ${key} ]] || die "Missing public key"
    [[ -f ${key} ]] && key="$(head -n1 "${key}")"
    [[ -z ${from} || ${from} =~ ^[0-9A-Fa-f:.,/*]+$ ]] || die "Invalid --from value"
    read -r ktype kdata _ <<<"${key}"
    printf '%s %s\n' "${ktype}" "${kdata}" | ssh-keygen -lf - >/dev/null || die "Not a valid SSH public key"
    opts="restrict"
    [[ -z ${from} ]] && from="${ALLOWED_NETWORK:-}"
    [[ -n ${from} ]] && opts="${opts},from=\"${from}\""
    tmp="$(mktemp)"
    grep -v " vhk-trigger:${name}$" "${KEYS}" >"${tmp}" || true
    echo "${opts} ${ktype} ${kdata} vhk-trigger:${name}" >>"${tmp}"
    install -o root -g root -m 644 "${tmp}" "${KEYS}"; rm -f "${tmp}"
    ok "Trigger key '${name}' added${from:+ (from ${from})}"
    ;;
  --list)
    printf '%-20s %-18s %s\n' NAME FROM FINGERPRINT
    while IFS= read -r line; do
      [[ ${line} =~ ${re} ]] || continue
      kt="${BASH_REMATCH[1]}"; kd="${BASH_REMATCH[2]}"; n="${BASH_REMATCH[3]}"
      fr="any"; [[ ${line} =~ from=\"([^\"]+)\" ]] && fr="${BASH_REMATCH[1]}"
      fp="$(printf '%s %s\n' "${kt}" "${kd}" | ssh-keygen -lf - | awk '{print $2}')"
      printf '%-20s %-18s %s\n' "${n}" "${fr}" "${fp}"
    done <"${KEYS}"
    ;;
  --remove)
    name="${2:-}"
    grep -q " vhk-trigger:${name}$" "${KEYS}" || die "No trigger key named '${name}'"
    tmp="$(mktemp)"
    grep -v " vhk-trigger:${name}$" "${KEYS}" >"${tmp}" || true
    install -o root -g root -m 644 "${tmp}" "${KEYS}"; rm -f "${tmp}"
    ok "Trigger key '${name}' removed"
    ;;
  --new-token)
    rm -f "${TETC}/token"
    "$(dirname "$0")/setup-trigger.sh" >/dev/null
    ok "New webhook token created. Update Power Automate and the server's cascade entry."
    "$(dirname "$0")/show-trigger.sh"
    ;;
  *)
    die "Usage: --add <name> '<key>' [--from <ip>] | --list | --remove <name> | --new-token"
    ;;
esac
