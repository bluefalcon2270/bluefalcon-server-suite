#!/usr/bin/env bash
# ==============================================================================
# BlueFalcon Server Suite — Thin Hub Installer
# Version: v9.1
# Install Path: /opt/bluefalcon/suite
# Global Shortcut: bf (legacy alias: bfu)
# ==============================================================================

set -uo pipefail

readonly SUITE_REPO="https://github.com/bluefalcon2270/bluefalcon-server-suite.git"
readonly INSTALL_DIR="/opt/bluefalcon/suite"
readonly LEGACY_DIR="/opt/bluefalcon-server-suite"
readonly BIN_BF="/usr/local/bin/bf"
readonly BIN_BFU="/usr/local/bin/bfu"
readonly FALLBACK_VERSION="v9.1"

# --- Colors ---
readonly GREEN='\033[0;32m'
readonly RED='\033[0;31m'
readonly YELLOW='\033[1;33m'
readonly BOLD_BLUE='\033[1;34m'
readonly CYAN='\033[0;36m'
readonly BOLD='\033[1m'
readonly NC='\033[0m'

# --- TTY Safety Trap (Rule 11) ---
has_tty() {
    ( exec 3<>/dev/tty ) 2>/dev/null
}

restore_tty() {
    tput cnorm 2>/dev/null || true
    { stty sane </dev/tty; } 2>/dev/null || true
}
trap restore_tty EXIT
trap 'restore_tty; echo -e "\n${YELLOW}[!] Installation cancelled.${NC}"; exit 130' INT TERM

# --- Preflight Checks ---
if [[ "${EUID}" -ne 0 ]]; then
    echo -e "${RED}[✖] This installer must be run as root (use sudo or log in as root).${NC}"
    exit 1
fi

check_os() {
    if [[ ! -f /etc/os-release ]]; then
        echo -e "${RED}[✖] Cannot detect operating system (/etc/os-release missing).${NC}"
        exit 1
    fi
    # shellcheck disable=SC1091
    . /etc/os-release
    if [[ "${ID:-}" == "ubuntu" && ("${VERSION_ID:-}" == "22.04" || "${VERSION_ID:-}" == "24.04") ]] || \
       [[ "${ID:-}" == "debian" && ("${VERSION_ID:-}" == "11" || "${VERSION_ID:-}" == "12" || "${VERSION_ID:-}" == "13") ]]; then
        echo -e "${GREEN}[✔]${NC} Detected supported OS: ${BOLD}${PRETTY_NAME:-${ID} ${VERSION_ID}}${NC}"
    else
        echo -e "${YELLOW}[!] Warning: Officially supported systems are Ubuntu 22.04/24.04 and Debian 11/12/13.${NC}"
        echo -e "${YELLOW}    Detected: ${PRETTY_NAME:-Unknown}. Continuing anyway...${NC}"
    fi
}

install_dependencies() {
    local missing=()
    command -v git >/dev/null 2>&1 || missing+=("git")
    command -v curl >/dev/null 2>&1 || missing+=("curl")

    if (( ${#missing[@]} > 0 )); then
        echo -e "${CYAN}[*]${NC} Installing required packages (${missing[*]})..."
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -y
        apt-get install -y "${missing[@]}"
    else
        echo -e "${GREEN}[✔]${NC} Core dependencies (git, curl) already installed."
    fi
}

sync_repository() {
    mkdir -p /opt/bluefalcon

    if [[ -d "${INSTALL_DIR}/.git" ]]; then
        echo -e "${CYAN}[*]${NC} Existing BlueFalcon Server Suite installation detected at ${INSTALL_DIR}."
        echo -e "${CYAN}[*]${NC} Updating to latest release..."
        git -C "${INSTALL_DIR}" fetch --all --prune
        git -C "${INSTALL_DIR}" reset --hard origin/main
    else
        if [[ -d "${INSTALL_DIR}" ]]; then
            echo -e "${YELLOW}[!]${NC} Removing incomplete directory at ${INSTALL_DIR}..."
            rm -rf "${INSTALL_DIR}"
        fi
        echo -e "${CYAN}[*]${NC} Cloning BlueFalcon Server Suite into ${INSTALL_DIR}..."
        git clone "${SUITE_REPO}" "${INSTALL_DIR}"
    fi
}

configure_shortcuts() {
    chmod +x "${INSTALL_DIR}/hub.sh" "${INSTALL_DIR}/install.sh"
    [[ -f "${INSTALL_DIR}/setup.sh" ]] && chmod +x "${INSTALL_DIR}/setup.sh"

    ln -sf "${INSTALL_DIR}/hub.sh" "${BIN_BF}"
    ln -sf "${INSTALL_DIR}/hub.sh" "${BIN_BFU}"
}

main() {
    echo ""
    echo -e "${BOLD_BLUE}========================================================${NC}"
    echo -e "${BOLD_BLUE}      🦅 BlueFalcon Server Suite — Hub Installer        ${NC}"
    echo -e "${BOLD_BLUE}========================================================${NC}"
    echo ""

    check_os
    install_dependencies
    sync_repository
    configure_shortcuts

    local installed_version="${FALLBACK_VERSION}"
    if [[ -f "${INSTALL_DIR}/VERSION" ]]; then
        installed_version="$(tr -d '[:space:]' < "${INSTALL_DIR}/VERSION")"
    fi

    echo ""
    echo -e "${GREEN}========================================================${NC}"
    echo -e "${GREEN}  ✔ BlueFalcon Server Suite (${installed_version}) installed!${NC}"
    echo -e "${GREEN}========================================================${NC}"
    echo -e "  Install path   : ${BOLD}${INSTALL_DIR}${NC}"
    echo -e "  Global command : ${BOLD}${CYAN}bf${NC}  (legacy alias: ${CYAN}bfu${NC})"
    echo ""

    if [[ -d "${LEGACY_DIR}" ]]; then
        echo -e "${YELLOW}[i] Note: Legacy v8.5 directory found at ${LEGACY_DIR}.${NC}"
        echo -e "${YELLOW}    It was left untouched so your existing configs/data stay safe.${NC}"
        echo ""
    fi

    if [[ "${BF_NO_LAUNCH:-0}" == "1" ]]; then
        echo -e "Run ${BOLD}${CYAN}bf${NC} anytime to open the BlueFalcon Server Suite Hub."
        return 0
    fi

    if has_tty; then
        local launch_choice=""
        read -rp "Launch BlueFalcon Server Suite Hub now? [Y/n]: " launch_choice </dev/tty || true
        case "${launch_choice:-Y}" in
            [Nn]*)
                echo -e "\nRun ${BOLD}${CYAN}bf${NC} anytime to open the Hub.\n"
                ;;
            *)
                exec "${BIN_BF}" </dev/tty
                ;;
        esac
    else
        echo -e "Run ${BOLD}${CYAN}bf${NC} anytime to open the Hub."
    fi
}

main "$@"
