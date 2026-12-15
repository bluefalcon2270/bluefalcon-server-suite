#!/usr/bin/env bash
# ==============================================================================
# BlueFalcon Server Suite — Thin Hub Launcher
# Version: v9.1
# Install Path: /opt/bluefalcon/suite
# Global Shortcut: bf (legacy alias: bfu)
# ==============================================================================

set -uo pipefail

# Resolve true directory even when executed via symlink (/usr/local/bin/bf)
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
readonly SCRIPT_DIR
readonly HUB_INSTALL_DIR="/opt/bluefalcon/suite"
readonly HUB_REPO_RAW="https://raw.githubusercontent.com/bluefalcon2270/bluefalcon-server-suite/main"
readonly GITHUB_ORG="bluefalcon2270"
readonly BIN_BF="/usr/local/bin/bf"
readonly BIN_BFU="/usr/local/bin/bfu"

if [[ -f "${SCRIPT_DIR}/VERSION" ]]; then
    BF_VERSION="$(tr -d '[:space:]' < "${SCRIPT_DIR}/VERSION")"
else
    BF_VERSION="v9.1"
fi
readonly BF_VERSION

# --- Colors ---
readonly GREEN='\033[0;32m'
readonly RED='\033[0;31m'
readonly YELLOW='\033[1;33m'
readonly BOLD_BLUE='\033[1;34m'
readonly CYAN='\033[0;36m'
readonly DIM='\033[2m'
readonly BOLD='\033[1m'
readonly NC='\033[0m'

# --- Unified Web Panel & Standalone Module Registry (Rule 9) ---
# Format: "Display Name|repo_slug|install_dir|shortcut|description"
readonly PANEL_ENTRY="Web Panel|bluefalcon-server-panel|/opt/bluefalcon/panel|bf-panel|Unified plugin-based Web Panel with Dashboard, Logs & + Module Store"

readonly -a MODULES=(
    "Server Essentials|bluefalcon-server-essentials|/opt/bluefalcon/essentials|bf-essentials|VPS prep, updates, Docker, SSH, BBR, Fail2Ban, UFW"
    "Server WARP|bluefalcon-server-warp|/opt/bluefalcon/warp|bf-warp|Cloudflare WARP/WARP+ routing with anti-lockout rules"
    "Server OpenVPN|bluefalcon-server-openvpn|/opt/bluefalcon/openvpn|bf-ovpn|Dedicated dual-stack OpenVPN server, CLI & Web Panel"
    "Server WireGuard|bluefalcon-server-wireguard|/opt/bluefalcon/wireguard|bf-wg|Dedicated dual-stack WireGuard server, QR & Web Panel"
)

# --- TTY Safety Trap (Rule 11) ---
has_tty() {
    ( exec 3<>/dev/tty ) 2>/dev/null
}

restore_tty() {
    tput cnorm 2>/dev/null || true
    { stty sane </dev/tty; } 2>/dev/null || true
}
trap restore_tty EXIT
trap 'restore_tty; echo -e "\n${YELLOW}[!] Interrupted. Returning cleanly.${NC}\n"; exit 130' INT TERM

# --- Helpers ---
require_root() {
    if [[ "${EUID}" -ne 0 ]]; then
        echo -e "${RED}[✖] Error: BlueFalcon Server Suite requires root privileges. Run with sudo or as root.${NC}"
        exit 1
    fi
}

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

pause_prompt() {
    restore_tty
    echo ""
    if has_tty; then
        read -n 1 -s -r -p "Press any key to continue..." </dev/tty || true
    else
        read -n 1 -s -r -p "Press any key to continue..." || true
    fi
    echo ""
}

parse_module() {
    local entry="$1"
    IFS='|' read -r MOD_NAME MOD_REPO MOD_DIR MOD_CMD MOD_DESC <<< "${entry}"
}

is_module_installed() {
    local mod_dir="$1"
    local mod_cmd="$2"
    [[ -x "/usr/local/bin/${mod_cmd}" ]] || command -v "${mod_cmd}" >/dev/null 2>&1 || [[ -d "${mod_dir}" && -f "${mod_dir}/install.sh" ]]
}

