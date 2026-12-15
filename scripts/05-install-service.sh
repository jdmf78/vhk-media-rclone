#!/usr/bin/env bash
# 05-install-service.sh   (SERVER)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Installs the sync script, the hourly service and timer, and the cascade
# service (triggers clients after each successful sync).
# Run again after changing /etc/vhk-media-rclone/settings.env.
#
# Usage: ./scripts/05-install-service.sh
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root
load_settings
[[ -f ${RCLONE_CONFIG} ]] || die "Run ./scripts/03-configure-rclone.sh first"

install -m 755 "${REPO_DIR}/bin/vhk-sync.sh" /usr/local/bin/vhk-sync.sh
install -m 755 "${REPO_DIR}/trigger/bin/vhk-cascade" /usr/local/bin/vhk-cascade
install -m 644 "${REPO_DIR}/trigger/systemd/vhk-cascade.service" /etc/systemd/system/
install -d -m 700 "${ETC_DIR}/cascade.d"

for u in vhk-sync.service vhk-sync.timer; do
  sed -e "s|@SYNC_USER@|${SYNC_USER}|g" -e "s|@SYNC_GROUP@|${SYNC_GROUP}|g" \
      -e "s|@DEST_ROOT@|${DEST_ROOT}|g" -e "s|@RCLONE_CONFIG_DIR@|${RCLONE_CONFIG_DIR}|g" \
      -e "s|@SETTINGS_FILE@|${ETC_SETTINGS}|g" -e "s|@SCHEDULE@|${SCHEDULE}|g" \
      "${REPO_DIR}/systemd/${u}.in" >"/etc/systemd/system/${u}"
done

systemctl daemon-reload
systemctl enable --now vhk-sync.timer
ok "Hourly sync enabled (${SCHEDULE})"
