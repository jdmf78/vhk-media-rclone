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
# Optional cascade (the server triggers this client after each sync).
# install-client.sh prints these values ready to paste:
#   --trigger-url <https://client:9443/hooks/vhk-sync> --trigger-token <t> --trigger-pin <p>
#
# Re-running with the same name replaces that client's entry (also when
# switching method).
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root

[[ -f ${ETC_DIR}/distribution.env && -f ${ETC_DIR}/distribution.paths ]] \
  || die "Run scripts/06-setup-distribution.sh first"
ensure_setting "${ETC_DIR}/distribution.env" "${REPO_DIR}/config/distribution.env" ALLOWED_NETWORK
# shellcheck disable=SC1091
source "${ETC_DIR}/distribution.env"
# shellcheck disable=SC1091
source "${ETC_DIR}/distribution.paths"

name="${1:-}"; method="${2:-}"; key="${3:-}"
[[ $# -ge 3 ]] && shift 3
from=""; t_url=""; t_token=""; t_pin=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --from)          from="${2:-}"; shift 2 ;;
    --trigger-url)   t_url="${2:-}"; shift 2 ;;
    --trigger-token) t_token="${2:-}"; shift 2 ;;
    --trigger-pin)   t_pin="${2:-}"; shift 2 ;;
    *) die "Unknown option $1" ;;
  esac
done
if [[ -n ${t_url}${t_token}${t_pin} ]]; then
  [[ ${t_url} =~ ^https://[A-Za-z0-9.:_-]+/hooks/vhk-sync$ ]] || die "Invalid --trigger-url"
  [[ ${t_token} =~ ^[0-9a-f]{64}$ ]] || die "Invalid --trigger-token"
  [[ ${t_pin} =~ ^[A-Za-z0-9+/=]{44}$ ]] || die "Invalid --trigger-pin"
fi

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
# Default: only from the allowed network
[[ -z ${from} ]] && from="${ALLOWED_NETWORK:-}"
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

# Cascade entry (root only, mode 600)
install -d -m 700 "${ETC_DIR}/cascade.d"
rm -f "${ETC_DIR}/cascade.d/${name}.env"
if [[ -n ${t_url} ]]; then
  ( umask 077
    printf 'TRIGGER_URL="%s"\nTRIGGER_TOKEN="%s"\nTRIGGER_PIN="%s"\n' "${t_url}" "${t_token}" "${t_pin}" \
      >"${ETC_DIR}/cascade.d/${name}.env" )
  if curl -fsS -X POST --max-time 10 -k --pinnedpubkey "sha256//${t_pin}" \
       -H "X-Token: ${t_token}" "${t_url}" >/dev/null 2>&1; then
    ok "Cascade enabled and tested: the server triggers ${name} after each sync"
  else
    warn "Cascade saved, but ${t_url} did not answer yet (firewall on the client?)"
  fi
fi

ok "Client '${name}' added: ${method}, read-only, account ${account}${from:+, from ${from}}"
echo "  Fingerprint: $(printf '%s %s\n' "${ktype}" "${kdata}" | ssh-keygen -lf -)"