get_module_version() {
    local mod_dir="$1"
    if [[ -f "${mod_dir}/VERSION" ]]; then
        tr -d '[:space:]' < "${mod_dir}/VERSION"
    elif [[ -f "${mod_dir}/CHANGELOG.md" ]]; then
        local ver
        ver="$(grep -m1 -oE 'v[0-9]+\.[0-9]+' "${mod_dir}/CHANGELOG.md" 2>/dev/null || true)"
        echo "${ver:-installed}"
    else
        echo "installed"
    fi
}

print_status_table() {
    printf "  ${BOLD}%-3s %-18s %-15s %-24s${NC}\n" "#" "Component" "Shortcut" "Status"
    echo -e "  ${DIM}--------------------------------------------------------------${NC}"

    # Option 1: Unified Web Panel
    parse_module "${PANEL_ENTRY}"
    if is_module_installed "${MOD_DIR}" "${MOD_CMD}"; then
        local pver pstate=""
        pver="$(get_module_version "${MOD_DIR}")"
        if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet bluefalcon-panel 2>/dev/null; then
            pstate=" · Active"
        fi
        printf "  ${CYAN}%-3s${NC} ${BOLD}%-18s${NC} ${CYAN}%-15s${NC} ${GREEN}● Installed (%s%s)${NC}\n" \
            "1." "${MOD_NAME}" "${MOD_CMD}" "${pver}" "${pstate}"
    else
        printf "  ${CYAN}%-3s${NC} ${BOLD}%-18s${NC} ${DIM}%-15s${NC} ${YELLOW}○ Not Installed${NC}\n" \
            "1." "${MOD_NAME}" "${MOD_CMD}"
    fi

    echo -e "  ${DIM}--------------------------------------------------------------${NC}"

    # Options 2..N: Standalone Server Modules
    local idx=2
    for entry in "${MODULES[@]}"; do
        parse_module "${entry}"
        if is_module_installed "${MOD_DIR}" "${MOD_CMD}"; then
            local ver
            ver="$(get_module_version "${MOD_DIR}")"
            printf "  ${CYAN}%-3s${NC} %-18s ${CYAN}%-15s${NC} ${GREEN}● Installed (%s)${NC}\n" \
                "${idx}." "${MOD_NAME}" "${MOD_CMD}" "${ver}"
        else
            printf "  ${CYAN}%-3s${NC} %-18s ${DIM}%-15s${NC} ${YELLOW}○ Not Installed${NC}\n" \
                "${idx}." "${MOD_NAME}" "${MOD_CMD}"
        fi
        ((idx++))
    done
}

# --- Module Actions ---
install_or_update_module() {
    local mod_name="$1"
    local mod_repo="$2"
    local mod_dir="$3"
    local action_label="${4:-Installing}"
    local installer_url="https://raw.githubusercontent.com/${GITHUB_ORG}/${mod_repo}/main/install.sh"

    echo ""
    echo -e "${CYAN}[*]${NC} Checking ${BOLD}BlueFalcon ${mod_name}${NC} installer..."

    local http_code
    http_code="$(curl -sSLI -o /dev/null -w '%{http_code}' --max-time 10 "${installer_url}" 2>/dev/null || echo "000")"

    if [[ "${http_code}" == "200" ]]; then
        local tmp_script
        tmp_script="$(mktemp /tmp/bf-installer-XXXXXX.sh)"
        if curl -fsSL --max-time 30 "${installer_url}" -o "${tmp_script}"; then
            chmod +x "${tmp_script}"
            echo -e "${CYAN}[*]${NC} ${action_label} ${BOLD}BlueFalcon ${mod_name}${NC}..."
            echo ""
            if has_tty; then
                bash "${tmp_script}" </dev/tty
            else
                bash "${tmp_script}"
            fi
            local rc=$?
            rm -f "${tmp_script}"
            restore_tty
            if [[ ${rc} -ne 0 ]]; then
                echo -e "\n${YELLOW}[!] ${mod_name} installer exited with status ${rc}.${NC}"
            fi
            return ${rc}
        else
            rm -f "${tmp_script}"
            echo -e "${RED}[✖] Failed to download installer from ${installer_url}.${NC}"
            return 1
        fi
    elif [[ "${http_code}" == "404" ]]; then
        # If already cloned locally and updating, allow git update fallback
        if [[ "${action_label}" == "Updating" && -d "${mod_dir}/.git" ]]; then
            echo -e "${CYAN}[*]${NC} Updating local Git repository at ${mod_dir}..."
            git -C "${mod_dir}" fetch --all --prune
            git -C "${mod_dir}" reset --hard origin/main
            echo -e "${GREEN}[✔]${NC} ${mod_name} repository updated."
            return 0
        fi
        echo -e "${YELLOW}[!] BlueFalcon ${mod_name} installer is not published yet (v1.0 scaffold).${NC}"
        echo -e "    Repository: ${CYAN}https://github.com/${GITHUB_ORG}/${mod_repo}${NC}"
        return 1
    else
        echo -e "${RED}[✖] Unable to reach GitHub (HTTP ${http_code}). Check your internet connection.${NC}"
        return 1
    fi
}

