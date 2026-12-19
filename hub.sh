#!/usr/bin/env bash
# ==============================================================================
# BlueFalcon Server Suite — Hub Launcher (bf)
# Version: v10.0
# Install Path: /opt/bluefalcon/suite
# Global Shortcut: bf (legacy alias: bfu)
# ==============================================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
readonly SCRIPT_DIR
readonly HUB_INSTALL_DIR="/opt/bluefalcon/suite"
readonly GITHUB_ORG="bluefalcon2270"
readonly BIN_BF="/usr/local/bin/bf"
readonly BIN_BFU="/usr/local/bin/bfu"
readonly BIN_PANEL="/usr/local/bin/bf-panel"
readonly PANEL_SERVICE="bluefalcon-panel"

if [[ -f "${SCRIPT_DIR}/VERSION" ]]; then
    BF_VERSION="$(tr -d '[:space:]' < "${SCRIPT_DIR}/VERSION")"
else
    BF_VERSION="v10.0"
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

# --- Standalone Tool Registry (Web Panel is built into Server Suite) ---
# Format: "Display Name|repo_slug|install_dir|shortcut"
readonly -a COMPONENTS=(
    "Server Essentials|bluefalcon-server-essentials|/opt/bluefalcon/essentials|bf-essentials"
    "WARP Server|bluefalcon-warp-server|/opt/bluefalcon/warp|bf-warp"
    "OpenVPN Server|bluefalcon-openvpn-server|/opt/bluefalcon/openvpn|bf-ovpn"
    "WireGuard Server|bluefalcon-wireguard-server|/opt/bluefalcon/wireguard|bf-wg"
    "AmneziaWG Server|bluefalcon-amneziawg-server|/opt/bluefalcon/amneziawg|bf-awg"
    "Xray Server|bluefalcon-xray-server|/opt/bluefalcon/xray|bf-xray"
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
trap 'restore_tty; echo -e "\n${YELLOW}[!] Cancelled.${NC}\n"; exit 130' INT TERM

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

parse_component() {
    local entry="$1"
    IFS='|' read -r COMP_NAME COMP_REPO COMP_DIR COMP_CMD <<< "${entry}"
}

is_installed() {
    local dir="$1"
    local cmd="$2"
    [[ -x "/usr/local/bin/${cmd}" ]] || command -v "${cmd}" >/dev/null 2>&1 || [[ -d "${dir}" && -f "${dir}/install.sh" ]]
}

get_version() {
    local dir="$1"
    if [[ -f "${dir}/VERSION" ]]; then
        tr -d '[:space:]' < "${dir}/VERSION"
    else
        echo "installed"
    fi
}

# --- Direct Delegation for Options 1-5 (Zero Wrapper Sub-Menu!) ---
open_or_install_component() {
    local entry="$1"
    parse_component "${entry}"

    if is_installed "${COMP_DIR}" "${COMP_CMD}"; then
        if command -v "${COMP_CMD}" >/dev/null 2>&1; then
            if has_tty; then
                "${COMP_CMD}" </dev/tty
            else
                "${COMP_CMD}"
            fi
            restore_tty
            return 0
        fi
    fi

    # Not installed -> delegate directly to the standalone repo's install.sh
    local url="https://raw.githubusercontent.com/${GITHUB_ORG}/${COMP_REPO}/main/install.sh"
    local http_code
    http_code="$(curl -sSLI -o /dev/null -w '%{http_code}' --max-time 10 "${url}" 2>/dev/null || echo "000")"

    if [[ "${http_code}" == "200" ]]; then
        local tmp_script
        tmp_script="$(mktemp /tmp/bf-installer-XXXXXX.sh)"
        if curl -fsSL --max-time 30 "${url}" -o "${tmp_script}"; then
            chmod +x "${tmp_script}"
            if has_tty; then
                bash "${tmp_script}" </dev/tty
            else
                bash "${tmp_script}"
            fi
            rm -f "${tmp_script}"
            restore_tty
        else
            rm -f "${tmp_script}"
            echo -e "\n${RED}[✖] Failed to download ${COMP_NAME} installer.${NC}"
            pause_prompt
        fi
    elif [[ "${http_code}" == "404" ]]; then
        echo -e "\n${YELLOW}[!] BlueFalcon ${COMP_NAME} installer is not published yet.${NC}"
        pause_prompt
    else
        echo -e "\n${RED}[✖] Unable to reach GitHub (HTTP ${http_code}).${NC}"
        pause_prompt
    fi
}

# --- Built-in Web Panel Manager (cli.sh) ---
open_web_panel_cli() {
    local panel_cli="${SCRIPT_DIR}/cli.sh"
    if [[ -x "${panel_cli}" ]]; then
        if has_tty; then
            "${panel_cli}" </dev/tty
        else
            "${panel_cli}"
        fi
        restore_tty
    elif command -v "${BIN_PANEL}" >/dev/null 2>&1; then
        if has_tty; then
            "${BIN_PANEL}" </dev/tty
        else
            "${BIN_PANEL}"
        fi
        restore_tty
    else
        echo -e "\n${RED}[✖] Web Panel CLI not found. Re-run Server Suite installer.${NC}"
        pause_prompt
    fi
}

# --- Update Helpers (Suite Settings -> Update Components) ---
update_suite_silent() {
    echo -e "  ${CYAN}[*]${NC} Updating ${BOLD}Server Suite & Web Panel${NC}..."
    local url="https://raw.githubusercontent.com/${GITHUB_ORG}/bluefalcon-server-suite/main/install.sh"
    local tmp_script
    tmp_script="$(mktemp /tmp/bf-suite-upd-XXXXXX.sh)"
    if curl -fsSL --max-time 30 "${url}" -o "${tmp_script}"; then
        chmod +x "${tmp_script}"
        BF_NO_LAUNCH=1 BF_NON_INTERACTIVE=1 bash "${tmp_script}"
        local rc=$?
        rm -f "${tmp_script}"
        if [[ ${rc} -eq 0 ]]; then
            local nv
            nv="$(get_version "${HUB_INSTALL_DIR}")"
            echo -e "  ${GREEN}[✔]${NC} Server Suite updated (${nv})."
            SUITE_UPDATED=1
            return 0
        fi
    else
        rm -f "${tmp_script}"
    fi
    echo -e "  ${RED}[✖]${NC} Server Suite update failed."
    return 1
}

update_single_component() {
    local entry="$1"
    parse_component "${entry}"
    if ! is_installed "${COMP_DIR}" "${COMP_CMD}"; then
        printf "  [*] %-26s ${YELLOW}[Skipped · Not Installed]${NC}\n" "${COMP_NAME}"
        return 0
    fi

    echo -e "  ${CYAN}[*]${NC} Updating ${BOLD}${COMP_NAME}${NC}..."
    local url="https://raw.githubusercontent.com/${GITHUB_ORG}/${COMP_REPO}/main/install.sh"
    local tmp_script
    tmp_script="$(mktemp /tmp/bf-upd-XXXXXX.sh)"
    if curl -fsSL --max-time 30 "${url}" -o "${tmp_script}"; then
        chmod +x "${tmp_script}"
        BF_NO_LAUNCH=1 BF_NON_INTERACTIVE=1 bash "${tmp_script}"
        local rc=$?
        rm -f "${tmp_script}"
        if [[ ${rc} -eq 0 ]]; then
            local nv
            nv="$(get_version "${COMP_DIR}")"
            echo -e "  ${GREEN}[✔]${NC} ${COMP_NAME} updated (${nv})."
        else
            echo -e "  ${RED}[✖]${NC} ${COMP_NAME} update failed (exit ${rc})."
        fi
    else
        rm -f "${tmp_script}"
        echo -e "  ${RED}[✖]${NC} Failed to fetch ${COMP_NAME} installer."
    fi
}

menu_update_components() {
    while true; do
        clear
        echo -e "${BOLD_BLUE}==================================================${NC}"
        echo -e "${BOLD_BLUE}                Update Components                 ${NC}"
        echo -e "${BOLD_BLUE}==================================================${NC}"
        echo ""
        printf "  ${CYAN}1.${NC} %-21s ${GREEN}[%s]${NC}\n" "Server Suite" "${BF_VERSION}"

        local idx=2
        for entry in "${COMPONENTS[@]}"; do
            parse_component "${entry}"
            if is_installed "${COMP_DIR}" "${COMP_CMD}"; then
                local ver
                ver="$(get_version "${COMP_DIR}")"
                printf "  ${CYAN}%d.${NC} %-21s ${GREEN}[%s]${NC}\n" "${idx}" "${COMP_NAME}" "${ver}"
            else
                printf "  ${CYAN}%d.${NC} %-21s ${RED}[x]${NC}\n" "${idx}" "${COMP_NAME}"
            fi
            ((idx++))
        done

        echo -e "  ${CYAN}A.${NC} Update All Installed"
        echo -e "  ${CYAN}0.${NC} Back"
        echo ""

        local sel=""
        read_tty "Select option (e.g. 1, 1,2,3, A, or 0): " sel
        sel="$(printf '%s' "${sel}" | tr -d '[:space:]')"

        [[ -z "${sel}" || "${sel}" == "0" ]] && return 0

        SUITE_UPDATED=0
        echo ""
        if [[ "${sel,,}" == "a" || "${sel,,}" == "all" ]]; then
            update_suite_silent
            for entry in "${COMPONENTS[@]}"; do
                update_single_component "${entry}"
            done
        else
            local IFS=','
            local -a picks=()
            read -ra picks <<< "${sel}"
            local any_valid=0
            local item
            for item in "${picks[@]}"; do
                case "${item}" in
                    1) any_valid=1; update_suite_silent ;;
                    2) any_valid=1; update_single_component "${COMPONENTS[0]}" ;;
                    3) any_valid=1; update_single_component "${COMPONENTS[1]}" ;;
                    4) any_valid=1; update_single_component "${COMPONENTS[2]}" ;;
                    5) any_valid=1; update_single_component "${COMPONENTS[3]}" ;;
                    6) any_valid=1; update_single_component "${COMPONENTS[4]}" ;;
                    7) any_valid=1; update_single_component "${COMPONENTS[5]}" ;;
                    *)
                        echo -e "  ${YELLOW}[!] Ignored invalid selection: '${item}'${NC}"
                        ;;
                esac
            done
            if [[ "${any_valid}" -eq 0 ]]; then
                sleep 1
                continue
            fi
        fi

        pause_prompt
        if [[ "${SUITE_UPDATED}" -eq 1 ]]; then
            if has_tty; then
                exec "${HUB_INSTALL_DIR}/hub.sh" </dev/tty
            else
                exec "${HUB_INSTALL_DIR}/hub.sh"
            fi
        fi
    done
}

