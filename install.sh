#!/usr/bin/env bash
# ==============================================================================
# BlueFalcon Server Suite — Thin Hub Installer
# Version: v9.4
# Install Path: /opt/bluefalcon/suite
# Global Shortcut: bf (legacy alias: bfu)
# ==============================================================================

set -uo pipefail

readonly SUITE_REPO="https://github.com/bluefalcon2270/bluefalcon-server-suite.git"
readonly SUITE_VERSION_URL="https://raw.githubusercontent.com/bluefalcon2270/bluefalcon-server-suite/main/VERSION"
readonly INSTALL_DIR="/opt/bluefalcon/suite"
readonly BIN_BF="/usr/local/bin/bf"
readonly BIN_BFU="/usr/local/bin/bfu"
readonly FALLBACK_VERSION="v9.4"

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
trap 'restore_tty; echo -e "\n${YELLOW}[!] Cancelled.${NC}"; exit 130' INT TERM

if [[ "${EUID}" -ne 0 ]]; then
    echo -e "${RED}[✖] This installer must be run as root (use sudo or log in as root).${NC}"
    exit 1
fi

read_tty() {
    local prompt="$1"
    local __var="$2"
    local input=""
    if has_tty; then
        read -rp "${prompt}" input </dev/tty || true
    else
        read -rp "${prompt}" input || true
    fi
    printf -v "${__var}" '%s' "${input}"
}

fetch_latest_version() {
    local remote=""
    if command -v curl >/dev/null 2>&1; then
        remote="$(curl -fsSL --max-time 6 "${SUITE_VERSION_URL}" 2>/dev/null | tr -d '[:space:]' || true)"
    fi
    echo "${remote:-${FALLBACK_VERSION}}"
}

get_local_version() {
    if [[ -f "${INSTALL_DIR}/VERSION" ]]; then
        tr -d '[:space:]' < "${INSTALL_DIR}/VERSION"
    else
        echo ""
    fi
}

check_os() {
    if [[ ! -f /etc/os-release ]]; then
        echo -e "${RED}[✖] Cannot detect operating system (/etc/os-release missing).${NC}"
        exit 1
    fi
    # shellcheck disable=SC1091
    . /etc/os-release
    if [[ "${ID:-}" == "ubuntu" && ("${VERSION_ID:-}" == "22.04" || "${VERSION_ID:-}" == "24.04") ]] || \
       [[ "${ID:-}" == "debian" && ("${VERSION_ID:-}" == "11" || "${VERSION_ID:-}" == "12" || "${VERSION_ID:-}" == "13") ]]; then
        echo -e "${GREEN}[✔]${NC} ${PRETTY_NAME:-${ID} ${VERSION_ID}}"
    else
        echo -e "${YELLOW}[!] Officially supported: Ubuntu 22.04/24.04 & Debian 11/12/13. Continuing...${NC}"
    fi
}