launch_module() {
    local mod_name="$1"
    local mod_cmd="$2"

    if command -v "${mod_cmd}" >/dev/null 2>&1; then
        echo ""
        echo -e "${CYAN}[*]${NC} Launching ${BOLD}BlueFalcon ${mod_name}${NC} (${CYAN}${mod_cmd}${NC})..."
        if has_tty; then
            "${mod_cmd}" </dev/tty
        else
            "${mod_cmd}"
        fi
        restore_tty
    else
        echo -e "${RED}[✖] Command '${mod_cmd}' not found in PATH.${NC}"
        pause_prompt
    fi
}

uninstall_module() {
    local mod_name="$1"
    local mod_dir="$2"
    local mod_cmd="$3"

    echo ""
    echo -e "${YELLOW}[!] WARNING: This will uninstall BlueFalcon ${mod_name}.${NC}"
    echo -e "    Install path : ${mod_dir}"
    echo -e "    Shortcut     : /usr/local/bin/${mod_cmd}"
    local confirm=""
    read_tty "Are you sure you want to continue? [y/N]: " confirm
    case "${confirm}" in
        [Yy]|[Yy][Ee][Ss])
            if [[ -x "${mod_dir}/uninstall.sh" ]]; then
                echo -e "${CYAN}[*]${NC} Running module uninstaller..."
                if has_tty; then
                    bash "${mod_dir}/uninstall.sh" </dev/tty
                else
                    bash "${mod_dir}/uninstall.sh"
                fi
                restore_tty
            else
                rm -f "/usr/local/bin/${mod_cmd}"
                rm -rf "${mod_dir}"
                echo -e "${GREEN}[✔]${NC} BlueFalcon ${mod_name} removed."
            fi
            ;;
        *)
            echo -e "${CYAN}[i]${NC} Uninstall cancelled."
            ;;
    esac
    pause_prompt
}

manage_module() {
    local entry="$1"
    parse_module "${entry}"

    if ! is_module_installed "${MOD_DIR}" "${MOD_CMD}"; then
        clear
        echo -e "${BOLD_BLUE}==============================================================${NC}"
        echo -e "${BOLD_BLUE}   🦅 BlueFalcon ${MOD_NAME}${NC}"
        echo -e "${BOLD_BLUE}==============================================================${NC}"
        echo ""
        echo -e "  ${DIM}${MOD_DESC}${NC}"
        echo -e "  Repository   : ${CYAN}https://github.com/${GITHUB_ORG}/${MOD_REPO}${NC}"
        echo -e "  Install path : ${MOD_DIR}"
        echo -e "  Shortcut     : ${CYAN}${MOD_CMD}${NC}"
        echo -e "  Status       : ${YELLOW}○ Not Installed${NC}"
        echo ""
        local ans=""
        read_tty "Install BlueFalcon ${MOD_NAME} now? [Y/n]: " ans
        case "${ans:-Y}" in
            [Nn]*)
                return 0
                ;;
            *)
                install_or_update_module "${MOD_NAME}" "${MOD_REPO}" "${MOD_DIR}" "Installing"
                pause_prompt
                ;;
        esac
        return 0
    fi

    while true; do
        local ver
        ver="$(get_module_version "${MOD_DIR}")"
        clear
        echo -e "${BOLD_BLUE}==============================================================${NC}"
        echo -e "${BOLD_BLUE}   🦅 BlueFalcon ${MOD_NAME} (${ver})${NC}"
        echo -e "${BOLD_BLUE}==============================================================${NC}"
        echo ""
        echo -e "  ${DIM}${MOD_DESC}${NC}"
        echo -e "  Install path : ${MOD_DIR}"
        echo -e "  Shortcut     : ${CYAN}${MOD_CMD}${NC}"
        echo ""
        echo -e "  ${CYAN}1.${NC} Launch ${MOD_NAME} (${CYAN}${MOD_CMD}${NC})"
        echo -e "  ${CYAN}2.${NC} Update ${MOD_NAME}"
        echo -e "  ${CYAN}3.${NC} Uninstall ${MOD_NAME}"
        echo -e "  ${CYAN}0.${NC} Back to Hub"
        echo ""

        local subchoice=""
        read_tty "Select option: " subchoice
        case "${subchoice}" in
            1)
                launch_module "${MOD_NAME}" "${MOD_CMD}"
                ;;
            2)
                install_or_update_module "${MOD_NAME}" "${MOD_REPO}" "${MOD_DIR}" "Updating"
                pause_prompt
                ;;
            3)
                uninstall_module "${MOD_NAME}" "${MOD_DIR}" "${MOD_CMD}"
                if ! is_module_installed "${MOD_DIR}" "${MOD_CMD}"; then
                    return 0
                fi
                ;;
            0|"")
                return 0
                ;;
            *)
                echo -e "\n${RED}[✖] Invalid option.${NC}"
                sleep 1
                ;;
        esac
    done
}

