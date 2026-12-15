#!/usr/bin/env bash
# 06-setup-distribution.sh   (SERVER)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Lets client servers pull the local copy with rsync over SSH, read-only:
#   - account vhk-mirror (no password, no shell, no forwarding)
#   - every client key forced to "rrsync -ro <folder>" and limited to the
#     allowed network (10.15.2.0/24)
#   - read access to the folder with ACLs (also for files synced later)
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
if command -v apt-get >/dev/null; then
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq openssh-server rsync acl >/dev/null
fi
RRSYNC="$(command -v rrsync || true)"
if [[ -z ${RRSYNC} && -f /usr/share/doc/rsync/scripts/rrsync.gz ]]; then
  zcat /usr/share/doc/rsync/scripts/rrsync.gz >/usr/local/bin/rrsync
  chmod 755 /usr/local/bin/rrsync
  RRSYNC=/usr/local/bin/rrsync
fi
[[ -n ${RRSYNC} ]] || die "rrsync not found. Install rsync 3.2.4 or newer."
printf 'RRSYNC="%s"\n' "${RRSYNC}" >"${ETC_DIR}/distribution.paths"

# Account (locked; a shell is needed to run the forced command)
id "${MIRROR_USER}" &>/dev/null || useradd --create-home --shell /bin/sh --user-group "${MIRROR_USER}"
passwd -l "${MIRROR_USER}" >/dev/null
install -d -m 755 "$(dirname "${KEYS_FILE}")"
[[ -f ${KEYS_FILE} ]] || install -m 644 /dev/null "${KEYS_FILE}"

# Read access with ACLs: traverse the parents, read the folder (now and later)
d="${EXPORT_PATH}"
while d="$(dirname "${d}")"; [[ ${d} != "/" ]]; do
  setfacl -m "u:${MIRROR_USER}:--x" "${d}"
done
setfacl -R -m "u:${MIRROR_USER}:rX" "${EXPORT_PATH}"
setfacl -R -d -m "u:${MIRROR_USER}:rX" "${EXPORT_PATH}"
runuser -u "${MIRROR_USER}" -- ls "${EXPORT_PATH}" >/dev/null || die "${MIRROR_USER} cannot read ${EXPORT_PATH}"
ok "${MIRROR_USER} can read ${EXPORT_PATH}"

# sshd restrictions
cat >/etc/ssh/sshd_config.d/vhk-mirror.conf <<EOF
# Managed by vhk-media-rclone (scripts/06-setup-distribution.sh)
Match User ${MIRROR_USER}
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

ok "Client access ready: rsync, read-only, from ${ALLOWED_NETWORK}"
echo "  Server host key fingerprint (clients confirm this):"
echo "    $(ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub)"