menu_uninstall_suite() {
    if [[ -x "${HUB_INSTALL_DIR}/uninstall.sh" ]]; then
        if has_tty; then
            bash "${HUB_INSTALL_DIR}/uninstall.sh" </dev/tty
        else
            bash "${HUB_INSTALL_DIR}/uninstall.sh"
        fi
        [[ ! -d "${HUB_INSTALL_DIR}" ]] && exit 0
        return 0
    fi
    echo -e "\n${RED}[✖] Uninstaller not found.${NC}"
    pause_prompt
}

menu_report_bug() {
    clear
    local out_file="/tmp/bluefalcon-diagnostics.txt"
    local os_pretty="Unknown"
    if [[ -f /etc/os-release ]]; then
        os_pretty="$(. /etc/os-release && echo "${PRETTY_NAME:-${ID} ${VERSION_ID}}")"
        if [[ -f /etc/debian_version ]]; then
            local dv
            dv="$(tr -d '[:space:]' < /etc/debian_version)"
            [[ "${os_pretty}" == *Debian* && "${dv}" =~ ^[0-9] ]] && os_pretty="Debian ${dv}"
        fi
    fi

    {
        echo "### System & BlueFalcon Diagnostics"
        echo "- OS / Distro  : ${os_pretty}"
        echo "- Kernel / Arch: $(uname -sr) ($(uname -m))"
        echo "- Suite Version: ${BF_VERSION}"
        echo ""
        echo "### Installed Modules"
        for entry in "${COMPONENTS[@]}"; do
            parse_component "${entry}"
            if is_installed "${COMP_DIR}" "${COMP_CMD}"; then
                echo "- ${COMP_NAME}: $(get_version "${COMP_DIR}")"
            else
                echo "- ${COMP_NAME}: not installed"
            fi
        done
        echo ""
        echo "### Service Status"
        if command -v systemctl >/dev/null 2>&1; then
            local svc st
            for svc in bluefalcon-panel openvpn-server@server wg-quick@wg0 bluefalcon-amneziawg wg-quick@wgcf x-ui fail2ban; do
                st="$(systemctl is-active "${svc}" 2>/dev/null || echo 'inactive')"
                echo "- ${svc}: ${st}"
            done
        fi
        if command -v ufw >/dev/null 2>&1; then
            echo "- ufw: $(ufw status 2>/dev/null | head -n 1)"
        fi
        if command -v journalctl >/dev/null 2>&1; then
            echo ""
            echo "### Recent Panel Logs (Sanitized)"
            echo '```text'
            journalctl -u bluefalcon-panel -n 15 --no-pager 2>/dev/null \
                | sed -E 's/(password|passwd|license_key|privatekey|secret|token)[[:space:]]*[:=][[:space:]]*[^[:space:]]+/\1=***/Ig' || true
            echo '```'
        fi
    } > "${out_file}"

    echo -e "${BOLD_BLUE}==================================================${NC}"
    echo -e "${BOLD_BLUE}            Report a Bug (Diagnostics)            ${NC}"
    echo -e "${BOLD_BLUE}==================================================${NC}"
    echo ""
    cat "${out_file}"
    echo ""
    echo -e "--------------------------------------------------"
    echo -e "  Saved to   : ${CYAN}${out_file}${NC}"
    echo -e "  Report URL : ${CYAN}https://github.com/${GITHUB_ORG}/bluefalcon-server-suite/issues/new?labels=bug${NC}"
    echo -e "  ${DIM}Copy the summary above and paste it into a new GitHub Issue.${NC}"
    pause_prompt
}

