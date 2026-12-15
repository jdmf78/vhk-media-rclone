#!/usr/bin/env bash
# 02-install-rclone.sh
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Install base packages and the latest official rclone build.
# Distro rclone packages are often too old for client_credentials support.
#
# Usage: ./scripts/02-install-rclone.sh
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root

if command -v apt-get >/dev/null; then
  log "Installing base packages (apt)"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq curl unzip ca-certificates util-linux locales rsync >/dev/null
elif command -v dnf >/dev/null; then
  log "Installing base packages (dnf)"
  dnf install -y -q curl unzip ca-certificates util-linux
else
  warn "Unknown package manager. Make sure curl, unzip and flock are installed."
fi

# Make sure a UTF-8 locale is the system default
if command -v localectl >/dev/null; then
  current="$(localectl status 2>/dev/null | sed -n 's/.*LANG=\(\S*\).*/\1/p' | head -n1)"
  if [[ ! ${current} =~ UTF-8|utf8 ]]; then
    localectl set-locale LANG=C.UTF-8 || warn "Could not set system locale"
    ok "System locale set to C.UTF-8"
  fi
fi

log "Installing/updating rclone (official build)"
tmp="$(mktemp)"
trap 'rm -f "${tmp}"' EXIT
curl -fsSL https://rclone.org/install.sh -o "${tmp}"
rc=0
bash "${tmp}" || rc=$?
# install.sh exits 3 when the latest version is already installed
if [[ ${rc} -ne 0 && ${rc} -ne 3 ]]; then
  die "rclone installation failed (exit ${rc})"
fi

[[ -x /usr/bin/rclone ]] || die "rclone not found at /usr/bin/rclone"
ok "$(/usr/bin/rclone version | head -n1)"
