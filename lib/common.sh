#!/usr/bin/env bash
# Shared helpers for vhk-media-rclone scripts. Source, do not execute.

export LANG=C.UTF-8
export LC_ALL=C.UTF-8

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ETC_DIR="/etc/vhk-media-rclone"
ETC_SETTINGS="${ETC_DIR}/settings.env"
REPO_SETTINGS="${REPO_DIR}/config/settings.env"

log()  { printf '\033[1;34m[vhk]\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m[ ok]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[fail]\033[0m %s\n' "$*" >&2; exit 1; }

require_root() {
  if [[ ${EUID} -ne 0 ]]; then
    die "This script must be run as root (you are $(id -un)). Log in as root, cd /opt/vhk-media-rclone and run it again. Never run it as the vhk user."
  fi
}

# Load settings: installed copy first, repository copy as fallback.
load_settings() {
  local f
  if [[ -n ${VHK_SYNC_SETTINGS:-} ]]; then
    f="${VHK_SYNC_SETTINGS}"
  elif [[ -f ${ETC_SETTINGS} ]]; then
    f="${ETC_SETTINGS}"
  else
    f="${REPO_SETTINGS}"
  fi
  [[ -f ${f} ]] || die "Settings file not found: ${f}"
  # shellcheck disable=SC1090
  source "${f}"
  # Used by scripts that source this file
  # shellcheck disable=SC2034
  SETTINGS_FILE="${f}"
  # shellcheck disable=SC2034
  RCLONE_CONFIG_DIR="$(dirname "${RCLONE_CONFIG}")"
  # shellcheck disable=SC2034
  REMOTE_SPEC="${REMOTE_NAME}:${REMOTE_PATH}"
  check_repo_location
}

# The repository must not be inside the data folder or the other way round
# (e.g. cloning into /home/vhk creates /home/vhk/vhk-media-rclone = data).
check_repo_location() {
  local repo data
  repo="$(realpath -m "${REPO_DIR}")"
  data="$(realpath -m "${DEST_ROOT}")"
  if [[ ${repo} == "${data}" || ${repo} == "${data}"/* || ${data} == "${repo}"/* ]]; then
    die "Repository (${repo}) overlaps the data folder (${data}). Clone it to /opt/vhk-media-rclone instead."
  fi
}

# Run a command as the sync user (vhk). Called by root only.
as_sync_user() {
  runuser -u "${SYNC_USER}" -- env LANG=C.UTF-8 LC_ALL=C.UTF-8 "$@"
}

# Common rclone sync flags, built from settings.
sync_flags() {
  local -a f=(
    --config "${RCLONE_CONFIG}"
    --create-empty-src-dirs
    --transfers "${TRANSFERS:-6}"
    --checkers "${CHECKERS:-8}"
    --tpslimit "${TPSLIMIT:-10}"
    --retries 3
    --low-level-retries 10
  )
  [[ -n ${MAX_DELETE:-} ]] && f+=(--max-delete "${MAX_DELETE}")
  if [[ -n ${EXTRA_FLAGS:-} ]]; then
    local -a extra
    read -r -a extra <<<"${EXTRA_FLAGS}"
    f+=("${extra[@]}")
  fi
  printf '%s\n' "${f[@]}"
}

confirm() {
  local prompt="$1" reply
  read -r -p "${prompt} [y/N] " reply
  [[ ${reply} =~ ^[YyJj]$ ]]
}

# Add a setting that is missing from an installed settings file, using the
# repository default. Lets existing installations pick up new settings.
#   ensure_setting <installed file> <repo file> <KEY>
ensure_setting() {
  local installed="$1" repo="$2" key="$3" line
  [[ -f ${installed} && -f ${repo} ]] || return 0
  grep -q "^${key}=" "${installed}" && return 0
  line="$(grep "^${key}=" "${repo}" | head -n1)"
  [[ -n ${line} ]] || return 0
  printf '\n# Added by update\n%s\n' "${line}" >>"${installed}"
  ok "Added ${line} to ${installed}"
}
