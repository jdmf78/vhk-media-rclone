#!/usr/bin/env bash
# vhk-client-sync.sh   (CLIENT)
# One-way pull: vhk-media-rclone server (master) -> this client.
# Exact mirror: new/changed files copied, deleted files removed locally.
# Installed to /usr/local/bin/vhk-client-sync.sh, run by vhk-client-sync.service.
#
# RUN AS: systemd runs it as vhk. To run it by hand, run it as root:
#         it switches to vhk by itself, so the data stays owned by vhk.
#
# Usage:
#   vhk-client-sync.sh            normal run
#   vhk-client-sync.sh --dry-run  show what would change
#   vhk-client-sync.sh --progress run with live progress (first pull)
set -euo pipefail

export LANG=C.UTF-8
export LC_ALL=C.UTF-8

SETTINGS="${VHK_CLIENT_SETTINGS:-/etc/vhk-media-client/client.env}"
[[ -f ${SETTINGS} ]] || { echo "Settings file not found: ${SETTINGS}" >&2; exit 1; }
# shellcheck disable=SC1090
source "${SETTINGS}"
if [[ -z ${SERVER_USER:-} ]]; then
  if [[ ${METHOD} == rclone ]]; then SERVER_USER="vhk-mirror-sftp"; else SERVER_USER="vhk-mirror"; fi
fi

if [[ ${EUID} -eq 0 ]]; then
  exec runuser -u "${SYNC_USER}" -- env VHK_CLIENT_SETTINGS="${SETTINGS}" "$0" "$@"
fi
if [[ $(id -un) != "${SYNC_USER}" ]]; then
  echo "Run this as root (current user: $(id -un))" >&2
  exit 1
fi

mode="${1:-}"
mkdir -p "${DEST}"

LOCK="${DEST_ROOT}/.vhk-client-sync.lock"
exec 9>"${LOCK}"
if ! flock -n 9; then
  echo "Pull already running, skipping"
  exit 0
fi

# Pull from one address. Returns non-zero if it failed.
pull_from() {
local host="$1"
echo "Pull start (${METHOD}): ${SERVER_USER}@${host} -> ${DEST}"

case "${METHOD}" in
  rsync)
    ssh_cmd="ssh -i ${SSH_KEY} -p ${SERVER_PORT} -o IdentitiesOnly=yes -o BatchMode=yes"
    ssh_cmd+=" -o ConnectTimeout=10 -o StrictHostKeyChecking=yes -o UserKnownHostsFile=${KNOWN_HOSTS}"
    flags=(-a --delete --delete-delay -h --info=stats1)
    [[ -n ${MAX_DELETE:-} ]] && flags+=(--max-delete="${MAX_DELETE}")
    [[ ${mode} == "--dry-run" ]] && flags+=(--dry-run -v)
    [[ ${mode} == "--progress" ]] && flags+=(--info=progress2)
    # Path is relative to the folder the server exports (rrsync)
    rsync "${flags[@]}" -e "${ssh_cmd}" "${SERVER_USER}@${host}:./" "${DEST}/" || return $?
    ;;
  rclone)
    flags=(--config "${RCLONE_CONFIG}" --create-empty-src-dirs
           --transfers 4 --checkers 8 --retries 3 --low-level-retries 10)
    [[ -n ${MAX_DELETE:-} ]] && flags+=(--max-delete "${MAX_DELETE}")
    case "${mode}" in
      --dry-run)  flags+=(--dry-run -v) ;;
      --progress) flags+=(-P) ;;
      *)          flags+=(--log-level INFO --stats 15m --stats-one-line) ;;
    esac
    /usr/bin/rclone sync "${RCLONE_REMOTE}:" "${DEST}" "${flags[@]}" --sftp-host "${host}" || return $?
    ;;
  *)
    echo "Unknown METHOD '${METHOD}' (use rsync or rclone)" >&2
    exit 1
    ;;
esac

echo "Pull finished: ${DEST}"
}

# Try the primary address (IP), then the fallback (host name).
pull() {
  if pull_from "${SERVER_HOST}"; then
    return 0
  fi
  if [[ -n ${SERVER_HOST_FALLBACK:-} && ${SERVER_HOST_FALLBACK} != "${SERVER_HOST}" ]]; then
    echo "Primary ${SERVER_HOST} failed, trying fallback ${SERVER_HOST_FALLBACK}" >&2
    pull_from "${SERVER_HOST_FALLBACK}"
    return $?
  fi
  return 1
}

# A remote trigger during a running pull is not lost: if the trigger file
# was touched after this run started, pull once more (max 3 runs).
REQUEST="/var/lib/vhk-trigger/request"
for run in 1 2 3; do
  start="$(date +%s)"
  pull
  if [[ -z ${mode} && -f ${REQUEST} && $(stat -c %Y "${REQUEST}") -gt ${start} && ${run} -lt 3 ]]; then
    echo "New sync request arrived during the pull, pulling again"
  else
    break
  fi
done
