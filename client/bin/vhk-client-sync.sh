#!/usr/bin/env bash
# vhk-client-sync.sh   (CLIENT)
# One-way pull with rsync: server (master) -> this client. Exact mirror,
# deletions included. Tries the server IP first, then the host name.
# Installed to /usr/local/bin/vhk-client-sync.sh, run by vhk-client-sync.service.
#
# RUN AS: systemd runs it as vhk. By hand: run as root, it switches to vhk.
#
# Usage: vhk-client-sync.sh [--dry-run | --progress]
set -euo pipefail
export LANG=C.UTF-8 LC_ALL=C.UTF-8

SETTINGS="${VHK_CLIENT_SETTINGS:-/etc/vhk-media-client/client.env}"
# shellcheck disable=SC1090
source "${SETTINGS}"
SERVER_USER="${SERVER_USER:-vhk-mirror}"

if [[ ${EUID} -eq 0 ]]; then
  exec runuser -u "${SYNC_USER}" -- env VHK_CLIENT_SETTINGS="${SETTINGS}" "$0" "$@"
fi
[[ $(id -un) == "${SYNC_USER}" ]] || { echo "Run this as root" >&2; exit 1; }

mode="${1:-}"
mkdir -p "${DEST}"
exec 9>"${DEST_ROOT}/.vhk-client-sync.lock"
flock -n 9 || { echo "Pull already running, skipping"; exit 0; }

ssh_cmd="ssh -i ${SSH_KEY} -p ${SERVER_PORT} -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10"
ssh_cmd+=" -o StrictHostKeyChecking=yes -o UserKnownHostsFile=${KNOWN_HOSTS}"
flags=(-a --delete --delete-delay -h --info=stats1)
[[ -n ${MAX_DELETE:-} ]] && flags+=(--max-delete="${MAX_DELETE}")
[[ ${mode} == --dry-run ]] && flags+=(--dry-run -v)
[[ ${mode} == --progress ]] && flags+=(--info=progress2)

# Path ./ is the folder the server exports (rrsync)
pull() {
  local host
  for host in "${SERVER_HOST}" ${SERVER_HOST_FALLBACK:+"${SERVER_HOST_FALLBACK}"}; do
    echo "Pull from ${host} -> ${DEST}"
    rsync "${flags[@]}" -e "${ssh_cmd}" "${SERVER_USER}@${host}:./" "${DEST}/" && return 0
    echo "Pull from ${host} failed" >&2
  done
  return 1
}

start="$(date +%s)"
pull
echo "Pull finished"

# A remote trigger that arrived during the pull gets one extra pull
REQUEST=/var/lib/vhk-trigger/request
if [[ -z ${mode} && -f ${REQUEST} && $(stat -c %Y "${REQUEST}") -gt ${start} ]]; then
  echo "Sync requested during the pull, pulling again"
  pull
fi
