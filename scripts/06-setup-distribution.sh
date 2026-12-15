#!/usr/bin/env bash
# 06-setup-distribution.sh   (SERVER)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Let client servers pull the local replica read-only over SSH.
#
#   rsync clients  -> account MIRROR_USER, every key forced to
#                     "rrsync -ro EXPORT_PATH" (read-only, confined to folder)
#   rclone clients -> account SFTP_USER, chrooted to CHROOT_DIR, internal-sftp
#                     in read-only mode, sees only a read-only bind mount of
#                     EXPORT_PATH at CHROOT_DIR/General
#
# Both accounts: no password, no terminal, no forwarding, keys managed by
# root in KEYS_DIR. Clients are added with 07-add-client.sh.
#
# Usage: ./scripts/06-setup-distribution.sh
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root
load_settings

REPO_DIST="${REPO_DIR}/config/distribution.env"
ETC_DIST="${ETC_DIR}/distribution.env"

install -d -m 755 "${ETC_DIR}"
if [[ ! -f ${ETC_DIST} ]]; then
  install -m 644 "${REPO_DIST}" "${ETC_DIST}"
  ok "Installed ${ETC_DIST}"
elif ! cmp -s "${REPO_DIST}" "${ETC_DIST}"; then
  if confirm "${ETC_DIST} differs from the repository copy. Overwrite it?"; then
    cp -a "${ETC_DIST}" "${ETC_DIST}.bak.$(date +%Y%m%d%H%M%S)"
    install -m 644 "${REPO_DIST}" "${ETC_DIST}"
  fi
fi
ensure_setting "${ETC_DIST}" "${REPO_DIST}" ALLOWED_NETWORK
# shellcheck disable=SC1090
source "${ETC_DIST}"

# 1. Packages
if command -v apt-get >/dev/null; then
  log "Installing openssh-server, rsync, acl"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq openssh-server rsync acl >/dev/null
elif command -v dnf >/dev/null; then
  dnf install -y -q openssh-server rsync acl
fi

# 2. rrsync (restricted rsync wrapper shipped with rsync)
RRSYNC=""
for p in /usr/bin/rrsync /usr/local/bin/rrsync; do
  [[ -x ${p} ]] && RRSYNC="${p}" && break
done
if [[ -z ${RRSYNC} ]]; then
  for p in /usr/share/doc/rsync/scripts/rrsync /usr/share/doc/rsync/scripts/rrsync.gz \
           /usr/share/rsync/scripts/rrsync; do
    if [[ -f ${p} ]]; then
      if [[ ${p} == *.gz ]]; then zcat "${p}" >/usr/local/bin/rrsync; else cp "${p}" /usr/local/bin/rrsync; fi
      chmod 755 /usr/local/bin/rrsync
      RRSYNC=/usr/local/bin/rrsync
      break
    fi
  done
fi
[[ -n ${RRSYNC} ]] || die "rrsync not found. Install a newer rsync package (3.2.4+)."
ok "rrsync: ${RRSYNC}"
printf 'RRSYNC="%s"\n' "${RRSYNC}" >"${ETC_DIR}/distribution.paths"

[[ -d ${EXPORT_PATH} ]] || die "EXPORT_PATH does not exist: ${EXPORT_PATH}"

# 3. Accounts (locked passwords; a real shell is needed for forced commands)
for u in "${MIRROR_USER}" "${SFTP_USER}"; do
  if ! id "${u}" &>/dev/null; then
    useradd --create-home --shell /bin/sh --user-group "${u}"
    ok "User ${u} created"
  fi
  passwd -l "${u}" >/dev/null
done

# 4. Key files owned by root
install -d -o root -g root -m 755 "${KEYS_DIR}"
for u in "${MIRROR_USER}" "${SFTP_USER}"; do
  [[ -f ${KEYS_DIR}/${u} ]] || install -o root -g root -m 644 /dev/null "${KEYS_DIR}/${u}"
done
ok "Client keys managed in ${KEYS_DIR} (root-owned)"

# 5. Read access with ACLs (also for files the SharePoint sync creates later)
d="${EXPORT_PATH}"
while :; do
  d="$(dirname "${d}")"
  [[ ${d} == "/" ]] && break
  setfacl -m "u:${MIRROR_USER}:--x" "${d}"
done
for u in "${MIRROR_USER}" "${SFTP_USER}"; do
  setfacl -R -m "u:${u}:rX" "${EXPORT_PATH}"
  setfacl -R -d -m "u:${u}:rX" "${EXPORT_PATH}"
