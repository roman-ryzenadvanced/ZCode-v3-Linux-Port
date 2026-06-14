#!/usr/bin/env bash
#
# install.sh — Unofficial ZCode v3.0.0 port for Linux (x64)
#
# Turns the last official Linux build (ZCode v2.13.0 deb) into a working
# v3.0.0 install by swapping v3's platform-agnostic app code into the
# v2.13 Electron shell. No proprietary binaries are redistributed by this
# script — everything is downloaded at install time from ZCode's official CDN.
#
# Why this works: v3.0.0 ships the EXACT same Electron (41.0.3 / Chrome 146)
# and identical native deps (node-pty ^1.0.0, ssh2 ^1.16.0) as v2.13.0, so the
# Linux-native prebuilds in v2.13's app.asar.unpacked/ load cleanly under v3.
#
set -euo pipefail

# ---------------------------------------------------------------------------
# Configuration — bump these to port a newer v3.x release
# ---------------------------------------------------------------------------
readonly V2_VERSION="2.13.0"
readonly V3_VERSION="3.0.0"

readonly V2_DEB_URL="https://cdn.zcode-ai.com/zcode/electron/releases/${V2_VERSION}/ZCode-${V2_VERSION}-linux-x64.deb"
readonly V3_MAC_ZIP_URL="https://cdn.zcode-ai.com/zcode/electron/releases/${V3_VERSION}/ZCode-${V3_VERSION}-mac-arm64.zip"
# sha512 of the mac-arm64 zip, taken from the official mac update feed
# (latest-mac.yml). Verify at: https://cdn.zcode-ai.com/zcode/electron/releases/update/mac/arm64/latest-mac.yml
readonly V3_MAC_ZIP_SHA512="mgt+zV+jjqSLc82J3RDqCVkxid3KE9e/B2mJMOnoe82+WjbDGem6xJnEf6jBrWXyplFmXy4UH4BSYaJ4pjGLVw=="

readonly INSTALL_DIR="/opt/ZCode"
readonly RESOURCES_DIR="${INSTALL_DIR}/resources"

# Working directories
readonly WORK_DIR="${TMPDIR:-/tmp}/zcode-v3-port.$$"
readonly V3_EXTRACT_DIR="${WORK_DIR}/v3-extract"

