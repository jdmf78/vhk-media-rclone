#!/usr/bin/env bash
# install-client.sh   (CLIENT: pulls from the vhk-media-rclone server)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# For client servers. Pulls the data from the vhk-media-rclone server on the
# local network, read-only, with rsync or rclone over SSH. Never contacts
# SharePoint and never needs the client secret.
#
#   1. settings to /etc/vhk-media-client/client.env
#   2. local user (vhk), UTF-8 locale, data folder
#   3. packages (rsync/ssh, rclone if METHOD=rclone)
#   4. SSH key for this client + pinned server host key
#   5. shows the command to run ON THE SERVER to allow this client
#   6. connection test, initial pull (full / dry run / skip)
#   7. systemd service + timer
#   8. remote trigger: SSH + HTTPS webhook to force a pull, and cascade
#      from the server after each sync
#
# Usage:
#   ./install-client.sh [--host <server-ip>] [--method rsync|rclone]
#   (default server: 10.15.2.30, fallback host name vhk-media-rclone)
#                       [--sync=full|dry-run|skip]
#   ./install-client.sh --service-only   (re-apply settings/units)
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root

CLIENT_DIR="${REPO_DIR}/client"
CETC_DIR="/etc/vhk-media-client"
CETC="${CETC_DIR}/client.env"

opt_host=""; opt_method=""; SYNC_MODE=""; SERVICE_ONLY=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --host)   opt_host="$2"; shift 2 ;;
    --method) opt_method="$2"; shift 2 ;;
    --sync=full|--sync=dry-run|--sync=skip) SYNC_MODE="${1#--sync=}"; shift ;;
    --service-only) SERVICE_ONLY=1; shift ;;
    -h|--help) sed -n '2,21p' "$0"; exit 0 ;;
    *) die "Unknown option $1" ;;
  esac
done

# 1. Settings
install -d -m 755 "${CETC_DIR}"
if [[ ! -f ${CETC} ]]; then
  install -m 644 "${CLIENT_DIR}/client-settings.env" "${CETC}"
  ok "Settings installed to ${CETC}"
fi
ensure_setting "${CETC}" "${CLIENT_DIR}/client-settings.env" SERVER_HOST_FALLBACK
[[ -n ${opt_host} ]]   && sed -i "s|^SERVER_HOST=.*|SERVER_HOST=\"${opt_host}\"|" "${CETC}"
[[ -n ${opt_method} ]] && sed -i "s|^METHOD=.*|METHOD=\"${opt_method}\"|" "${CETC}"
# shellcheck disable=SC1090
source "${CETC}"
[[ ${METHOD} == rsync || ${METHOD} == rclone ]] || die "METHOD must be rsync or rclone"
check_repo_location
if [[ -z ${SERVER_USER:-} ]]; then
  if [[ ${METHOD} == rclone ]]; then SERVER_USER="vhk-mirror-sftp"; else SERVER_USER="vhk-mirror"; fi
fi
RCLONE_CONFIG_DIR="$(dirname "${RCLONE_CONFIG}")"

install_units() {
  log "Installing /usr/local/bin/vhk-client-sync.sh and systemd units"
  install -m 755 "${CLIENT_DIR}/bin/vhk-client-sync.sh" /usr/local/bin/vhk-client-sync.sh
  local u
  for u in vhk-client-sync.service vhk-client-sync.timer; do
    sed -e "s|@SYNC_USER@|${SYNC_USER}|g" \
        -e "s|@SYNC_GROUP@|${SYNC_GROUP}|g" \
        -e "s|@DEST_ROOT@|${DEST_ROOT}|g" \
        -e "s|@RCLONE_CONFIG_DIR@|${RCLONE_CONFIG_DIR}|g" \
        -e "s|@SETTINGS_FILE@|${CETC}|g" \
        -e "s|@SCHEDULE@|${SCHEDULE}|g" \
        "${CLIENT_DIR}/systemd/${u}.in" >"/etc/systemd/system/${u}"
    chmod 644 "/etc/systemd/system/${u}"
  done
  install -d -o "${SYNC_USER}" -g "${SYNC_GROUP}" -m 700 "${RCLONE_CONFIG_DIR}"
  systemctl daemon-reload
  systemctl enable --now vhk-client-sync.timer
  ok "Timer enabled (${SCHEDULE})"
  systemctl list-timers vhk-client-sync.timer --no-pager || true
}

if [[ ${SERVICE_ONLY} -eq 1 ]]; then
  install_units
  exit 0
