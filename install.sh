#!/usr/bin/env bash
# install.sh
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Full setup on a fresh Linux server, in order:
#   1. create sync user (vhk)
#   2. install rclone
#   3. configure rclone (asks for client secret) and test read-only access
#   4. initial sync (dry run / full / skip)
#   5. install and enable the systemd service + timer
#
# Usage: ./install.sh
#        ./install.sh --sync=full|dry-run|skip
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root

SYNC_MODE=""
for arg in "$@"; do
  case "${arg}" in
    --sync=full|--sync=dry-run|--sync=skip) SYNC_MODE="${arg#--sync=}" ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) die "Unknown option ${arg}" ;;
  esac
done

S="${REPO_DIR}/scripts"
chmod +x "${S}"/*.sh "${REPO_DIR}/bin/vhk-sync.sh"

log "Step 1/5: sync user";            "${S}/01-create-user.sh"
log "Step 2/5: rclone";               "${S}/02-install-rclone.sh"
log "Step 3/5: rclone configuration"; "${S}/03-configure-rclone.sh"

load_settings
log "Step 4/5: initial sync"
if [[ -z ${SYNC_MODE} ]]; then
  "${S}/04-initial-sync.sh" --size || true
  echo
  echo "  f) full first sync now (can take hours, best inside tmux/screen)"
  echo "  d) dry run only (shows what would be downloaded)"
  echo "  s) skip (the service will do the first sync on its first run)"
  read -r -p "Choose [f/d/s]: " choice
  case "${choice}" in
    f|F) SYNC_MODE="full" ;;
    d|D) SYNC_MODE="dry-run" ;;
    *)   SYNC_MODE="skip" ;;
  esac
fi
case "${SYNC_MODE}" in
  full)    "${S}/04-initial-sync.sh" --full ;;
  dry-run) "${S}/04-initial-sync.sh" --dry-run ;;
  skip)    log "Initial sync skipped" ;;
esac

log "Step 5/5: systemd service and timer"
"${S}/05-install-service.sh"

echo
ok "Installation complete"
cat <<EOF

  Source        ${REMOTE_SPEC}
  Destination   ${DEST}
  Runs as       ${SYNC_USER}
  Schedule      ${SCHEDULE}

  Useful commands (as root):
    systemctl list-timers vhk-sync.timer
    journalctl -u vhk-sync.service -f
    ${REPO_DIR}/scripts/04-initial-sync.sh --check
    /usr/local/bin/vhk-sync.sh            # manual run

EOF
