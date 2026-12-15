#!/usr/bin/env bash
# 01-create-user.sh   (SERVER)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Creates user vhk (no password; it only owns the data and runs the service)
# and the data folder. Safe to run again.
#
# Usage: ./scripts/01-create-user.sh
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root
load_settings

if ! id "${SYNC_USER}" &>/dev/null; then
  useradd --create-home --shell /bin/bash --user-group "${SYNC_USER}"
  ok "User ${SYNC_USER} created (no password)"
fi
# UTF-8 so æøå show correctly in ls
HOME_DIR="$(getent passwd "${SYNC_USER}" | cut -d: -f6)"
grep -q 'LANG=C.UTF-8' "${HOME_DIR}/.bashrc" 2>/dev/null \
  || printf '\nexport LANG=C.UTF-8 LC_ALL=C.UTF-8\n' >>"${HOME_DIR}/.bashrc"

install -d -o "${SYNC_USER}" -g "${SYNC_GROUP}" -m 750 "${DEST_ROOT}" "${DEST}"
ok "Data folder: ${DEST}"
