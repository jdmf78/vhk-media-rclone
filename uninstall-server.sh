#!/usr/bin/env bash
# uninstall-server.sh   (SERVER)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Stop and remove the service, timer and sync script.
# Keeps the user, the rclone config and all synced data.
#
# Usage: ./uninstall-server.sh
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root

systemctl disable --now vhk-sync.timer 2>/dev/null || true
systemctl stop vhk-sync.service 2>/dev/null || true
rm -f /etc/systemd/system/vhk-sync.service /etc/systemd/system/vhk-sync.timer
rm -f /usr/local/bin/vhk-sync.sh
systemctl daemon-reload
ok "Service, timer and script removed"
log "Kept: user, ${ETC_DIR}, rclone config and synced data"

# Remote trigger (keeps /etc/vhk-trigger so token and certificate survive)
systemctl disable --now vhk-trigger.path vhk-webhook.service 2>/dev/null || true
rm -f /etc/systemd/system/vhk-trigger.path /etc/systemd/system/vhk-webhook.service \
      /etc/systemd/system/vhk-cascade.service /usr/local/bin/vhk-cascade \
      /usr/local/bin/vhk-trigger-request /etc/ssh/sshd_config.d/vhk-trigger.conf
systemctl daemon-reload
systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null || true
ok "Remote trigger removed"
