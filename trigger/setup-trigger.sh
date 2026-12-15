#!/usr/bin/env bash
# trigger/setup-trigger.sh   (SERVER and CLIENT)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Remote "sync now". Run by install-server.sh and install-client.sh.
#   - account vhk-trigger (no password, no shell)
#   - path unit: touching /var/lib/vhk-trigger/request starts the local sync
#   - SSH:     ssh -i <key> vhk-trigger@<host>   (keys: trigger/manage-keys.sh)
#   - webhook: POST https://<host>:9443/hooks/vhk-sync, header X-Token
#              (self-signed TLS, random token, allowed network only)
#
# Usage: ./trigger/setup-trigger.sh --role server|client
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root
TETC=/etc/vhk-trigger
T="${REPO_DIR}/trigger"

case "${2:-}" in
  server) SERVICE=vhk-sync.service ;;
  client) SERVICE=vhk-client-sync.service ;;
  *) die "Usage: --role server|client" ;;
esac

install_settings "${REPO_DIR}/config/trigger.env" "${TETC}/trigger.env"
# shellcheck disable=SC1091
source "${TETC}/trigger.env"
ADDRESS="${TRIGGER_ADDRESS:-$(hostname -I | awk '{print $1}')}"

apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq openssl curl openssh-server webhook >/dev/null

# Account, trigger file folder, path unit
id "${TRIGGER_USER}" &>/dev/null \
  || useradd --system --home-dir /var/lib/vhk-trigger --shell /bin/sh --user-group "${TRIGGER_USER}"
passwd -l "${TRIGGER_USER}" >/dev/null 2>&1 || true
install -d -o "${TRIGGER_USER}" -g "${TRIGGER_USER}" -m 755 /var/lib/vhk-trigger
install -m 755 "${T}/bin/vhk-trigger-request" /usr/local/bin/
sed "s|@SERVICE@|${SERVICE}|g" "${T}/systemd/vhk-trigger.path.in" >/etc/systemd/system/vhk-trigger.path

# SSH trigger: every login only runs vhk-trigger-request
install -d -m 755 /etc/ssh/vhk-trigger
[[ -f /etc/ssh/vhk-trigger/${TRIGGER_USER} ]] || install -m 644 /dev/null "/etc/ssh/vhk-trigger/${TRIGGER_USER}"
cat >/etc/ssh/sshd_config.d/vhk-trigger.conf <<EOF
# Managed by vhk-media-rclone (trigger/setup-trigger.sh)
Match User ${TRIGGER_USER}
    AuthorizedKeysFile /etc/ssh/vhk-trigger/%u
    ForceCommand /usr/local/bin/vhk-trigger-request ssh
    PasswordAuthentication no
    KbdInteractiveAuthentication no
    PermitTTY no
    AllowTcpForwarding no
    AllowAgentForwarding no
    AllowStreamLocalForwarding no
    X11Forwarding no
    PermitTunnel no
EOF
reload_sshd

# Webhook: token, self-signed certificate, hooks file, service
install -d -o root -g "${TRIGGER_USER}" -m 750 "${TETC}/tls"
[[ -f ${TETC}/token ]] || ( umask 077; openssl rand -hex 32 >"${TETC}/token" )
TOKEN="$(cat "${TETC}/token")"
if [[ ! -f ${TETC}/tls/cert.pem ]]; then
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 \
    -subj "/CN=$(hostname -s)" -addext "subjectAltName=IP:${ADDRESS},DNS:$(hostname -s)" \
    -keyout "${TETC}/tls/key.pem" -out "${TETC}/tls/cert.pem" 2>/dev/null
fi
chown root:"${TRIGGER_USER}" "${TETC}"/tls/*.pem
chmod 640 "${TETC}/tls/key.pem"
PIN="$(openssl x509 -in "${TETC}/tls/cert.pem" -pubkey -noout \
      | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | base64)"

sed -e "s|@TOKEN@|${TOKEN}|g" -e "s|@ALLOWED_NETWORK@|${ALLOWED_NETWORK}|g" \
  "${T}/hooks.json.in" >"${TETC}/hooks.json"
chown root:"${TRIGGER_USER}" "${TETC}/hooks.json"
chmod 640 "${TETC}/hooks.json"
sed -e "s|@TRIGGER_USER@|${TRIGGER_USER}|g" -e "s|@WEBHOOK_BIN@|$(command -v webhook)|g" \
    -e "s|@WEBHOOK_PORT@|${WEBHOOK_PORT}|g" \
  "${T}/systemd/vhk-webhook.service.in" >/etc/systemd/system/vhk-webhook.service

# Values for show-trigger.sh and install-client.sh (root only)
( umask 077
  printf 'TRIGGER_URL="https://%s:%s/hooks/vhk-sync"\nTRIGGER_TOKEN="%s"\nTRIGGER_PIN="%s"\n' \
    "${ADDRESS}" "${WEBHOOK_PORT}" "${TOKEN}" "${PIN}" >"${TETC}/info.env" )

systemctl daemon-reload
systemctl enable --now vhk-trigger.path
systemctl enable vhk-webhook.service
systemctl restart vhk-webhook.service
ufw_allow "${WEBHOOK_PORT}" "${ALLOWED_NETWORK}"
ufw_allow 22 "${ALLOWED_NETWORK}"
ok "Remote trigger ready (starts ${SERVICE})"

"${T}/show-trigger.sh"
