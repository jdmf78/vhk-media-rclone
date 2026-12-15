#!/usr/bin/env bash
# vhk-sync.sh   (SERVER)
# One-way mirror: SharePoint folder (master) -> local copy.
# Installed to /usr/local/bin/vhk-sync.sh and run by vhk-sync.service.
#
# RUN AS: systemd runs it as vhk. By hand: run as root, it switches to vhk.
#
# Usage: vhk-sync.sh [--dry-run | --progress]
set -euo pipefail
export LANG=C.UTF-8 LC_ALL=C.UTF-8

SETTINGS="${VHK_SYNC_SETTINGS:-/etc/vhk-media-rclone/settings.env}"
# shellcheck disable=SC1090
source "${SETTINGS}"

if [[ ${EUID} -eq 0 ]]; then
  exec runuser -u "${SYNC_USER}" -- env VHK_SYNC_SETTINGS="${SETTINGS}" "$0" "$@"
fi
[[ $(id -un) == "${SYNC_USER}" ]] || { echo "Run this as root" >&2; exit 1; }

mode="${1:-}"
REMOTE="${REMOTE_NAME}:${REMOTE_PATH}"
mkdir -p "${DEST}"

# Shared lock (outside the mirrored folder) for service and manual runs
exec 9>"${DEST_ROOT}/.vhk-sync.lock"
flock -n 9 || { echo "Sync already running, skipping"; exit 0; }

flags=(--config "${RCLONE_CONFIG}" --create-empty-src-dirs
       --transfers "${TRANSFERS:-6}" --checkers "${CHECKERS:-8}" --tpslimit "${TPSLIMIT:-10}"
       --retries 3 --low-level-retries 10)
[[ -n ${MAX_DELETE:-} ]] && flags+=(--max-delete "${MAX_DELETE}")
# shellcheck disable=SC2206
[[ -n ${EXTRA_FLAGS:-} ]] && flags+=(${EXTRA_FLAGS})
case "${mode}" in
  --dry-run)  flags+=(--dry-run -v) ;;
  --progress) flags+=(-P) ;;
  *)          flags+=(--log-level INFO --stats 15m --stats-one-line) ;;
esac

start="$(date +%s)"
echo "Sync start: ${REMOTE} -> ${DEST}"
/usr/bin/rclone sync "${REMOTE}" "${DEST}" "${flags[@]}"
echo "Sync finished"

# A remote trigger that arrived during the run gets one extra run
REQUEST=/var/lib/vhk-trigger/request
if [[ -z ${mode} && -f ${REQUEST} && $(stat -c %Y "${REQUEST}") -gt ${start} ]]; then
  echo "Sync requested during the run, syncing again"
  /usr/bin/rclone sync "${REMOTE}" "${DEST}" "${flags[@]}"
  echo "Sync finished"
fi