update_all_modules() {
    echo ""
    echo -e "${BOLD_BLUE}--- Updating Web Panel & All Installed Modules ---${NC}"
    local count=0

    parse_module "${PANEL_ENTRY}"
    if is_module_installed "${MOD_DIR}" "${MOD_CMD}"; then
        ((count++))
        install_or_update_module "${MOD_NAME}" "${MOD_REPO}" "${MOD_DIR}" "Updating" || true
    fi

    for entry in "${MODULES[@]}"; do
        parse_module "${entry}"
        if is_module_installed "${MOD_DIR}" "${MOD_CMD}"; then
            ((count++))
            install_or_update_module "${MOD_NAME}" "${MOD_REPO}" "${MOD_DIR}" "Updating" || true
        fi
    done

    if (( count == 0 )); then
        echo -e "${YELLOW}[i] No Web Panel or standalone modules are currently installed.${NC}"
    else
        echo -e "\n${GREEN}[✔] Finished checking ${count} installed component(s).${NC}"
    fi
    pause_prompt
}

update_hub() {
    echo ""
    echo -e "${CYAN}[*]${NC} Updating BlueFalcon Server Suite Hub..."
    if [[ -d "${HUB_INSTALL_DIR}/.git" ]]; then
        git -C "${HUB_INSTALL_DIR}" fetch --all --prune
        git -C "${HUB_INSTALL_DIR}" reset --hard origin/main
        chmod +x "${HUB_INSTALL_DIR}/hub.sh" "${HUB_INSTALL_DIR}/install.sh"
        [[ -f "${HUB_INSTALL_DIR}/setup.sh" ]] && chmod +x "${HUB_INSTALL_DIR}/setup.sh"
        ln -sf "${HUB_INSTALL_DIR}/hub.sh" "${BIN_BF}"
        ln -sf "${HUB_INSTALL_DIR}/hub.sh" "${BIN_BFU}"
        local new_ver
        new_ver="$(tr -d '[:space:]' < "${HUB_INSTALL_DIR}/VERSION" 2>/dev/null || echo "${BF_VERSION}")"
        echo -e "${GREEN}[✔]${NC} Hub updated to ${BOLD}${new_ver}${NC}."
        if [[ "${1:-interactive}" == "interactive" ]]; then
            pause_prompt
            if has_tty; then
                exec "${HUB_INSTALL_DIR}/hub.sh" </dev/tty
            else
                exec "${HUB_INSTALL_DIR}/hub.sh"
            fi
        fi
    else
        echo -e "${YELLOW}[!]${NC} Hub is not running from a Git install at ${HUB_INSTALL_DIR}. Running bootstrapper..."
        local tmp_script
        tmp_script="$(mktemp /tmp/bf-hub-update-XXXXXX.sh)"
        if curl -fsSL --max-time 30 "${HUB_REPO_RAW}/install.sh" -o "${tmp_script}"; then
            chmod +x "${tmp_script}"
            if has_tty; then
                BF_NO_LAUNCH=1 bash "${tmp_script}" </dev/tty
            else
                BF_NO_LAUNCH=1 bash "${tmp_script}"
            fi
            rm -f "${tmp_script}"
        else
            rm -f "${tmp_script}"
            echo -e "${RED}[✖] Failed to fetch Hub installer.${NC}"
        fi
        [[ "${1:-interactive}" == "interactive" ]] && pause_prompt
    fi
}

