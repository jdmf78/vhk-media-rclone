#!/usr/bin/env bash
# 01-create-user.sh
# Create the non-root sync user (default: vhk) that runs the sync and owns
# the data. Safe to run again.
#
# Usage: sudo ./scripts/01-create-user.sh [--no-password]
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root
load_settings

SET_PASSWORD=1
[[ ${1:-} == "--no-password" ]] && SET_PASSWORD=0

if id "${SYNC_USER}" &>/dev/null; then
  ok "User ${SYNC_USER} already exists"
else
  log "Creating user ${SYNC_USER}"
  useradd --create-home --shell /bin/bash --user-group "${SYNC_USER}"
  ok "User ${SYNC_USER} created"
  if [[ ${SET_PASSWORD} -eq 1 ]]; then
    log "Set a password for ${SYNC_USER} (used for console/SSH login)"
    passwd "${SYNC_USER}"
  fi
fi

# Let the user read the journal (journalctl -u vhk-sync) without sudo
if getent group systemd-journal >/dev/null; then
  usermod -aG systemd-journal "${SYNC_USER}"
  ok "${SYNC_USER} added to systemd-journal group"
fi

# UTF-8 locale for interactive shells (æøå shown correctly by ls)
HOME_DIR="$(getent passwd "${SYNC_USER}" | cut -d: -f6)"
BASHRC="${HOME_DIR}/.bashrc"
touch "${BASHRC}"
if ! grep -q 'vhk-media-rclone locale' "${BASHRC}"; then
  cat >>"${BASHRC}" <<'EOF'

# vhk-media-rclone locale (UTF-8 for Danish characters)
export LANG=C.UTF-8
export LC_ALL=C.UTF-8
EOF
  chown "${SYNC_USER}:${SYNC_GROUP}" "${BASHRC}"
  ok "UTF-8 locale added to ${BASHRC}"
fi

# Data folder
install -d -o "${SYNC_USER}" -g "${SYNC_GROUP}" -m 750 "${DEST_ROOT}"
install -d -o "${SYNC_USER}" -g "${SYNC_GROUP}" -m 750 "${DEST}"
ok "Data folder ready: ${DEST}"
