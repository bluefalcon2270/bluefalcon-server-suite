#!/usr/bin/env bash
# ==============================================================================
# BlueFalcon Server Suite — Uninstaller (Hub + Web Panel)
# Version: v10.1
# ==============================================================================

set -uo pipefail

readonly INSTALL_DIR="/opt/bluefalcon/suite"
readonly LEGACY_PANEL_LINK="/opt/bluefalcon/panel"
readonly BIN_BF="/usr/local/bin/bf"
readonly BIN_BFU="/usr/local/bin/bfu"
readonly BIN_PANEL="/usr/local/bin/bf-panel"
readonly SERVICE_NAME="bluefalcon-panel"
readonly SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}.service"

readonly GREEN='\033[0;32m'
readonly RED='\033[0;31m'
readonly BOLD_BLUE='\033[1;34m'
readonly NC='\033[0m'

SUITE_VERSION="v10.1"
[[ -f "${INSTALL_DIR}/VERSION" ]] && SUITE_VERSION="$(tr -d '[:space:]' < "${INSTALL_DIR}/VERSION")"

has_tty() {
    ( exec 3<>/dev/tty ) 2>/dev/null
}

restore_tty() {
    tput cnorm 2>/dev/null || true
    { stty sane </dev/tty; } 2>/dev/null || true
}
trap restore_tty EXIT

if [[ "${EUID}" -ne 0 ]]; then
    echo -e "${RED}[✖] Uninstaller must be run as root.${NC}"
    exit 1
fi

if [[ "${BF_NON_INTERACTIVE:-0}" != "1" ]] && has_tty; then
    clear
    echo -e "${BOLD_BLUE}==================================================${NC}"
    echo -e "${BOLD_BLUE}         Uninstall Server Suite (${SUITE_VERSION})         ${NC}"
    echo -e "${BOLD_BLUE}==================================================${NC}"
    echo ""
    echo -e "  Removes : ${INSTALL_DIR}, bluefalcon-panel service, bf, bfu, bf-panel"
    echo -e "  Keeps   : All installed standalone tools (Essentials, WARP, VPNs)"
    echo ""
    ans=""
    read -rp "Uninstall BlueFalcon Server Suite & Web Panel? [y/N]: " ans </dev/tty || true
    case "${ans}" in
        [Yy]|[Yy][Ee][Ss]) ;;
        *) exit 0 ;;
    esac
fi

if command -v systemctl >/dev/null 2>&1; then
    systemctl stop "${SERVICE_NAME}" 2>/dev/null || true
    systemctl disable "${SERVICE_NAME}" 2>/dev/null || true
    rm -f "${SERVICE_FILE}"
    systemctl daemon-reload 2>/dev/null || true
fi

rm -f "${BIN_BF}" "${BIN_PANEL}"
if [[ -L "${BIN_BFU}" && "$(readlink -f "${BIN_BFU}")" == "${INSTALL_DIR}/"* ]]; then
    rm -f "${BIN_BFU}"
fi
if [[ -L "${LEGACY_PANEL_LINK}" ]]; then
    rm -f "${LEGACY_PANEL_LINK}"
fi
rm -rf "${INSTALL_DIR}"

echo -e "\n${GREEN}[✔] BlueFalcon Server Suite uninstalled.${NC}\n"
