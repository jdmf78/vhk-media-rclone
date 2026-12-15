#!/usr/bin/env bash
# 07-add-client.sh   (SERVER)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Allow one client server to pull the replica, read-only.
#   rsync  -> key added for MIRROR_USER, forced to "rrsync -ro EXPORT_PATH"
#   rclone -> key added for SFTP_USER (chrooted read-only sftp, see sshd)
#
# Usage:
#   ./scripts/07-add-client.sh <name> <rsync|rclone> '<ssh public key>' [--from <ip/cidr>]
#   ./scripts/07-add-client.sh <name> <rsync|rclone> /path/to/key.pub   [--from <ip/cidr>]
#
# Re-running with the same name replaces that client's entry (also when
# switching method).
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root

[[ -f ${ETC_DIR}/distribution.env && -f ${ETC_DIR}/distribution.paths ]] \
  || die "Run scripts/06-setup-distribution.sh first"
# shellcheck disable=SC1091
source "${ETC_DIR}/distribution.env"
# shellcheck disable=SC1091
source "${ETC_DIR}/distribution.paths"

name="${1:-}"; method="${2:-}"; key="${3:-}"
[[ $# -ge 3 ]] && shift 3
from=""
if [[ ${1:-} == "--from" ]]; then from="${2:-}"; fi

[[ ${name} =~ ^[A-Za-z0-9._-]+$ ]] || die "Name must be letters, digits, . _ - (got '${name}')"
[[ ${method} == rsync || ${method} == rclone ]] || die "Method must be rsync or rclone"
[[ -n ${key} ]] || die "Missing public key"
[[ -f ${key} ]] && key="$(head -n1 "${key}")"
[[ -z ${from} || ${from} =~ ^[0-9A-Fa-f:.,/*]+$ ]] || die "Invalid --from value"

# Validate the key and keep only "type base64"
read -r ktype kdata _ <<<"${key}"
[[ ${ktype} =~ ^(ssh-ed25519|ecdsa-sha2-nistp(256|384|521)|ssh-rsa)$ ]] || die "Unsupported key type: ${ktype}"
printf '%s %s\n' "${ktype}" "${kdata}" | ssh-keygen -lf - >/dev/null || die "Not a valid SSH public key"

case "${method}" in
  rsync)
    keyfile="${KEYS_DIR}/${MIRROR_USER}"
    opts="restrict,command=\"${RRSYNC} -ro ${EXPORT_PATH}\""
    account="${MIRROR_USER}"
    ;;
  rclone)
    keyfile="${KEYS_DIR}/${SFTP_USER}"
    opts="restrict"          # sshd ForceCommand + ChrootDirectory apply
    account="${SFTP_USER}"
    ;;
esac
[[ -n ${from} ]] && opts="${opts},from=\"${from}\""
line="${opts} ${ktype} ${kdata} vhk-client:${name}:${method}"

# Remove any previous entry for this name from both key files
for f in "${KEYS_DIR}/${MIRROR_USER}" "${KEYS_DIR}/${SFTP_USER}"; do
  [[ -f ${f} ]] || continue
  tmp="$(mktemp)"
  grep -v " vhk-client:${name}:" "${f}" >"${tmp}" || true
  install -o root -g root -m 644 "${tmp}" "${f}"
  rm -f "${tmp}"
done
echo "${line}" >>"${keyfile}"

ok "Client '${name}' added: ${method}, read-only, account ${account}${from:+, from ${from}}"
echo "  Fingerprint: $(printf '%s %s\n' "${ktype}" "${kdata}" | ssh-keygen -lf -)"
