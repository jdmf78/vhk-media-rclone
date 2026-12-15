#!/usr/bin/env bash
# Shared helpers for vhk-media-rclone scripts. Source, do not execute.

export LANG=C.UTF-8
export LC_ALL=C.UTF-8

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ETC_DIR="/etc/vhk-media-rclone"
ETC_SETTINGS="${ETC_DIR}/settings.env"

log()  { printf '\033[1;34m[vhk]\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m[ ok]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[fail]\033[0m %s\n' "$*" >&2; exit 1; }

require_root() {
  [[ ${EUID} -eq 0 ]] || die "Run this as root (you are $(id -un)). Log in as root, cd /opt/vhk-media-rclone and try again. Never as vhk."
}

confirm() {
  local reply
  read -r -p "$1 [y/N] " reply
  [[ ${reply} =~ ^[YyJj]$ ]]
}

# Install a settings file from the repository if missing. If it exists, keep
# the user's values and only add keys that are new in the repository.
#   install_settings <repo file> <installed file>
install_settings() {
  local repo="$1" installed="$2" key
  install -d -m 755 "$(dirname "${installed}")"
  if [[ ! -f ${installed} ]]; then
    install -m 644 "${repo}" "${installed}"
    ok "Installed ${installed}"
    return
  fi
  for key in $(grep -oE '^[A-Z_]+=' "${repo}" | tr -d '='); do
    grep -q "^${key}=" "${installed}" && continue
    printf '\n%s\n' "$(grep "^${key}=" "${repo}" | head -n1)" >>"${installed}"
    ok "Added new setting ${key} to ${installed}"
  done
}

# Load server settings (/etc first, repository as fallback before install).
load_settings() {
  local f="${ETC_SETTINGS}"
  [[ -f ${f} ]] || f="${REPO_DIR}/config/settings.env"
  # shellcheck disable=SC1090
  source "${f}"
  # shellcheck disable=SC2034
  RCLONE_CONFIG_DIR="$(dirname "${RCLONE_CONFIG}")"
  # shellcheck disable=SC2034
  REMOTE_SPEC="${REMOTE_NAME}:${REMOTE_PATH}"
  check_repo_location
}

# The repository must not overlap the data folder
# (cloning into /home/vhk would create /home/vhk/vhk-media-rclone = data).
check_repo_location() {
  local repo data
  repo="$(realpath -m "${REPO_DIR}")"
  data="$(realpath -m "${DEST_ROOT}")"
  if [[ ${repo} == "${data}" || ${repo} == "${data}"/* || ${data} == "${repo}"/* ]]; then
    die "Repository (${repo}) overlaps the data folder (${data}). Clone it to /opt/vhk-media-rclone."
  fi
}

# Run a command as the sync user (vhk).
as_sync_user() {
  runuser -u "${SYNC_USER}" -- env LANG=C.UTF-8 LC_ALL=C.UTF-8 "$@"
}

# Open firewall port for the allowed network, only if ufw is active.
#   ufw_allow <port> <network>
ufw_allow() {
  if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
    ufw allow from "$2" to any port "$1" proto tcp >/dev/null
    ok "Firewall: port $1 allowed from $2"
  fi
}

reload_sshd() {
  sshd -t || die "sshd configuration test failed"
  systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null \
    || warn "Could not reload sshd. Reload it manually."
}
