#!/usr/bin/env bash
# install-server.sh   (SERVER: pulls from SharePoint)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# For the ONE server that pulls from SharePoint. Clients use install-client.sh.
#
#   1. user vhk and data folder
#   2. rclone and rsync
#   3. rclone config (asks for client_secret), tests read works / write refused
#   4. first sync (asks: full, dry run or skip)
#   5. hourly sync service
#   6. client access: rsync read-only for 10.15.2.0/24
#   7. remote trigger: SSH + HTTPS webhook, cascade to clients
#
# Usage: ./install-server.sh
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root
S="${REPO_DIR}/scripts"

log "1/7 User";              "${S}/01-create-user.sh"
log "2/7 rclone";            "${S}/02-install-rclone.sh"
log "3/7 rclone config";     "${S}/03-configure-rclone.sh"

log "4/7 First sync"
"${S}/04-initial-sync.sh" --size || true
read -r -p "First sync now? f = full, d = dry run, s = skip (timer does it) [f/d/s]: " c
case "${c}" in
  f|F) "${S}/04-initial-sync.sh" --full ;;
  d|D) "${S}/04-initial-sync.sh" --dry-run ;;
esac

log "5/7 Hourly service";    "${S}/05-install-service.sh"
log "6/7 Client access";     "${S}/06-setup-distribution.sh"
log "7/7 Remote trigger";    "${REPO_DIR}/trigger/setup-trigger.sh" --role server

ok "Server installation complete"
