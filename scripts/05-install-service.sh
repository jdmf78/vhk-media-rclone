#!/usr/bin/env bash
# 05-install-service.sh
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Install the sync script and the systemd service + timer, then enable the
# timer. Run again after changing /etc/vhk-media-rclone/settings.env.
#
# Usage: ./scripts/05-install-service.sh [--no-start]
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root
load_settings

START=1
[[ ${1:-} == "--no-start" ]] && START=0

[[ -f ${ETC_SETTINGS} ]] || die "Run scripts/03-configure-rclone.sh first (installs ${ETC_SETTINGS})"
[[ -f ${RCLONE_CONFIG} ]] || die "rclone config missing: ${RCLONE_CONFIG}"

log "Installing /usr/local/bin/vhk-sync.sh"
install -m 755 "${REPO_DIR}/bin/vhk-sync.sh" /usr/local/bin/vhk-sync.sh
install -m 755 "${REPO_DIR}/trigger/bin/vhk-cascade" /usr/local/bin/vhk-cascade
install -m 644 "${REPO_DIR}/trigger/systemd/vhk-cascade.service" /etc/systemd/system/vhk-cascade.service
install -d -m 700 "${ETC_DIR}/cascade.d"

render() {
  sed \
    -e "s|@SYNC_USER@|${SYNC_USER}|g" \
    -e "s|@SYNC_GROUP@|${SYNC_GROUP}|g" \
    -e "s|@DEST_ROOT@|${DEST_ROOT}|g" \
    -e "s|@RCLONE_CONFIG_DIR@|${RCLONE_CONFIG_DIR}|g" \
    -e "s|@SETTINGS_FILE@|${ETC_SETTINGS}|g" \
    -e "s|@SCHEDULE@|${SCHEDULE}|g" \
    "$1"
}

log "Installing systemd units"
render "${REPO_DIR}/systemd/vhk-sync.service.in" >/etc/systemd/system/vhk-sync.service
render "${REPO_DIR}/systemd/vhk-sync.timer.in"   >/etc/systemd/system/vhk-sync.timer
chmod 644 /etc/systemd/system/vhk-sync.service /etc/systemd/system/vhk-sync.timer

install -d -o "${SYNC_USER}" -g "${SYNC_GROUP}" -m 750 "${DEST_ROOT}"

if command -v systemd-analyze >/dev/null; then
  systemd-analyze verify /etc/systemd/system/vhk-sync.service \
    /etc/systemd/system/vhk-sync.timer 2>&1 | grep -v '^$' || true
fi

systemctl daemon-reload
if [[ ${START} -eq 1 ]]; then
  systemctl enable --now vhk-sync.timer
  ok "Timer enabled (${SCHEDULE})"
else
  systemctl enable vhk-sync.timer
  ok "Timer enabled, starts at next boot (--no-start)"
fi

systemctl list-timers vhk-sync.timer --no-pager || true