fi


# 2. User
if id "${SYNC_USER}" &>/dev/null; then
  ok "User ${SYNC_USER} exists"
else
  useradd --create-home --shell /bin/bash --user-group "${SYNC_USER}"
  ok "User ${SYNC_USER} created (no password, it only owns the data and runs the service)"
fi
getent group systemd-journal >/dev/null && usermod -aG systemd-journal "${SYNC_USER}"
HOME_DIR="$(getent passwd "${SYNC_USER}" | cut -d: -f6)"
if ! grep -q 'vhk-media-rclone locale' "${HOME_DIR}/.bashrc" 2>/dev/null; then
  printf '\n# vhk-media-rclone locale (UTF-8 for Danish characters)\nexport LANG=C.UTF-8\nexport LC_ALL=C.UTF-8\n' \
    >>"${HOME_DIR}/.bashrc"
  chown "${SYNC_USER}:${SYNC_GROUP}" "${HOME_DIR}/.bashrc"
fi
install -d -o "${SYNC_USER}" -g "${SYNC_GROUP}" -m 750 "${DEST_ROOT}" "${DEST}"
ok "Data folder ready: ${DEST}"

# 3. Packages
if command -v apt-get >/dev/null; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq rsync openssh-client util-linux curl unzip ca-certificates >/dev/null
elif command -v dnf >/dev/null; then
  dnf install -y -q rsync openssh-clients util-linux curl unzip
fi
if [[ ${METHOD} == rclone ]]; then
  "${REPO_DIR}/scripts/02-install-rclone.sh"
fi
ok "Packages installed"

# 4. SSH key + pinned host key
install -d -o "${SYNC_USER}" -g "${SYNC_GROUP}" -m 700 "$(dirname "${SSH_KEY}")"
if [[ ! -f ${SSH_KEY} ]]; then
  as_sync_user ssh-keygen -q -t ed25519 -N "" -C "vhk-client:${CLIENT_NAME}" -f "${SSH_KEY}"
  ok "SSH key created: ${SSH_KEY}"
fi

if [[ ! -s ${KNOWN_HOSTS} ]]; then
  scan=""
  for h in "${SERVER_HOST}" "${SERVER_HOST_FALLBACK:-}"; do
    [[ -n ${h} ]] || continue
    log "Fetching host key of ${h}:${SERVER_PORT}"
    scan="$(ssh-keyscan -T 10 -p "${SERVER_PORT}" -t ed25519 "${h}" 2>/dev/null || true)"
    [[ -n ${scan} ]] && break
  done
  [[ -n ${scan} ]] || die "Server not reachable on ${SERVER_HOST} or ${SERVER_HOST_FALLBACK:-} (port ${SERVER_PORT})"
  echo "  Server host key fingerprint: $(ssh-keygen -lf - <<<"${scan}")"
  echo "  Compare with the fingerprint printed by the server installation."
  confirm "Does the fingerprint match?" || die "Host key not confirmed. Nothing pinned."
  # One pinned key, valid for both the IP and the host name
  names="${SERVER_HOST}"
  [[ -n ${SERVER_HOST_FALLBACK:-} ]] && names="${names},${SERVER_HOST_FALLBACK}"
  [[ ${SERVER_PORT} != 22 ]] && names="[${SERVER_HOST}]:${SERVER_PORT}${SERVER_HOST_FALLBACK:+,[${SERVER_HOST_FALLBACK}]:${SERVER_PORT}}"
  printf '%s %s\n' "${names}" "$(awk '{print $2, $3}' <<<"${scan}")" >"${KNOWN_HOSTS}"
  chown "${SYNC_USER}:${SYNC_GROUP}" "${KNOWN_HOSTS}"
  chmod 644 "${KNOWN_HOSTS}"
  ok "Host key pinned in ${KNOWN_HOSTS}"
fi

