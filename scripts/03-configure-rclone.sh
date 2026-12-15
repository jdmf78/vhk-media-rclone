#!/usr/bin/env bash
# 03-configure-rclone.sh
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Install settings to /etc/vhk-media-rclone and write the rclone config for
# the sync user. The client secret is asked for interactively (hidden) or
# read from the CLIENT_SECRET environment variable. It is never written to
# the repository.
#
# Then tests that:
#   - the remote can be listed
#   - writing to SharePoint is refused (read-only grant)
#
# The script asks for the client secret (hidden input, just paste it).
# Alternatives: CLIENT_SECRET environment variable, or a git-ignored file
# config/client-secret.local in this clone.
#
# Usage: ./scripts/03-configure-rclone.sh
#        CLIENT_SECRET='...' ./scripts/03-configure-rclone.sh
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root

# 1. Install settings file to /etc
install -d -m 755 "${ETC_DIR}"
if [[ -f ${ETC_SETTINGS} ]] && ! cmp -s "${REPO_SETTINGS}" "${ETC_SETTINGS}"; then
  if confirm "${ETC_SETTINGS} differs from the repository copy. Overwrite it?"; then
    cp -a "${ETC_SETTINGS}" "${ETC_SETTINGS}.bak.$(date +%Y%m%d%H%M%S)"
    install -m 644 "${REPO_SETTINGS}" "${ETC_SETTINGS}"
    ok "Settings updated (backup kept)"
  else
    log "Keeping existing ${ETC_SETTINGS}"
  fi
elif [[ ! -f ${ETC_SETTINGS} ]]; then
  install -m 644 "${REPO_SETTINGS}" "${ETC_SETTINGS}"
  ok "Settings installed to ${ETC_SETTINGS}"
fi

load_settings
id "${SYNC_USER}" &>/dev/null || die "User ${SYNC_USER} does not exist. Run scripts/01-create-user.sh first."
command -v rclone >/dev/null || die "rclone not installed. Run scripts/02-install-rclone.sh first."

# 2. Write rclone config
write_config=1
if [[ -f ${RCLONE_CONFIG} ]] && grep -q "^\[${REMOTE_NAME}\]" "${RCLONE_CONFIG}"; then
  if confirm "Remote [${REMOTE_NAME}] already exists in ${RCLONE_CONFIG}. Replace it (new secret)?"; then
    cp -a "${RCLONE_CONFIG}" "${RCLONE_CONFIG}.bak.$(date +%Y%m%d%H%M%S)"
  else
    write_config=0
    log "Keeping existing rclone config"
  fi
fi

if [[ ${write_config} -eq 1 ]]; then
  secret="${CLIENT_SECRET:-}"
  # Local secret file in the clone (git-ignored, never pushed)
  secret_file="${REPO_DIR}/config/client-secret.local"
  if [[ -z ${secret} && -f ${secret_file} ]]; then
    secret="$(tr -d '[:space:]' <"${secret_file}")"
    log "Using client secret from ${secret_file}"
  fi
  if [[ -z ${secret} ]]; then
    read -r -s -p "Paste the client secret VALUE for app ${CLIENT_ID}: " secret
    echo
  fi
  [[ -n ${secret} ]] || die "No client secret given"

  install -d -o "${SYNC_USER}" -g "${SYNC_GROUP}" -m 700 "${RCLONE_CONFIG_DIR}"

  # Keep any other remotes the user may have; replace only ours.
  tmp="$(mktemp)"
  chmod 600 "${tmp}"
  if [[ -f ${RCLONE_CONFIG} ]]; then
    awk -v sec="[${REMOTE_NAME}]" '
      /^\[.*\]$/ { skip = ($0 == sec) }
      !skip { print }
    ' "${RCLONE_CONFIG}" >"${tmp}"
  fi
  {
    [[ -s ${tmp} ]] && echo
    echo "[${REMOTE_NAME}]"
    echo "type = onedrive"
    echo "client_id = ${CLIENT_ID}"
    echo "client_secret = ${secret}"
    echo "tenant = ${TENANT_ID}"
    echo "client_credentials = true"
    echo "drive_type = ${DRIVE_TYPE}"
    echo "drive_id = ${DRIVE_ID}"
  } >>"${tmp}"
  unset secret

  install -o "${SYNC_USER}" -g "${SYNC_GROUP}" -m 600 "${tmp}" "${RCLONE_CONFIG}"
  rm -f "${tmp}"
  ok "rclone config written to ${RCLONE_CONFIG} (mode 600)"
fi

# 3. Test access
log "Testing read access to ${REMOTE_NAME}:"
if as_sync_user rclone --config "${RCLONE_CONFIG}" lsd "${REMOTE_NAME}:"; then
  ok "Library can be listed"
else
  die "Could not list ${REMOTE_NAME}: (check secret, tenant, drive ID and site grant)"
fi

log "Testing that the source folder exists: ${REMOTE_SPEC}"
as_sync_user rclone --config "${RCLONE_CONFIG}" lsd "${REMOTE_SPEC}" >/dev/null \
  || die "Folder '${REMOTE_PATH}' not found in the library"
ok "Source folder found"

log "Testing that writing to SharePoint is refused (expected to fail)"
probe="${REMOTE_NAME}:vhk-write-probe-$(date +%s).txt"
if echo "probe" | as_sync_user rclone --config "${RCLONE_CONFIG}" rcat "${probe}" 2>/dev/null; then
  as_sync_user rclone --config "${RCLONE_CONFIG}" deletefile "${probe}" || true
  die "WRITE SUCCEEDED. The app has more than read access. Fix the site grant in Microsoft 365."
fi
ok "Write refused. Access is read-only as intended."
