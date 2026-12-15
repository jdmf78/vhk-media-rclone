#!/usr/bin/env bash
# uninstall-server.sh   (SERVER)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Removes services, timers, scripts and SSH access for clients and triggers.
# Note: removing vhk-clients.conf lets vhk log in with normal SSH rules again.
# Keeps users, settings, rclone config, token, certificate and all data.
#
# Usage: ./uninstall-server.sh
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root

systemctl disable --now vhk-sync.timer vhk-trigger.path vhk-webhook.service 2>/dev/null || true
rm -f /etc/systemd/system/vhk-{sync.service,sync.timer,cascade.service,trigger.path,webhook.service} \
      /usr/local/bin/vhk-{sync.sh,cascade,trigger-request} \
      /etc/ssh/sshd_config.d/vhk-{clients,mirror,trigger}.conf
systemctl daemon-reload
reload_sshd
ok "Removed. Kept users, settings and data."
