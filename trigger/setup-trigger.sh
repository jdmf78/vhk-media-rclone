#!/usr/bin/env bash
# trigger/setup-trigger.sh   (SERVER and CLIENT)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Remote "sync now" for this machine. Called by install-server.sh and
# install-client.sh; can also be run on its own.
#
#   - account vhk-trigger (no password, no shell login)
#   - systemd path unit: touching /var/lib/vhk-trigger/request starts the
#     local sync (server: vhk-sync, client: vhk-client-sync)
#   - SSH trigger:  ssh -i <key> vhk-trigger@<host>   (keys: trigger/manage-keys.sh)
#   - HTTPS webhook: POST https://<host>:9443/hooks/vhk-sync, header X-Token
#     (self-signed certificate, random token)
#
# Usage: ./trigger/setup-trigger.sh [--role server|client]
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root

TETC="/etc/vhk-trigger"
TRIG_DIR="${REPO_DIR}/trigger"

role=""
[[ ${1:-} == "--role" ]] && role="${2:-}"
if [[ -z ${role} ]]; then
  if   [[ -f /etc/vhk-media-rclone/settings.env ]]; then role=server
  elif [[ -f /etc/vhk-media-client/client.env ]];    then role=client
  else die "Cannot tell if this is the server or a client. Run the installer first, or pass --role."
  fi
fi
case "${role}" in
  server) SERVICE="vhk-sync.service" ;;
  client) SERVICE="vhk-client-sync.service" ;;
  *) die "--role must be server or client" ;;
esac
log "Setting up remote trigger (${role}: starts ${SERVICE})"

# 1. Settings
install -d -m 755 "${TETC}"
[[ -f ${TETC}/trigger.env ]] || install -m 644 "${REPO_DIR}/config/trigger.env" "${TETC}/trigger.env"
ensure_setting "${TETC}/trigger.env" "${REPO_DIR}/config/trigger.env" ALLOWED_NETWORK
# shellcheck disable=SC1091
source "${TETC}/trigger.env"
ADDRESS="${TRIGGER_ADDRESS:-}"
[[ -n ${ADDRESS} ]] || ADDRESS="$(hostname -I 2>/dev/null | awk '{print $1}')"
[[ -n ${ADDRESS} ]] || ADDRESS="$(hostname -f 2>/dev/null || hostname)"

# 2. Packages
if command -v apt-get >/dev/null; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  pkgs=(openssl curl)
  [[ ${SSH_TRIGGER} == yes ]] && pkgs+=(openssh-server)
  [[ ${WEBHOOK} == yes ]] && pkgs+=(webhook)
  apt-get install -y -qq "${pkgs[@]}" >/dev/null
fi

# 3. Account and trigger folder
if ! id "${TRIGGER_USER}" &>/dev/null; then
  useradd --system --home-dir /var/lib/vhk-trigger --shell /bin/sh --user-group "${TRIGGER_USER}"
  ok "User ${TRIGGER_USER} created"
fi
passwd -l "${TRIGGER_USER}" >/dev/null 2>&1 || true
install -d -o "${TRIGGER_USER}" -g "${TRIGGER_USER}" -m 755 /var/lib/vhk-trigger
install -m 755 "${TRIG_DIR}/bin/vhk-trigger-request" /usr/local/bin/vhk-trigger-request

# 4. Path unit
sed -e "s|@SERVICE@|${SERVICE}|g" "${TRIG_DIR}/systemd/vhk-trigger.path.in" \
  >/etc/systemd/system/vhk-trigger.path
chmod 644 /etc/systemd/system/vhk-trigger.path
systemctl daemon-reload
systemctl enable --now vhk-trigger.path
ok "Trigger path unit active (starts ${SERVICE})"

# 5. SSH trigger
if [[ ${SSH_TRIGGER} == yes ]]; then
  install -d -o root -g root -m 755 /etc/ssh/vhk-trigger
  [[ -f /etc/ssh/vhk-trigger/${TRIGGER_USER} ]] || \
    install -o root -g root -m 644 /dev/null "/etc/ssh/vhk-trigger/${TRIGGER_USER}"
  install -d -m 755 /etc/ssh/sshd_config.d
  cat >/etc/ssh/sshd_config.d/vhk-trigger.conf <<EOF
# Managed by vhk-media-rclone (trigger/setup-trigger.sh)
Match User ${TRIGGER_USER}
    AuthorizedKeysFile /etc/ssh/vhk-trigger/%u
    ForceCommand /usr/local/bin/vhk-trigger-request ssh
    PasswordAuthentication no
    KbdInteractiveAuthentication no
    PubkeyAuthentication yes
    PermitTTY no
    AllowTcpForwarding no
    AllowAgentForwarding no
    AllowStreamLocalForwarding no
    X11Forwarding no
    PermitTunnel no