install_dependencies() {
    local missing=()
    command -v git >/dev/null 2>&1 || missing+=("git")
    command -v curl >/dev/null 2>&1 || missing+=("curl")

    if (( ${#missing[@]} > 0 )); then
        echo -e "${CYAN}[*]${NC} Installing dependencies (${missing[*]})..."
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -y
        apt-get install -y "${missing[@]}"
    else
        echo -e "${GREEN}[✔]${NC} Core dependencies ready (git, curl)."
    fi
}

sync_repository() {
    mkdir -p /opt/bluefalcon
    if [[ -d "${INSTALL_DIR}/.git" ]]; then
        echo -e "${CYAN}[*]${NC} Updating ${INSTALL_DIR}..."
        git -C "${INSTALL_DIR}" fetch --all --prune
        git -C "${INSTALL_DIR}" reset --hard origin/main
    else
        [[ -d "${INSTALL_DIR}" ]] && rm -rf "${INSTALL_DIR}"
        echo -e "${CYAN}[*]${NC} Installing to ${INSTALL_DIR}..."
        git clone "${SUITE_REPO}" "${INSTALL_DIR}"
    fi
}

configure_shortcuts() {
    chmod +x "${INSTALL_DIR}/hub.sh" "${INSTALL_DIR}/install.sh"
    [[ -f "${INSTALL_DIR}/setup.sh" ]] && chmod +x "${INSTALL_DIR}/setup.sh"
    ln -sf "${INSTALL_DIR}/hub.sh" "${BIN_BF}"
    ln -sf "${INSTALL_DIR}/hub.sh" "${BIN_BFU}"
}

launch_hub() {
    if [[ "${BF_NO_LAUNCH:-0}" == "1" || "${BF_NON_INTERACTIVE:-0}" == "1" ]]; then
        return 0
    fi
    if has_tty; then
        exec "${BIN_BF}" </dev/tty
    fi
}

main() {
    local latest_ver local_ver is_installed=0
    latest_ver="$(fetch_latest_version)"
    local_ver="$(get_local_version)"
    if [[ -d "${INSTALL_DIR}/.git" && -x "${INSTALL_DIR}/hub.sh" ]]; then
        is_installed=1
    fi

    # Non-interactive path (e.g. Update Components / automation)
    if [[ "${BF_NON_INTERACTIVE:-0}" == "1" ]] || ! has_tty; then
        check_os
        install_dependencies
        sync_repository
        configure_shortcuts
        local ver
        ver="$(get_local_version)"
        echo -e "${GREEN}[✔]${NC} BlueFalcon Server Suite (${ver:-${latest_ver}}) ready. Command: ${CYAN}bf${NC}"
        return 0
    fi

    if [[ "${is_installed}" -eq 1 ]]; then
        # Case 1C: Already on latest version -> go straight to Main Menu
        if [[ -n "${local_ver}" && "${local_ver}" == "${latest_ver}" ]]; then
            configure_shortcuts
            launch_hub
            return 0
        fi

        # Case 1B: Newer version available on GitHub
        clear
        echo -e "${BOLD_BLUE}==================================================${NC}"
        echo -e "${BOLD_BLUE}       🦅 BlueFalcon Server Suite (${local_ver:-unknown})${NC}"
        echo -e "${BOLD_BLUE}==================================================${NC}"
        echo ""
        echo -e "  Status          : ${GREEN}Already installed${NC}"
        echo -e "  Current Version : ${BOLD}${local_ver:-unknown}${NC}"
        echo -e "  Latest Version  : ${CYAN}${BOLD}${latest_ver}${NC}"
        echo ""

        local upd=""
        read_tty "Update BlueFalcon Server Suite to ${latest_ver}? [Y/n]: " upd
        case "${upd:-Y}" in
            [Nn]*)
                launch_hub
                return 0
                ;;
        esac
    else
        # Case 1A: Fresh install
        clear
        echo -e "${BOLD_BLUE}==================================================${NC}"
        echo -e "${BOLD_BLUE}       🦅 BlueFalcon Server Suite (${latest_ver})${NC}"
        echo -e "${BOLD_BLUE}==================================================${NC}"
        echo ""
        echo -e "  Modular Linux VPS Hub (Panel, Essentials,"
        echo -e "  WARP, OpenVPN, WireGuard, Xray)"
        echo -e "  Command : ${CYAN}bf${NC}"
        echo -e "  Path    : ${INSTALL_DIR}"
        echo ""

        local ans=""
        read_tty "Install BlueFalcon Server Suite (${latest_ver})? [Y/n]: " ans
        case "${ans:-Y}" in
            [Nn]*)
                echo -e "\nCancelled."
                exit 0
                ;;
        esac
    fi

    echo ""
    check_os
    install_dependencies
    sync_repository
    configure_shortcuts

    local final_ver
    final_ver="$(get_local_version)"
    echo -e "${GREEN}[✔]${NC} Installed BlueFalcon Server Suite (${final_ver:-${latest_ver}})! Use '${CYAN}bf${NC}' anytime."
    sleep 1
    launch_hub
}

main "$@"
