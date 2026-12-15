#!/usr/bin/env bash
# 03-configure-rclone.sh   (SERVER)
#
# RUN AS: root only. Never as vhk. (cd /opt/vhk-media-rclone first)
#
# Installs /etc/vhk-media-rclone/settings.env, asks for the client secret
# (hidden) and writes vhk's rclone config (mode 600). Then tests that
# reading works and writing to SharePoint is refused.
# Run again to replace the secret (rotation).
#
# Usage: ./scripts/03-configure-rclone.sh
#        CLIENT_SECRET='...' ./scripts/03-configure-rclone.sh
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root

install_settings "${REPO_DIR}/config/settings.env" "${ETC_SETTINGS}"
load_settings
id "${SYNC_USER}" &>/dev/null || die "Run ./scripts/01-create-user.sh first"
command -v rclone >/dev/null || die "Run ./scripts/02-install-rclone.sh first"

# Secret
secret="${CLIENT_SECRET:-}"
if [[ -z ${secret} ]]; then
  read -r -s -p "client_secret: " secret
  echo
fi
[[ -n ${secret} ]] || die "No client secret given"

# rclone config: replace only our remote, keep any others
install -d -o "${SYNC_USER}" -g "${SYNC_GROUP}" -m 700 "${RCLONE_CONFIG_DIR}"
tmp="$(mktemp)"
if [[ -f ${RCLONE_CONFIG} ]]; then
  awk -v sec="[${REMOTE_NAME}]" '/^\[.*\]$/ { skip = ($0 == sec) } !skip' "${RCLONE_CONFIG}" >"${tmp}"
fi
cat >>"${tmp}" <<EOF

[${REMOTE_NAME}]
type = onedrive
client_id = ${CLIENT_ID}
client_secret = ${secret}
tenant = ${TENANT_ID}
client_credentials = true
drive_type = ${DRIVE_TYPE}
drive_id = ${DRIVE_ID}
EOF
unset secret
install -o "${SYNC_USER}" -g "${SYNC_GROUP}" -m 600 "${tmp}" "${RCLONE_CONFIG}"
rm -f "${tmp}"
ok "rclone config written: ${RCLONE_CONFIG}"

# Tests
rc() { as_sync_user rclone --config "${RCLONE_CONFIG}" "$@"; }
rc lsd "${REMOTE_SPEC}" >/dev/null \
  || die "Cannot read ${REMOTE_SPEC} (check secret, drive ID, site grant and folder name)"
ok "Read works: ${REMOTE_SPEC}"
probe="${REMOTE_NAME}:vhk-write-probe-$(date +%s).txt"
if echo probe | rc rcat "${probe}" 2>/dev/null; then
  rc deletefile "${probe}" || true
  die "WRITE SUCCEEDED. The app has more than read access. Fix the site grant."
fi
ok "Write refused (read-only as intended)"