EOF
  chmod 644 /etc/ssh/sshd_config.d/vhk-trigger.conf
  sshd -t || die "sshd config test failed (/etc/ssh/sshd_config.d/vhk-trigger.conf)"
  systemctl enable --now ssh 2>/dev/null || systemctl enable --now sshd 2>/dev/null || true
  systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null \
    || warn "Could not reload sshd. Reload it manually."
  ok "SSH trigger ready (add keys with ./trigger/manage-keys.sh --add)"
fi

# 6. Webhook
if [[ ${WEBHOOK} == yes ]]; then
  WEBHOOK_BIN="$(command -v webhook || true)"
  [[ -n ${WEBHOOK_BIN} ]] || die "webhook binary not found (apt-get install webhook)"
  install -d -o root -g "${TRIGGER_USER}" -m 750 "${TETC}/tls"

  if [[ ! -f ${TETC}/token ]]; then
    ( umask 077; openssl rand -hex 32 >"${TETC}/token" )
    ok "Webhook token generated"
  fi
  TOKEN="$(cat "${TETC}/token")"

  if [[ ! -f ${TETC}/tls/cert.pem ]]; then
    san="DNS:$(hostname -s),DNS:$(hostname -f 2>/dev/null || hostname)"
    [[ ${ADDRESS} =~ ^[0-9.]+$ ]] && san="${san},IP:${ADDRESS}" || san="${san},DNS:${ADDRESS}"
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 \
      -subj "/CN=$(hostname -s) vhk-trigger" -addext "subjectAltName=${san}" \
      -keyout "${TETC}/tls/key.pem" -out "${TETC}/tls/cert.pem" 2>/dev/null
    ok "Self-signed certificate created (10 years)"
  fi
  chown root:"${TRIGGER_USER}" "${TETC}/tls/key.pem" "${TETC}/tls/cert.pem"
  chmod 640 "${TETC}/tls/key.pem"; chmod 644 "${TETC}/tls/cert.pem"
  PIN="$(openssl x509 -in "${TETC}/tls/cert.pem" -pubkey -noout \
        | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | base64)"

  sed -e "s|@TOKEN@|${TOKEN}|g" -e "s|@ALLOWED_NETWORK@|${ALLOWED_NETWORK:-0.0.0.0/0}|g" \
    "${TRIG_DIR}/hooks.json.in" >"${TETC}/hooks.json"
  chown root:"${TRIGGER_USER}" "${TETC}/hooks.json"; chmod 640 "${TETC}/hooks.json"

  sed -e "s|@TRIGGER_USER@|${TRIGGER_USER}|g" \
      -e "s|@WEBHOOK_BIN@|${WEBHOOK_BIN}|g" \
      -e "s|@WEBHOOK_BIND@|${WEBHOOK_BIND}|g" \
      -e "s|@WEBHOOK_PORT@|${WEBHOOK_PORT}|g" \
      "${TRIG_DIR}/systemd/vhk-webhook.service.in" >/etc/systemd/system/vhk-webhook.service
  chmod 644 /etc/systemd/system/vhk-webhook.service
  systemctl daemon-reload
  systemctl enable vhk-webhook.service
  systemctl restart vhk-webhook.service
  ok "Webhook listening on https://${ADDRESS}:${WEBHOOK_PORT}/hooks/vhk-sync (from ${ALLOWED_NETWORK:-anywhere})"
  if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
    ufw allow from "${ALLOWED_NETWORK}" to any port "${WEBHOOK_PORT}" proto tcp >/dev/null
    [[ ${SSH_TRIGGER} == yes ]] && ufw allow from "${ALLOWED_NETWORK}" to any port 22 proto tcp >/dev/null
    ok "Firewall: ports ${WEBHOOK_PORT}/22 allowed from ${ALLOWED_NETWORK}"
  fi

  # Values for install-client.sh / show-trigger.sh (root only)
  ( umask 077
    cat >"${TETC}/info.env" <<EOF
TRIGGER_ROLE="${role}"
TRIGGER_URL="https://${ADDRESS}:${WEBHOOK_PORT}/hooks/vhk-sync"
TRIGGER_TOKEN="${TOKEN}"
TRIGGER_PIN="${PIN}"
EOF
  )
fi

"${TRIG_DIR}/show-trigger.sh"