menu_suite_settings() {
    while true; do
        clear
        echo -e "${BOLD_BLUE}==================================================${NC}"
        echo -e "${BOLD_BLUE}             ⚙️ Suite Settings (${BF_VERSION})             ${NC}"
        echo -e "${BOLD_BLUE}==================================================${NC}"
        echo ""
        echo -e "  ${CYAN}1.${NC} Update Components"
        echo -e "  ${CYAN}2.${NC} Report a Bug (Diagnostics)"
        echo -e "  ${CYAN}3.${NC} Uninstall Server Suite"
        echo -e "  ${CYAN}0.${NC} Back"
        echo ""

        local choice=""
        read_tty "Select option [0-3]: " choice
        case "${choice}" in
            1) menu_update_components ;;
            2) menu_report_bug ;;
            3) menu_uninstall_suite ;;
            0|"") return 0 ;;
            *) echo -e "\n${RED}[✖] Invalid option.${NC}"; sleep 1 ;;
        esac
    done
}

# --- Main Menu & Status ---
print_status_lines() {
    if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet "${PANEL_SERVICE}" 2>/dev/null; then
        printf "  ${CYAN}1.${NC} %-21s ${GREEN}[Running]${NC}\n" "Web Panel"
    else
        printf "  ${CYAN}1.${NC} %-21s ${YELLOW}[Stopped]${NC}\n" "Web Panel"
    fi
    local idx=2
    for entry in "${COMPONENTS[@]}"; do
        parse_component "${entry}"
        if is_installed "${COMP_DIR}" "${COMP_CMD}"; then
            printf "  ${CYAN}%d.${NC} %-21s ${GREEN}[Installed]${NC}\n" "${idx}" "${COMP_NAME}"
        else
            printf "  ${CYAN}%d.${NC} %-21s ${RED}[x]${NC}\n" "${idx}" "${COMP_NAME}"
        fi
        ((idx++))
    done
}

