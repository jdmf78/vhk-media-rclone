#!/usr/bin/env bash
# uninstall-client.sh   (CLIENT)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Removes the pull service, timer, script and remote trigger.
# Keeps the user, settings, SSH key and all data.
# To revoke the client on the server: ./scripts/08-list-remove-client.sh --remove <name>
#
# Usage: ./uninstall-client.sh
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root

systemctl disable --now vhk-client-sync.timer vhk-trigger.path vhk-webhook.service 2>/dev/null || true
rm -f /etc/systemd/system/vhk-{client-sync.service,client-sync.timer,trigger.path,webhook.service} \
      /usr/local/bin/vhk-{client-sync.sh,trigger-request} \
      /etc/ssh/sshd_config.d/vhk-trigger.conf
systemctl daemon-reload
reload_sshd
ok "Removed. Kept user, settings, key and data."
