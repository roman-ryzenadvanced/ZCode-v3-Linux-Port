#!/usr/bin/env bash
#
# revert.sh — undo the v3 port and restore the original v2.13 Linux install
#
set -euo pipefail

readonly INSTALL_DIR="/opt/ZCode"
readonly RESOURCES_DIR="${INSTALL_DIR}/resources"
readonly BACKUP_PTR="${INSTALL_DIR}/.v3-port-backup-path"

if [[ -t 1 ]]; then
  C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'; C_RED=$'\033[31m'
else
  C_RESET=""; C_BOLD=""; C_GREEN=""; C_YELLOW=""; C_RED=""
fi

die()  { printf '%s✗%s %s\n' "${C_RED}" "${C_RESET}" "$*" >&2; exit 1; }
ok()   { printf '%s✓%s %s\n' "${C_GREEN}" "${C_RESET}" "$*"; }
log()  { printf '-> %s\n' "$*"; }

[[ $EUID -eq 0 ]] || { echo "Re-running with sudo..."; exec sudo -E bash "$0" "$@"; }

# Resolve backup dir: explicit arg > recorded pointer > newest backup-* dir
backup_dir=""
if [[ $# -ge 1 ]]; then
  backup_dir="$1"
elif [[ -f "${BACKUP_PTR}" ]]; then
  backup_dir=$(cat "${BACKUP_PTR}")
else
  backup_dir=$(ls -dt "${RESOURCES_DIR}.backup-"* 2>/dev/null | head -1 || true)
fi

[[ -n "${backup_dir}" && -d "${backup_dir}" ]] \
  || die "No backup found. Looked for: ${BACKUP_PTR} and ${RESOURCES_DIR}.backup-*"

log "Restoring from: ${backup_dir}"

pkill -x zcode 2>/dev/null || true
sleep 1

# Remove v3-only additions
rm -rf "${RESOURCES_DIR:?}/model-providers"

# Restore backed-up items
for item in app.asar app.asar.unpacked glm tools app-update.yml; do
  if [[ -e "${backup_dir}/${item}" ]]; then
    rm -rf "${RESOURCES_DIR:?}/${item}"
    cp -a "${backup_dir}/${item}" "${RESOURCES_DIR}/${item}"
    ok "Restored ${item}"
  fi
done

chown -R root:root "${RESOURCES_DIR}" 2>/dev/null || true

echo
printf '%s%sReverted to original backup.%s\n' "${C_BOLD}${C_GREEN}" "" "${C_RESET}"
printf 'Backup still available at: %s\n' "${backup_dir}"
