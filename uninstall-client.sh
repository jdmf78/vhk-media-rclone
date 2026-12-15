#!/usr/bin/env bash
# uninstall-client.sh   (CLIENT)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Stop and remove the client pull service, timer and script.
# Keeps the user, settings, SSH key and all pulled data.
# To revoke access, also run on the server:
#   ./scripts/08-list-remove-client.sh --remove <client-name>
#
# Usage: ./uninstall-client.sh
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root

systemctl disable --now vhk-client-sync.timer 2>/dev/null || true
systemctl stop vhk-client-sync.service 2>/dev/null || true
rm -f /etc/systemd/system/vhk-client-sync.service /etc/systemd/system/vhk-client-sync.timer
rm -f /usr/local/bin/vhk-client-sync.sh
systemctl daemon-reload
ok "Client service, timer and script removed"
log "Kept: user, /etc/vhk-media-client, SSH key and pulled data"
