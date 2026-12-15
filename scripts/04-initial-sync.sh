#!/usr/bin/env bash
# 04-initial-sync.sh   (SERVER)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# First sync by hand, with progress. rclone runs as vhk, so vhk owns the data.
#
# Usage:
#   ./scripts/04-initial-sync.sh --size      size of the SharePoint folder
#   ./scripts/04-initial-sync.sh --dry-run   show what would change
#   ./scripts/04-initial-sync.sh --full      full sync (use tmux), then verify
#   ./scripts/04-initial-sync.sh --check     compare SharePoint and local copy
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root
load_settings
[[ -f ${ETC_SETTINGS} ]] || die "Run ./scripts/03-configure-rclone.sh first"

SYNC="${REPO_DIR}/bin/vhk-sync.sh"
check() { as_sync_user rclone check "${REMOTE_SPEC}" "${DEST}" --config "${RCLONE_CONFIG}"; }

case "${1:-}" in
  --size)    as_sync_user rclone size "${REMOTE_SPEC}" --config "${RCLONE_CONFIG}" ;;
  --dry-run) "${SYNC}" --dry-run ;;
  --full)
    if [[ -z ${TMUX:-} && -z ${STY:-} ]]; then
      warn "Not inside tmux. The sync stops if your SSH session drops."
      confirm "Continue anyway?" || exit 1
    fi
    "${SYNC}" --progress
    check && ok "Local copy is identical to SharePoint"
    ;;
  --check)   check ;;
  *)         die "Use --size | --dry-run | --full | --check" ;;
esac