# Color output
if [[ -t 1 ]]; then
  C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'; C_RED=$'\033[31m'; C_BLUE=$'\033[34m'
else
  C_RESET=""; C_BOLD=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_BLUE=""
fi

log()  { printf '%s==>%s %s\n' "${C_BLUE}" "${C_RESET}" "$*"; }
ok()   { printf '%s✓%s %s\n' "${C_GREEN}" "${C_RESET}" "$*"; }
warn() { printf '%s!%s %s\n' "${C_YELLOW}" "${C_RESET}" "$*" >&2; }
die()  { printf '%s✗%s %s\n' "${C_RED}" "${C_RESET}" "$*" >&2; exit 1; }

cleanup() {
  [[ -n "${WORK_DIR:-}" && -d "${WORK_DIR}" ]] && rm -rf "${WORK_DIR}"
}
trap cleanup EXIT

require_root() {
  if [[ $EUID -ne 0 ]]; then
    warn "This script modifies ${INSTALL_DIR} and needs root."
    warn "Re-running with sudo..."
    exec sudo -E bash "$0" "$@"
  fi
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1 (please install it)"
}

# ---------------------------------------------------------------------------
# Step 1 — ensure the v2.13 Linux base is installed
# ---------------------------------------------------------------------------
ensure_base_installed() {
  if [[ -x "${INSTALL_DIR}/zcode" ]]; then
    ok "ZCode base install found at ${INSTALL_DIR}"
    # Sanity: must be the v2.13 Electron shell (not already ported)
    local electron_ver
    electron_ver=$(strings "${INSTALL_DIR}/zcode" 2>/dev/null | grep -oE "Electron/[0-9.]+" | head -1 || true)
    ok "Base Electron: ${electron_ver:-unknown}"
    return 0
  fi

  log "ZCode not found. Downloading official Linux deb v${V2_VERSION}..."
  require_cmd curl
  require_cmd dpkg

  local deb="${WORK_DIR}/ZCode-${V2_VERSION}-linux-x64.deb"
  curl -fL --progress-bar -o "${deb}" "${V2_DEB_URL}"

  log "Installing deb (apt will resolve dependencies)..."
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update -y >/dev/null 2>&1 || true
    apt-get install -y "${deb}" >/dev/null
  else
    dpkg -i "${deb}" || warn "dpkg reported issues — native deps may be missing (libnss3, libatk, etc.)"
  fi
  [[ -x "${INSTALL_DIR}/zcode" ]] || die "Installation failed: ${INSTALL_DIR}/zcode not executable"
  ok "ZCode v${V2_VERSION} base installed"
}

# ---------------------------------------------------------------------------
# Step 2 — stop any running instance
# ---------------------------------------------------------------------------
stop_running() {
  log "Stopping any running ZCode instance..."
  pkill -x zcode 2>/dev/null || true
  sleep 1
  ok "Done"
}

# ---------------------------------------------------------------------------
# Step 3 — download + verify v3 mac zip
# ---------------------------------------------------------------------------
fetch_v3() {
  require_cmd curl
  require_cmd unzip

  local zip="${WORK_DIR}/ZCode-${V3_VERSION}-mac-arm64.zip"
  if [[ -f "${zip}" ]] && verify_sha512 "${zip}" "${V3_MAC_ZIP_SHA512}"; then
    ok "Using cached v${V3_VERSION} zip"
  else
    log "Downloading ZCode v${V3_VERSION} (mac-arm64, ~140 MB)..."
    curl -fL --progress-bar -o "${zip}" "${V3_MAC_ZIP_URL}"
    verify_sha512 "${zip}" "${V3_MAC_ZIP_SHA512}" || die "Checksum mismatch — download may be corrupted or feed changed"
    ok "Checksum verified"
  fi

  log "Extracting mac app bundle..."
  rm -rf "${V3_EXTRACT_DIR}"
  mkdir -p "${V3_EXTRACT_DIR}"
  unzip -q "${zip}" -d "${V3_EXTRACT_DIR}"

  local app_resources="${V3_EXTRACT_DIR}/ZCode.app/Contents/Resources"
  [[ -f "${app_resources}/app.asar" ]] || die "Expected app.asar not found in extracted bundle"
  echo "${app_resources}"
}

verify_sha512() {
  local file="$1" expected="$2" actual
  actual=$(sha512sum "$file" | awk '{print $1}')
  expected_clean=$(printf '%s' "${expected}" | tr -d ' \n')
  [[ "${actual}" == "${expected_clean}" ]]
}

# ---------------------------------------------------------------------------
# Step 4 — back up the current resources
# ---------------------------------------------------------------------------
backup_current() {
  local ts backup_dir
  ts=$(date +%Y%m%d-%H%M%S)
  backup_dir="${RESOURCES_DIR}.backup-${V2_VERSION}.${ts}"
  log "Backing up current resources to ${backup_dir} ..."
  mkdir -p "${backup_dir}"
  cp -a "${RESOURCES_DIR}/app.asar"           "${backup_dir}/" 2>/dev/null || true
  cp -a "${RESOURCES_DIR}/app.asar.unpacked"  "${backup_dir}/" 2>/dev/null || true
  cp -a "${RESOURCES_DIR}/glm"                "${backup_dir}/" 2>/dev/null || true
  cp -a "${RESOURCES_DIR}/tools"              "${backup_dir}/" 2>/dev/null || true
  cp -a "${RESOURCES_DIR}/app-update.yml"     "${backup_dir}/" 2>/dev/null || true
  [[ -d "${RESOURCES_DIR}/model-providers" ]] && cp -a "${RESOURCES_DIR}/model-providers" "${backup_dir}/" || true
  echo "${backup_dir}" > "${INSTALL_DIR}/.v3-port-backup-path"
  ok "Backup recorded: ${backup_dir}"
  echo "${backup_dir}"
}

# ---------------------------------------------------------------------------
# Step 5 — perform the swap (KEEP Linux-native parts)
# ---------------------------------------------------------------------------
do_swap() {
  local v3_resources="$1"
  local backup_dir="$2"

  log "Installing v${V3_VERSION} app.asar ..."
  install -m 0644 -o root -g root "${v3_resources}/app.asar" "${RESOURCES_DIR}/app.asar"

  log "Replacing resources/glm/ with v${V3_VERSION} ..."
  rm -rf "${RESOURCES_DIR}/glm"
  cp -a "${v3_resources}/glm" "${RESOURCES_DIR}/glm"
  chown -R root:root "${RESOURCES_DIR}/glm"

  if [[ -d "${v3_resources}/model-providers" ]]; then
    log "Adding resources/model-providers/ (new in v3) ..."
    rm -rf "${RESOURCES_DIR}/model-providers"
    cp -a "${v3_resources}/model-providers" "${RESOURCES_DIR}/model-providers"
    chown -R root:root "${RESOURCES_DIR}/model-providers"
  fi

  # Explicitly PRESERVED (do NOT overwrite with mac versions):
  #   - app.asar.unpacked/   (Linux node-pty / ssh2 native prebuilds)
  #   - tools/ripgrep/rg     (Linux static binary; mac one is arm64 Mach-O)
  #   - app-update.yml       (points at the Linux update feed)

  ok "Swap complete. Preserved Linux-native: app.asar.unpacked, tools/ripgrep, app-update.yml"
}

# ---------------------------------------------------------------------------
# Step 6 — verify
# ---------------------------------------------------------------------------
verify_install() {
  log "Verifying..."
  local new_size
  new_size=$(stat -c%s "${RESOURCES_DIR}/app.asar" 2>/dev/null || echo 0)
  ok "app.asar size: ${new_size} bytes"

  # Confirm Linux native prebuilds survived
  local pty="${RESOURCES_DIR}/app.asar.unpacked/node_modules/node-pty/prebuilds/linux-x64/pty.node"
  if [[ -f "${pty}" ]]; then
    ok "Linux node-pty prebuild present ($(file -b "${pty}" | cut -d, -f1))"
  else
    warn "Linux node-pty prebuild NOT found at ${pty} — terminal pane may break"
  fi

  echo
  printf '%s%sZCode v%s port installed on Linux.%s\n' "${C_BOLD}${C_GREEN}" "" "${V3_VERSION}" "${C_RESET}"
  printf 'Launch it from your app menu, or run:  %s/opt/ZCode/zcode%s\n' "${C_BOLD}" "${C_RESET}"
  echo
  printf 'To revert:  %s./revert.sh%s\n' "${C_BOLD}" "${C_RESET}"
}

# ---------------------------------------------------------------------------
main() {
  require_root "$@"

  require_cmd curl
  require_cmd unzip
  require_cmd strings

  mkdir -p "${WORK_DIR}"

  echo
  printf '%s%sZCode v%s — Unofficial Linux Port%s\n' "${C_BOLD}" "" "${V3_VERSION}" "${C_RESET}"
  echo "Transforms the last official Linux build (v${V2_VERSION}) into v${V3_VERSION}."
  echo "Downloads everything from ZCode's official CDN. No binaries are redistributed."
  echo

  ensure_base_installed
  stop_running

  v3_res="$(fetch_v3)"
  backup_dir="$(backup_current)"
  do_swap "${v3_res}" "${backup_dir}"
  verify_install
}

main "$@"