uninstall_hub() {
    echo ""
    echo -e "${YELLOW}[!] WARNING: This will remove the BlueFalcon Server Suite Hub (${HUB_INSTALL_DIR}, ${BIN_BF}, ${BIN_BFU}).${NC}"
    echo -e "${GREEN}[i] Your installed standalone modules under /opt/bluefalcon/<tool> will NOT be deleted.${NC}"
    local confirm=""
    read_tty "Uninstall BlueFalcon Server Suite Hub? [y/N]: " confirm
    case "${confirm}" in
        [Yy]|[Yy][Ee][Ss])
            [[ -L "${BIN_BF}" ]] && rm -f "${BIN_BF}"
            if [[ -L "${BIN_BFU}" && "$(readlink -f "${BIN_BFU}")" == "${HUB_INSTALL_DIR}/"* ]]; then
                rm -f "${BIN_BFU}"
            fi
            rm -rf "${HUB_INSTALL_DIR}"
            echo -e "\n${GREEN}[✔] BlueFalcon Server Suite Hub uninstalled cleanly.${NC}\n"
            exit 0
            ;;
        *)
            echo -e "${CYAN}[i]${NC} Uninstall cancelled."
            pause_prompt
            ;;
    esac
}

show_main_menu() {
    clear
    echo -e "${BOLD_BLUE}==============================================================${NC}"
    echo -e "${BOLD_BLUE}         🦅 BlueFalcon Server Suite Hub (${BF_VERSION})         ${NC}"
    echo -e "${BOLD_BLUE}==============================================================${NC}"
    echo ""
    print_status_table
    echo ""
    echo -e "  ${DIM}--------------------------------------------------------------${NC}"
    echo -e "  ${CYAN}6.${NC} Update All Installed Components"
    echo -e "  ${CYAN}7.${NC} Update Server Suite Hub"
    echo -e "  ${CYAN}8.${NC} Uninstall Server Suite Hub"
    echo -e "  ${CYAN}0.${NC} Exit"
    echo ""
}

show_help() {
    echo "BlueFalcon Server Suite Hub (${BF_VERSION})"
    echo ""
    echo "Usage: bf [command]"
    echo ""
    echo "Commands:"
    echo "  (no args)   Launch the interactive Server Suite Hub menu"
    echo "  status      Show installation status of all standalone modules"
    echo "  update      Update the Server Suite Hub to the latest version"
    echo "  version     Show installed Hub version"
    echo "  help        Show this help message"
}

main() {
    case "${1:-}" in
        version|-v|--version)
            echo "BlueFalcon Server Suite ${BF_VERSION}"
            exit 0
            ;;
        help|-h|--help)
            show_help
            exit 0
            ;;
        status)
            echo ""
            echo -e "${BOLD_BLUE}BlueFalcon Server Suite Hub (${BF_VERSION}) — Module Status${NC}"
            echo ""
            print_status_table
            echo ""
            exit 0
            ;;
        update)
            require_root
            update_hub "cli"
            exit 0
            ;;
        "")
            ;;
        *)
            echo -e "${RED}[✖] Unknown command: $1${NC}"
            echo ""
            show_help
            exit 1
            ;;
    esac

    require_root

    while true; do
        show_main_menu
        local choice=""
        read_tty "Select option [0-8]: " choice

        case "${choice}" in
            1) manage_module "${PANEL_ENTRY}" ;;
            2) manage_module "${MODULES[0]}" ;;
            3) manage_module "${MODULES[1]}" ;;
            4) manage_module "${MODULES[2]}" ;;
            5) manage_module "${MODULES[3]}" ;;
            6) update_all_modules ;;
            7) update_hub "interactive" ;;
            8) uninstall_hub ;;
            0)
                echo -e "\n${GREEN}[✔]${NC} Exiting BlueFalcon Server Suite Hub.\n"
                exit 0
                ;;
            *)
                echo -e "\n${RED}[✖] Invalid option.${NC}"
                sleep 1
                ;;
        esac
    done
}

main "$@"
