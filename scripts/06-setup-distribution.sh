#!/usr/bin/env bash
# 06-setup-distribution.sh   (SERVER)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Lets client servers pull the data with rsync over SSH as user vhk:
#   - client keys in a root-owned file, each forced to "rrsync -ro <folder>"
#     (read-only, confined to the folder) and limited to 10.15.2.0/24
#   - SSH as vhk: keys only, no password, no shell, no forwarding
# Clients are then added with 07-add-client.sh.
#
# Usage: ./scripts/06-setup-distribution.sh
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root
load_settings

install_settings "${REPO_DIR}/config/distribution.env" "${ETC_DIR}/distribution.env"
# shellcheck disable=SC1091
source "${ETC_DIR}/distribution.env"
[[ -d ${EXPORT_PATH} ]] || die "Folder does not exist yet: ${EXPORT_PATH}"

# Packages and rrsync (restricted rsync, shipped with rsync)
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq openssh-server rsync >/dev/null
RRSYNC="$(command -v rrsync || true)"
if [[ -z ${RRSYNC} && -f /usr/share/doc/rsync/scripts/rrsync.gz ]]; then
  zcat /usr/share/doc/rsync/scripts/rrsync.gz >/usr/local/bin/rrsync
  chmod 755 /usr/local/bin/rrsync
  RRSYNC=/usr/local/bin/rrsync
fi
[[ -n ${RRSYNC} ]] || die "rrsync not found. Install rsync 3.2.4 or newer."
printf 'RRSYNC="%s"\n' "${RRSYNC}" >"${ETC_DIR}/distribution.paths"

# Root-owned key file for vhk (vhk cannot add keys itself)
install -d -m 755 "$(dirname "${KEYS_FILE}")"
[[ -f ${KEYS_FILE} ]] || install -m 644 /dev/null "${KEYS_FILE}"

# Remove the old separate account from earlier versions
rm -f /etc/ssh/sshd_config.d/vhk-mirror.conf
id vhk-mirror &>/dev/null && userdel -r vhk-mirror 2>/dev/null || true

cat >/etc/ssh/sshd_config.d/vhk-clients.conf <<EOF
# Managed by vhk-media-rclone (scripts/06-setup-distribution.sh)
# vhk only accepts client keys, each forced to rrsync -ro (see ${KEYS_FILE})
Match User ${SYNC_USER}
    AuthorizedKeysFile ${KEYS_FILE}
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
ufw_allow 22 "${ALLOWED_NETWORK}"

ok "Client access ready: rsync as ${SYNC_USER}, read-only, from ${ALLOWED_NETWORK}"
echo "  Server host key fingerprint (clients confirm this):"
echo "    $(ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub)"
