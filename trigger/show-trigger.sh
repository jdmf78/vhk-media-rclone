#!/usr/bin/env bash
# trigger/show-trigger.sh   (SERVER and CLIENT)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Shows how to trigger a sync on this machine.
#
# Usage: ./trigger/show-trigger.sh
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root
[[ -f /etc/vhk-trigger/info.env ]] || die "Run ./trigger/setup-trigger.sh first"
# shellcheck disable=SC1091
source /etc/vhk-trigger/trigger.env
# shellcheck disable=SC1091
source /etc/vhk-trigger/info.env
host="${TRIGGER_URL#https://}"; host="${host%%:*}"

cat <<EOF

  Remote trigger on $(hostname)   (allowed from ${ALLOWED_NETWORK})
  ----------------------------------------------------------------
  SSH      ssh -i <key> ${TRIGGER_USER}@${host}
           allow a key: ./trigger/manage-keys.sh --add <name> '<public key>'

  Webhook  POST ${TRIGGER_URL}
           X-Token: ${TRIGGER_TOKEN}

  Test     curl -X POST -k --pinnedpubkey 'sha256//${TRIGGER_PIN}' \\
             -H 'X-Token: ${TRIGGER_TOKEN}' ${TRIGGER_URL}

  Log      journalctl -t vhk-trigger -n 20

EOF
