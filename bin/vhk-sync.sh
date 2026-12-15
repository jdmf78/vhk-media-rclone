#!/usr/bin/env bash
# vhk-sync.sh
# One-way mirror: SharePoint folder (master) -> local replica.
# Installed to /usr/local/bin/vhk-sync.sh and run by vhk-sync.service.
#
# RUN AS: systemd runs it as vhk. To run it by hand, run it as root:
#         it switches to vhk by itself, so the data stays owned by vhk.
set -euo pipefail

# UTF-8 locale so Danish characters (æøåÆØÅ) are handled and logged correctly
export LANG=C.UTF-8
export LC_ALL=C.UTF-8

SETTINGS="${VHK_SYNC_SETTINGS:-/etc/vhk-media-rclone/settings.env}"
[[ -f ${SETTINGS} ]] || { echo "Settings file not found: ${SETTINGS}" >&2; exit 1; }
# shellcheck disable=SC1090
source "${SETTINGS}"

REMOTE="${REMOTE_NAME}:${REMOTE_PATH}"

if [[ ${EUID} -eq 0 ]]; then
  exec runuser -u "${SYNC_USER}" -- env VHK_SYNC_SETTINGS="${SETTINGS}" "$0" "$@"
fi
if [[ $(id -un) != "${SYNC_USER}" ]]; then
  echo "Run this as root (current user: $(id -un))" >&2
  exit 1
fi

mkdir -p "${DEST}"

# Lock lives in DEST_ROOT (outside the mirrored folder) so the systemd
# service and manual runs share it, even with PrivateTmp=yes.
LOCK="${DEST_ROOT}/.vhk-sync.lock"
exec 9>"${LOCK}"
if ! flock -n 9; then
  echo "Sync already running, skipping"
  exit 0
fi

flags=(
  --config "${RCLONE_CONFIG}"
  --create-empty-src-dirs
  --transfers "${TRANSFERS:-4}"
  --checkers "${CHECKERS:-8}"
  --tpslimit "${TPSLIMIT:-10}"
  --retries 3
  --low-level-retries 10
  --log-level INFO
  --stats 15m
  --stats-one-line
)
[[ -n ${MAX_DELETE:-} ]] && flags+=(--max-delete "${MAX_DELETE}")
if [[ -n ${EXTRA_FLAGS:-} ]]; then
  read -r -a extra <<<"${EXTRA_FLAGS}"
  flags+=("${extra[@]}")
fi

echo "Sync start: ${REMOTE} -> ${DEST}"
/usr/bin/rclone sync "${REMOTE}" "${DEST}" "${flags[@]}"
echo "Sync finished: ${REMOTE} -> ${DEST}"