show_main_menu() {
    clear
    echo -e "${BOLD_BLUE}==================================================${NC}"
    echo -e "${BOLD_BLUE}       🦅 BlueFalcon Server Suite (${BF_VERSION})       ${NC}"
    echo -e "${BOLD_BLUE}==================================================${NC}"
    echo ""
    print_status_lines
    echo -e "  ${CYAN}8.${NC} Suite Settings"
    echo -e "  ${CYAN}0.${NC} Exit"
    echo ""
}

show_help() {
    echo "BlueFalcon Server Suite (${BF_VERSION})"
    echo ""
    echo "Usage: bf [command]"
    echo ""
    echo "Commands:"
    echo "  (no args)   Open the interactive Server Suite menu"
    echo "  status      Show installed status of all components"
    echo "  update      Update the Server Suite Hub"
    echo "  version     Show installed Suite version"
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
            echo -e "${BOLD_BLUE}==================================================${NC}"
            echo -e "${BOLD_BLUE}       🦅 BlueFalcon Server Suite (${BF_VERSION})       ${NC}"
            echo -e "${BOLD_BLUE}==================================================${NC}"
            echo ""
            print_status_lines
            echo ""
            exit 0
            ;;
        update)
            require_root
            update_suite_silent
            exit $?
            ;;
        "") ;;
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
            1) open_web_panel_cli ;;
            2) open_or_install_component "${COMPONENTS[0]}" ;;
            3) open_or_install_component "${COMPONENTS[1]}" ;;
            4) open_or_install_component "${COMPONENTS[2]}" ;;
            5) open_or_install_component "${COMPONENTS[3]}" ;;
            6) open_or_install_component "${COMPONENTS[4]}" ;;
            7) open_or_install_component "${COMPONENTS[5]}" ;;
            8) menu_suite_settings ;;
            0)
                echo -e "\nBye! Run '${CYAN}bf${NC}' anytime.\n"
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
