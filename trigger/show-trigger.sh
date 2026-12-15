#!/usr/bin/env bash
# trigger/show-trigger.sh   (SERVER and CLIENT)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Show how to trigger a sync on this machine remotely: SSH command,
# webhook URL, token, certificate pin, curl example.
#
# Usage: ./trigger/show-trigger.sh
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root

TETC="/etc/vhk-trigger"
[[ -f ${TETC}/trigger.env ]] || die "Trigger not set up. Run ./trigger/setup-trigger.sh"
# shellcheck disable=SC1091
source "${TETC}/trigger.env"
host="$(hostname -I 2>/dev/null | awk '{print $1}')"

echo
echo "  Remote trigger on $(hostname)"
echo "  ------------------------------------------------------------------"
if [[ ${SSH_TRIGGER} == yes ]]; then
  echo "  SSH      ssh -i <your key> ${TRIGGER_USER}@${host:-<this host>}"
  echo "           allow a key:  ./trigger/manage-keys.sh --add <name> '<public key>'"
fi
if [[ ${WEBHOOK} == yes && -f ${TETC}/info.env ]]; then
  # shellcheck disable=SC1091
  source "${TETC}/info.env"
  echo "  Webhook  POST ${TRIGGER_URL}"
  echo "           header  X-Token: ${TRIGGER_TOKEN}"
  echo "           TLS pin sha256//${TRIGGER_PIN}"
  echo
  echo "  Test:"
  echo "    curl -X POST -k --pinnedpubkey 'sha256//${TRIGGER_PIN}' \\"
  echo "         -H 'X-Token: ${TRIGGER_TOKEN}' ${TRIGGER_URL}"
fi
echo
echo "  Log:  journalctl -t vhk-trigger -n 20"
echo