# rclone remote (sftp, read-only on the server side)
if [[ ${METHOD} == rclone ]]; then
  install -d -o "${SYNC_USER}" -g "${SYNC_GROUP}" -m 700 "${RCLONE_CONFIG_DIR}"
  tmp="$(mktemp)"; chmod 600 "${tmp}"
  if [[ -f ${RCLONE_CONFIG} ]]; then
    awk -v sec="[${RCLONE_REMOTE}]" '/^\[.*\]$/ { skip = ($0 == sec) } !skip { print }' \
      "${RCLONE_CONFIG}" >"${tmp}"
  fi
  {
    [[ -s ${tmp} ]] && echo
    echo "[${RCLONE_REMOTE}]"
    echo "type = sftp"
    echo "host = ${SERVER_HOST}"
    echo "port = ${SERVER_PORT}"
    echo "user = ${SERVER_USER}"
    echo "key_file = ${SSH_KEY}"
    echo "known_hosts_file = ${KNOWN_HOSTS}"
    echo "shell_type = none"
    echo "disable_hashcheck = true"
  } >>"${tmp}"
  install -o "${SYNC_USER}" -g "${SYNC_GROUP}" -m 600 "${tmp}" "${RCLONE_CONFIG}"
  rm -f "${tmp}"
  ok "rclone remote [${RCLONE_REMOTE}] written to ${RCLONE_CONFIG}"
fi

# Remote trigger on this client (SSH + webhook). The webhook values go into
# the server command below, so the server can trigger this client (cascade).
log "Remote trigger (SSH + webhook)"
"${REPO_DIR}/trigger/setup-trigger.sh" --role client >/dev/null
ok "Remote trigger ready (details: ./trigger/show-trigger.sh)"
cascade_args=""
if [[ -f /etc/vhk-trigger/info.env ]]; then
  # shellcheck disable=SC1091
  source /etc/vhk-trigger/info.env
  cascade_args=" \\
      --trigger-url ${TRIGGER_URL} \\
      --trigger-token ${TRIGGER_TOKEN} \\
      --trigger-pin ${TRIGGER_PIN}"
fi

# 5. Authorise on the server
PUB="$(cat "${SSH_KEY}.pub")"
cat <<EOF

  ------------------------------------------------------------------
  Run this ON THE SERVER (${SERVER_HOST}) as root to allow this client:

  cd /opt/vhk-media-rclone
  ./scripts/07-add-client.sh ${CLIENT_NAME} ${METHOD} '${PUB}'${cascade_args}

  Access is limited to the server's ALLOWED_NETWORK (default 10.15.2.0/24).
  The --trigger-* values let the server trigger this client after each sync.
  ------------------------------------------------------------------

EOF
read -r -p "Press Enter when the client has been added on the server..." _

# 6. Test + initial pull
CLIENT_SETTINGS_ENV="VHK_CLIENT_SETTINGS=${CETC}"
install -m 755 "${CLIENT_DIR}/bin/vhk-client-sync.sh" /usr/local/bin/vhk-client-sync.sh
log "Testing connection"
if [[ ${METHOD} == rsync ]]; then
  as_sync_user rsync --list-only \
    -e "ssh -i ${SSH_KEY} -p ${SERVER_PORT} -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=${KNOWN_HOSTS}" \
    "${SERVER_USER}@${SERVER_HOST}:./" | head -n 10 \
    || die "Connection failed. Check that 07-add-client.sh was run on the server."
else
  as_sync_user rclone --config "${RCLONE_CONFIG}" lsd "${RCLONE_REMOTE}:" \
    || die "Connection failed. Check that 07-add-client.sh was run on the server."
fi
ok "Connection works"

if [[ -z ${SYNC_MODE} ]]; then
  echo
  echo "  f) full first pull now (best inside tmux/screen)"
  echo "  d) dry run only"
  echo "  s) skip (the timer does the first pull)"
  read -r -p "Choose [f/d/s]: " choice
  case "${choice}" in f|F) SYNC_MODE=full ;; d|D) SYNC_MODE=dry-run ;; *) SYNC_MODE=skip ;; esac
fi
case "${SYNC_MODE}" in
  full)    as_sync_user env "${CLIENT_SETTINGS_ENV}" /usr/local/bin/vhk-client-sync.sh --progress ;;
  dry-run) as_sync_user env "${CLIENT_SETTINGS_ENV}" /usr/local/bin/vhk-client-sync.sh --dry-run ;;
  skip)    log "Initial pull skipped" ;;
esac

# 7. Service
install_units

echo
ok "Client installation complete"
cat <<EOF

  Pulls from  ${SERVER_USER}@${SERVER_HOST} (${METHOD}, read-only)
  Into        ${DEST}
  Schedule    ${SCHEDULE}

  As root:
    systemctl list-timers vhk-client-sync.timer
    journalctl -u vhk-client-sync.service -f
    /usr/local/bin/vhk-client-sync.sh --dry-run
    ${REPO_DIR}/trigger/show-trigger.sh   # how to trigger remotely

EOF
