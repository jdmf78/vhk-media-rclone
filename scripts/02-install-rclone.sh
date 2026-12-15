#!/usr/bin/env bash
# 02-install-rclone.sh   (SERVER)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Installs rsync and the latest official rclone (distribution packages are
# often too old for client_credentials).
#
# Usage: ./scripts/02-install-rclone.sh
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root

apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl unzip ca-certificates rsync >/dev/null

rc=0
curl -fsSL https://rclone.org/install.sh | bash >/dev/null || rc=$?
# exit code 3 = latest version already installed
[[ ${rc} -eq 0 || ${rc} -eq 3 ]] || die "rclone installation failed (exit ${rc})"
ok "$(rclone version | head -n1)"