done
runuser -u "${MIRROR_USER}" -- ls "${EXPORT_PATH}" >/dev/null \
  || die "${MIRROR_USER} cannot read ${EXPORT_PATH}"
ok "ACL read access on ${EXPORT_PATH}"

# 6. Chroot for sftp: root-owned dir + read-only bind mount of the export
install -d -o root -g root -m 755 "${CHROOT_DIR}" "${CHROOT_DIR}/General"
FSTAB_LINE="${EXPORT_PATH} ${CHROOT_DIR}/General none bind,ro,nofail 0 0"
if ! grep -qF "${CHROOT_DIR}/General " /etc/fstab; then
  printf '# vhk-media-rclone: read-only view for sftp clients\n%s\n' "${FSTAB_LINE}" >>/etc/fstab
  ok "Added read-only bind mount to /etc/fstab"
fi
systemctl daemon-reload 2>/dev/null || true
if ! mountpoint -q "${CHROOT_DIR}/General"; then
  mount "${CHROOT_DIR}/General" || die "Could not mount ${CHROOT_DIR}/General"
fi
findmnt -no OPTIONS "${CHROOT_DIR}/General" | grep -qw ro \
  || die "${CHROOT_DIR}/General is not mounted read-only"
runuser -u "${SFTP_USER}" -- ls "${CHROOT_DIR}/General" >/dev/null \
  || die "${SFTP_USER} cannot read ${CHROOT_DIR}/General"
ok "Read-only bind mount: ${CHROOT_DIR}/General"

# 7. sshd hardening
SSHD_DROPIN=/etc/ssh/sshd_config.d/vhk-mirror.conf
if ! grep -Eqi '^\s*Include\s+/etc/ssh/sshd_config\.d/' /etc/ssh/sshd_config; then
  warn "/etc/ssh/sshd_config has no 'Include /etc/ssh/sshd_config.d/*.conf'. Add it at the top."
fi
install -d -m 755 /etc/ssh/sshd_config.d
cat >"${SSHD_DROPIN}" <<EOF
# Managed by vhk-media-rclone (scripts/06-setup-distribution.sh)

# rsync clients: each key in ${KEYS_DIR}/${MIRROR_USER} is forced to rrsync -ro
Match User ${MIRROR_USER}
    AuthorizedKeysFile ${KEYS_DIR}/%u
    PasswordAuthentication no
    KbdInteractiveAuthentication no
    PubkeyAuthentication yes
    PermitTTY no
    AllowTcpForwarding no
    AllowAgentForwarding no
    AllowStreamLocalForwarding no
    X11Forwarding no
    PermitTunnel no

# rclone (sftp) clients: chrooted, read-only sftp only
Match User ${SFTP_USER}
    AuthorizedKeysFile ${KEYS_DIR}/%u
    PasswordAuthentication no
    KbdInteractiveAuthentication no
    PubkeyAuthentication yes
    ChrootDirectory ${CHROOT_DIR}
    ForceCommand internal-sftp -R -d /General
    PermitTTY no
    AllowTcpForwarding no
    AllowAgentForwarding no
    AllowStreamLocalForwarding no
    X11Forwarding no
    PermitTunnel no
EOF
chmod 644 "${SSHD_DROPIN}"
sshd -t || die "sshd config test failed. Fix before reloading: ${SSHD_DROPIN}"
if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
  ufw allow from "${ALLOWED_NETWORK}" to any port 22 proto tcp >/dev/null
  ok "Firewall: SSH allowed from ${ALLOWED_NETWORK}"
fi
systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null \
  || warn "Could not reload sshd. Reload it manually."
ok "sshd restrictions active"

echo
ok "Distribution ready"
echo
echo "  rsync clients connect as  : ${MIRROR_USER}@$(hostname -f 2>/dev/null || hostname)"
echo "  rclone clients connect as : ${SFTP_USER}@$(hostname -f 2>/dev/null || hostname)"
echo "  Exported folder           : ${EXPORT_PATH} (read-only)"
echo "  Allowed network           : ${ALLOWED_NETWORK}"
echo "  Host key fingerprint (clients must confirm this):"
if [[ -f /etc/ssh/ssh_host_ed25519_key.pub ]]; then
  echo "    $(ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub)"
fi
echo
echo "  Next, for every client server:"
echo "    1. on the client: ./install-client.sh --host <this server> (prints its key)"
echo "    2. here (as root): ./scripts/07-add-client.sh <name> <rsync|rclone> '<public key>'"
