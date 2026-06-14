#!/usr/bin/env bash
#
# verify.sh — check that the v3 port is installed and native modules load
#
set -euo pipefail

readonly INSTALL_DIR="/opt/ZCode"
readonly RESOURCES_DIR="${INSTALL_DIR}/resources"

if [[ -t 1 ]]; then
  C_RESET=$'\033[0m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'; C_RED=$'\033[31m'
else
  C_RESET=""; C_GREEN=""; C_YELLOW=""; C_RED=""
fi

ok()   { printf '%s✓%s %s\n' "${C_GREEN}" "${C_RESET}" "$*"; }
warn() { printf '%s!%s %s\n' "${C_YELLOW}" "${C_RESET}" "$*"; }
fail() { printf '%s✗%s %s\n' "${C_RED}" "${C_RESET}" "$*"; }

[[ -x "${INSTALL_DIR}/zcode" ]] || { fail "ZCode not installed at ${INSTALL_DIR}"; exit 1; }

echo "== app.asar =="
asar_file="${RESOURCES_DIR}/app.asar"
if [[ -f "${asar_file}" ]]; then
  ok "app.asar present ($(stat -c%s "${asar_file}") bytes)"
else
  fail "app.asar missing"
fi

echo "== Linux native prebuilds =="
pty="${RESOURCES_DIR}/app.asar.unpacked/node_modules/node-pty/prebuilds/linux-x64/pty.node"
[[ -f "${pty}" ]] && ok "node-pty linux-x64: $(file -b "${pty}" | cut -d, -f1)" || fail "node-pty linux-x64 prebuild MISSING"

sshcrypto="${RESOURCES_DIR}/app.asar.unpacked/node_modules/ssh2/lib/protocol/crypto/build/Release/sshcrypto.node"
[[ -f "${sshcrypto}" ]] && ok "ssh2 sshcrypto.node present" || warn "ssh2 sshcrypto.node absent (ssh2 falls back to JS crypto)"

rg="${RESOURCES_DIR}/tools/ripgrep/rg"
[[ -x "${rg}" ]] && ok "ripgrep: $(file -b "${rg}" | cut -d, -f1)" || fail "ripgrep missing/not executable"

echo "== app-update feed (should be linux) =="
feed=$(grep -oE 'url: .*' "${RESOURCES_DIR}/app-update.yml" 2>/dev/null | head -1)
[[ "${feed}" == *"linux"* ]] && ok "update feed: ${feed}" || warn "update feed unexpected: ${feed:-none}"

echo "== runtime logs (last startup) =="
logdir=$(ls -dt "${HOME}/.zcode/v2/logs" 2>/dev/null | head -1)
if [[ -n "${logdir}" ]]; then
  latest=$(ls -t "${logdir}"/*.log 2>/dev/null | head -1)
  if [[ -n "${latest}" ]]; then
    grep -E "electron initialized|current version:" "${latest}" 2>/dev/null | tail -3 | while read -r line; do
      echo "  ${line}"
    done
  fi
fi

echo
ok "Verification done. If version shows 3.0.0 above, the port is active."
