#!/usr/bin/env bash
# 04-initial-sync.sh
# Run the first synchronisation by hand, with live progress.
# Can be run as root (switches to the sync user) or as the sync user.
#
# Usage:
#   ./scripts/04-initial-sync.sh --size      show size of the source folder
#   ./scripts/04-initial-sync.sh --dry-run   show what would happen, change nothing
#   ./scripts/04-initial-sync.sh --full      run the full first sync (use tmux/screen)
#   ./scripts/04-initial-sync.sh --check     verify local copy is identical
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
load_settings

mode="${1:-}"
if [[ -z ${mode} ]]; then
  echo "Choose: --size | --dry-run | --full | --check"
  exit 1
fi

if [[ $(id -un) != "${SYNC_USER}" && ${EUID} -ne 0 ]]; then
  die "Run as ${SYNC_USER} or with sudo"
fi

mapfile -t flags < <(sync_flags)

as_sync_user mkdir -p "${DEST}"

case "${mode}" in
  --size)
    log "Size of ${REMOTE_SPEC}"
    as_sync_user rclone --config "${RCLONE_CONFIG}" size "${REMOTE_SPEC}"
    ;;
  --dry-run)
    log "Dry run: ${REMOTE_SPEC} -> ${DEST} (nothing is changed)"
    as_sync_user rclone sync "${REMOTE_SPEC}" "${DEST}" "${flags[@]}" --dry-run -v
    ;;
  --full)
    if [[ -z ${TMUX:-} && -z ${STY:-} ]]; then
      warn "Not inside tmux/screen. A long first sync stops if your SSH session drops."
      confirm "Continue anyway?" || exit 1
    fi
    log "Full sync: ${REMOTE_SPEC} -> ${DEST}"
    lock="${DEST_ROOT}/.vhk-sync.lock"
    as_sync_user flock -n "${lock}" \
      rclone sync "${REMOTE_SPEC}" "${DEST}" "${flags[@]}" -P \
      || die "Sync failed or another sync is already running"
    ok "First sync finished"
    log "Verifying..."
    as_sync_user rclone check "${REMOTE_SPEC}" "${DEST}" --config "${RCLONE_CONFIG}" \
      && ok "Local copy is identical to SharePoint"
    ;;
  --check)
    log "Comparing ${REMOTE_SPEC} with ${DEST}"
    as_sync_user rclone check "${REMOTE_SPEC}" "${DEST}" --config "${RCLONE_CONFIG}"
    ;;
  *)
    die "Unknown option ${mode}. Use --size | --dry-run | --full | --check"
    ;;
esac
