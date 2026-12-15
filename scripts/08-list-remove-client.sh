#!/usr/bin/env bash
# 08-list-remove-client.sh   (SERVER)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# List the client servers allowed to pull, or remove one.
#
# Usage:
#   ./scripts/08-list-remove-client.sh --list
#   ./scripts/08-list-remove-client.sh --remove <name>
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root

[[ -f ${ETC_DIR}/distribution.env ]] || die "Run scripts/06-setup-distribution.sh first"
# shellcheck disable=SC1091
source "${ETC_DIR}/distribution.env"

KEYFILES=("${KEYS_DIR}/${MIRROR_USER}" "${KEYS_DIR}/${SFTP_USER}")
re='(ssh-ed25519|ecdsa-sha2-nistp[0-9]+|ssh-rsa) ([A-Za-z0-9+/=]+) vhk-client:([^:]+):([a-z]+)$'
from_re='from="([^"]+)"'

case "${1:-}" in
  --list)
    found=0
    printf '%-20s %-7s %-18s %-8s %s\n' NAME METHOD FROM CASCADE FINGERPRINT
    for f in "${KEYFILES[@]}"; do
      [[ -f ${f} ]] || continue
      while IFS= read -r line; do
        [[ ${line} =~ ${re} ]] || continue
        found=1
        ktype="${BASH_REMATCH[1]}"; kdata="${BASH_REMATCH[2]}"
        n="${BASH_REMATCH[3]}";     m="${BASH_REMATCH[4]}"
        fr="any"
        [[ ${line} =~ ${from_re} ]] && fr="${BASH_REMATCH[1]}"
        fp="$(printf '%s %s\n' "${ktype}" "${kdata}" | ssh-keygen -lf - | awk '{print $2}')"
        cas="no"; [[ -f ${ETC_DIR}/cascade.d/${n}.env ]] && cas="yes"
        printf '%-20s %-7s %-18s %-8s %s\n' "${n}" "${m}" "${fr}" "${cas}" "${fp}"
      done <"${f}"
    done
    [[ ${found} -eq 1 ]] || echo "(no clients configured)"
    ;;
  --remove)
    name="${2:-}"
    [[ -n ${name} ]] || die "Usage: --remove <name>"
    removed=0
    for f in "${KEYFILES[@]}"; do
      [[ -f ${f} ]] || continue
      if grep -q " vhk-client:${name}:" "${f}"; then
        tmp="$(mktemp)"
        grep -v " vhk-client:${name}:" "${f}" >"${tmp}" || true
        install -o root -g root -m 644 "${tmp}" "${f}"
        rm -f "${tmp}"
        removed=1
      fi
    done
    rm -f "${ETC_DIR}/cascade.d/${name}.env"
    [[ ${removed} -eq 1 ]] || die "No client named '${name}'"
    ok "Client '${name}' removed. Its key can no longer connect."
    ;;
  *)
    die "Usage: --list | --remove <name>"
    ;;
esac
