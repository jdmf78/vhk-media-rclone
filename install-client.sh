#!/usr/bin/env bash
# install-client.sh   (CLIENT: pulls from the vhk-media-rclone server)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# For client servers. Pulls the data from the server (10.15.2.30, fallback
# host name vhk-media-rclone) with rsync over SSH, read-only. Never contacts
# SharePoint and never needs the client secret.
#
#   1. settings to /etc/vhk-media-client/client.env
#   2. user vhk and data folder
#   3. rsync, SSH key, pinned server host key (you confirm the fingerprint)
#   4. remote trigger (SSH + webhook) on this client
#   5. prints the command to run ON THE SERVER, waits for you
#   6. connection test, first pull, hourly service
#
# Usage:
#   ./install-client.sh [--host <server-ip>]
#   ./install-client.sh --service-only      (re-apply settings to the service)
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root

CETC="/etc/vhk-media-client/client.env"
opt_host=""; SERVICE_ONLY=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) opt_host="$2"; shift 2 ;;
    --service-only) SERVICE_ONLY=1; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) die "Unknown option $1" ;;
  esac
done

# 1. Settings
install_settings "${REPO_DIR}/client/client-settings.env" "${CETC}"
[[ -n ${opt_host} ]] && sed -i "s|^SERVER_HOST=.*|SERVER_HOST=\"${opt_host}\"|" "${CETC}"
# shellcheck disable=SC1090
source "${CETC}"
check_repo_location

install_service() {
  install -m 755 "${REPO_DIR}/client/bin/vhk-client-sync.sh" /usr/local/bin/vhk-client-sync.sh
  for u in vhk-client-sync.service vhk-client-sync.timer; do
    sed -e "s|@SYNC_USER@|${SYNC_USER}|g" -e "s|@SYNC_GROUP@|${SYNC_GROUP}|g" \
        -e "s|@DEST_ROOT@|${DEST_ROOT}|g" -e "s|@SETTINGS_FILE@|${CETC}|g" \
        -e "s|@SCHEDULE@|${SCHEDULE}|g" \
        "${REPO_DIR}/client/systemd/${u}.in" >"/etc/systemd/system/${u}"
  done
  systemctl daemon-reload
  systemctl enable --now vhk-client-sync.timer
  ok "Hourly pull enabled (${SCHEDULE})"
}
if [[ ${SERVICE_ONLY} -eq 1 ]]; then install_service; exit 0; fi

# 2. User and data folder
if ! id "${SYNC_USER}" &>/dev/null; then
  useradd --create-home --shell /bin/bash --user-group "${SYNC_USER}"
  ok "User ${SYNC_USER} created (no password)"
fi
HOME_DIR="$(getent passwd "${SYNC_USER}" | cut -d: -f6)"
grep -q 'LANG=C.UTF-8' "${HOME_DIR}/.bashrc" 2>/dev/null \
  || printf '\nexport LANG=C.UTF-8 LC_ALL=C.UTF-8\n' >>"${HOME_DIR}/.bashrc"
install -d -o "${SYNC_USER}" -g "${SYNC_GROUP}" -m 750 "${DEST_ROOT}" "${DEST}"

# 3. rsync, SSH key, pinned host key
if command -v apt-get >/dev/null; then
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq rsync openssh-client >/dev/null
fi
install -d -o "${SYNC_USER}" -g "${SYNC_GROUP}" -m 700 "$(dirname "${SSH_KEY}")"
[[ -f ${SSH_KEY} ]] || as_sync_user ssh-keygen -q -t ed25519 -N "" -C "vhk-client:${CLIENT_NAME}" -f "${SSH_KEY}"

if [[ ! -s ${KNOWN_HOSTS} ]]; then
  scan=""
  for h in "${SERVER_HOST}" ${SERVER_HOST_FALLBACK:+"${SERVER_HOST_FALLBACK}"}; do
    scan="$(ssh-keyscan -T 10 -p "${SERVER_PORT}" -t ed25519 "${h}" 2>/dev/null || true)"
    [[ -n ${scan} ]] && break
  done
  [[ -n ${scan} ]] || die "Server not reachable (${SERVER_HOST}, ${SERVER_HOST_FALLBACK:-})"
  echo "  Server fingerprint: $(ssh-keygen -lf - <<<"${scan}")"
  confirm "Does it match the fingerprint shown by the server installation?" || die "Not confirmed"
  # One pinned key for both the IP and the host name
  names="${SERVER_HOST}${SERVER_HOST_FALLBACK:+,${SERVER_HOST_FALLBACK}}"
  [[ ${SERVER_PORT} == 22 ]] || names="[${SERVER_HOST}]:${SERVER_PORT}"
  printf '%s %s\n' "${names}" "$(awk '{print $2, $3}' <<<"${scan}")" >"${KNOWN_HOSTS}"
  chown "${SYNC_USER}:${SYNC_GROUP}" "${KNOWN_HOSTS}"
  ok "Server host key pinned"
fi

# 4. Remote trigger on this client
"${REPO_DIR}/trigger/setup-trigger.sh" --role client >/dev/null
ok "Remote trigger ready (./trigger/show-trigger.sh)"
cascade=""
if [[ -f /etc/vhk-trigger/info.env ]]; then
  # shellcheck disable=SC1091
  source /etc/vhk-trigger/info.env
  cascade=" \\
      --trigger-url ${TRIGGER_URL} \\
      --trigger-token ${TRIGGER_TOKEN} \\
      --trigger-pin ${TRIGGER_PIN}"
fi

# 5. Authorise on the server
cat <<EOF

  ------------------------------------------------------------------
  Run this ON THE SERVER as root:

  cd /opt/vhk-media-rclone
  ./scripts/07-add-client.sh ${CLIENT_NAME} '$(cat "${SSH_KEY}.pub")'${cascade}
  ------------------------------------------------------------------

EOF
read -r -p "Press Enter when done on the server..." _

# 6. Test, first pull, service
install -m 755 "${REPO_DIR}/client/bin/vhk-client-sync.sh" /usr/local/bin/vhk-client-sync.sh
/usr/local/bin/vhk-client-sync.sh --dry-run >/dev/null \
  || die "Cannot pull from the server. Was 07-add-client.sh run there?"
ok "Connection works"
if confirm "Run the first full pull now? (otherwise the timer does it)"; then
  /usr/local/bin/vhk-client-sync.sh --progress
fi
install_service

ok "Client ready: pulls ${SERVER_HOST} -> ${DEST}"
