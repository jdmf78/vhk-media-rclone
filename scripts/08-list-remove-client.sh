#!/usr/bin/env bash
# 08-list-remove-client.sh   (SERVER)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Usage:
#   ./scripts/08-list-remove-client.sh --list
#   ./scripts/08-list-remove-client.sh --remove <name>
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root
[[ -f ${ETC_DIR}/distribution.env ]] || die "Run ./scripts/06-setup-distribution.sh first"
# shellcheck disable=SC1091
source "${ETC_DIR}/distribution.env"

case "${1:-}" in
  --list)
    printf '%-20s %-16s %-8s\n' NAME FROM CASCADE
    grep -o 'from="[^"]*".* vhk-client:.*$' "${KEYS_FILE}" | while read -r line; do
      n="${line##*vhk-client:}"
      f="${line#from=\"}"; f="${f%%\"*}"
      c=no; [[ -f ${ETC_DIR}/cascade.d/${n}.env ]] && c=yes
      printf '%-20s %-16s %-8s\n' "${n}" "${f}" "${c}"
    done || true
    ;;
  --remove)
    name="${2:-}"
    grep -q " vhk-client:${name}$" "${KEYS_FILE}" || die "No client named '${name}'"
    tmp="$(mktemp)"
    grep -v " vhk-client:${name}$" "${KEYS_FILE}" >"${tmp}" || true
    install -m 644 "${tmp}" "${KEYS_FILE}"
    rm -f "${tmp}" "${ETC_DIR}/cascade.d/${name}.env"
    ok "Client '${name}' removed. Its key no longer works."
    ;;
  *) die "Use --list | --remove <name>" ;;
esac
