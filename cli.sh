#!/usr/bin/env bash
# ==============================================================================
# BlueFalcon Server Suite — Web Panel CLI Manager (bf-panel)
# Version: v10.0
# Install Path: /opt/bluefalcon/suite
# Global Shortcut: bf-panel
# ==============================================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
readonly SCRIPT_DIR
readonly INSTALL_DIR="/opt/bluefalcon/suite"
readonly SERVICE_NAME="bluefalcon-panel"
readonly SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}.service"
readonly PANEL_VERSION_URL="https://raw.githubusercontent.com/bluefalcon2270/bluefalcon-server-suite/main/VERSION"

if [[ -f "${SCRIPT_DIR}/VERSION" ]]; then
    PANEL_VERSION="$(tr -d '[:space:]' < "${SCRIPT_DIR}/VERSION")"
else
    PANEL_VERSION="v10.0"
fi
readonly PANEL_VERSION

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
trap 'restore_tty; echo -e "\n${YELLOW}[!] Cancelled.${NC}\n"; exit 130' INT TERM

require_root() {
    if [[ "${EUID}" -ne 0 ]]; then
        echo -e "${RED}[✖] Error: bf-panel requires root privileges. Run with sudo or as root.${NC}"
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

get_panel_port() {
    local py="${INSTALL_DIR}/.venv/bin/python"
    if [[ -x "${py}" ]]; then
        (cd "${INSTALL_DIR}" && "${py}" -m app.cli_helper get-port 2>/dev/null) || echo "2020"
    else
        echo "2020"
    fi
}

get_panel_user() {
    local py="${INSTALL_DIR}/.venv/bin/python"
    if [[ -x "${py}" ]]; then
        (cd "${INSTALL_DIR}" && "${py}" -m app.cli_helper get-user 2>/dev/null) || echo ""
    else
        echo ""
    fi
}

detect_public_ip() {
    # Bind to the native main-table interface so Cloudflare WARP never masks the real VPS IP
    local eth="" ip=""
    if command -v ip >/dev/null 2>&1; then
        eth="$(ip -4 route show table main 2>/dev/null | awk '/^default/ {for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')"
    fi
    if [[ -n "${eth}" ]]; then
        ip="$(curl --interface "${eth}" -4 -fsSL --max-time 4 https://api.ipify.org 2>/dev/null || curl --interface "${eth}" -4 -fsSL --max-time 4 https://ifconfig.me 2>/dev/null || true)"
        if [[ -z "${ip}" ]]; then
            ip="$(ip -4 addr show dev "${eth}" scope global 2>/dev/null | awk '/inet / {print $2}' | cut -d/ -f1 | head -n 1)"
        fi
    fi
    if [[ -z "${ip}" ]]; then
        ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
    fi
    echo "${ip:-YOUR_SERVER_IP}"
}

get_service_status() {
    if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet "${SERVICE_NAME}" 2>/dev/null; then
        echo "active"
    else
        echo "inactive"
    fi
}

count_plugins() {
    local count=0
    local p
    for p in /opt/bluefalcon/*/panel_plugin/manifest.json; do
        [[ -f "$p" ]] && ((count++))
    done
    echo "${count}"
}

get_panel_url() {
    local port ip py ssl_raw ssl_en ssl_dom ssl_cert ssl_key secret_path base_url
    port="$(get_panel_port)"
    py="${INSTALL_DIR}/.venv/bin/python"
    secret_path=""
    base_url=""
    if [[ -x "${py}" ]]; then
        secret_path="$(cd "${INSTALL_DIR}" && "${py}" -m app.cli_helper get-secret-path 2>/dev/null || true)"
        ssl_raw="$(cd "${INSTALL_DIR}" && "${py}" -m app.cli_helper get-ssl 2>/dev/null || echo '0|||')"
        IFS='|' read -r ssl_en ssl_dom ssl_cert ssl_key <<< "${ssl_raw}"
        if [[ "${ssl_en}" == "1" && -n "${ssl_dom}" && -f "${ssl_cert}" ]]; then
            base_url="https://${ssl_dom}:${port}"
        fi
    fi
    if [[ -z "${base_url}" ]]; then
        ip="$(detect_public_ip)"
        base_url="http://${ip}:${port}"
    fi
    if [[ -n "${secret_path}" ]]; then
        echo "${base_url}/${secret_path}"
    else
        echo "${base_url}"
    fi
}

print_status_summary() {
    local state url plugins
    state="$(get_service_status)"
    url="$(get_panel_url)"
    plugins="$(count_plugins)"

    if [[ "${state}" == "active" ]]; then
        echo -e "  Status  : ${GREEN}[Running]${NC}"
    else
        echo -e "  Status  : ${RED}[Stopped]${NC}"
    fi
    echo -e "  URL     : ${CYAN}${url}${NC}"
    echo -e "  Plugins : ${BOLD}${plugins} loaded${NC}"
}

toggle_service() {
    if [[ "$(get_service_status)" == "active" ]]; then
        systemctl stop "${SERVICE_NAME}"
        echo -e "\n${YELLOW}[!] BlueFalcon Server Panel stopped.${NC}"
    else
        systemctl start "${SERVICE_NAME}"
        sleep 1
        if systemctl is-active --quiet "${SERVICE_NAME}"; then
            echo -e "\n${GREEN}[✔] BlueFalcon Server Panel started.${NC}"
        else
            echo -e "\n${RED}[✖] Failed to start ${SERVICE_NAME}. Recent logs:${NC}"
            journalctl -u "${SERVICE_NAME}" -n 20 --no-pager || true
        fi
    fi
    pause_prompt
}

change_port() {
    clear
    local current_port new_port=""
    current_port="$(get_panel_port)"

    echo -e "${BOLD_BLUE}==================================================${NC}"
    echo -e "${BOLD_BLUE}                Change Panel Port                 ${NC}"
    echo -e "${BOLD_BLUE}==================================================${NC}"
    echo ""

    local py="${INSTALL_DIR}/.venv/bin/python"
    while true; do
        read_tty "Enter New Port (Current: ${current_port}, 0 to cancel): " new_port
        if [[ "${new_port}" == "0" || -z "${new_port}" ]]; then
            return 0
        elif [[ "${new_port}" =~ ^[0-9]+$ ]] && (( new_port >= 1024 && new_port <= 65535 )); then
            local conflict=""
            conflict="$(cd "${INSTALL_DIR}" && "${py}" -m app.cli_helper check-port "${new_port}" "${current_port}" 2>/dev/null || true)"
            if [[ -n "${conflict}" ]]; then
                echo -e "${RED}[✖] ${conflict}${NC}"
                continue
            fi
            break
        else
            echo -e "${RED}[✖] Invalid port. Must be between 1024 and 65535.${NC}"
        fi
    done

    (cd "${INSTALL_DIR}" && "${py}" -m app.cli_helper set-port "${new_port}")

    if [[ -f "${SERVICE_FILE}" ]]; then
        sed -i -E "s|(--bind 0\.0\.0\.0:)[0-9]+|\1${new_port}|g" "${SERVICE_FILE}"
        sed -i -E "s|(BF_PANEL_PORT=)[0-9]+|\1${new_port}|g" "${SERVICE_FILE}"
    fi

    if command -v ufw >/dev/null 2>&1; then
        ufw allow "${new_port}/tcp" >/dev/null 2>&1 || true
    fi

    systemctl daemon-reload
    systemctl restart "${SERVICE_NAME}"
    echo -e "\n${GREEN}[✔] Panel port updated to ${BOLD}${new_port}${NC} and service restarted."
    pause_prompt
}

change_credentials() {
    clear
    local current_user new_user="" new_pass=""
    current_user="$(get_panel_user)"

    echo -e "${BOLD_BLUE}==================================================${NC}"
    echo -e "${BOLD_BLUE}            Change Username & Password            ${NC}"
    echo -e "${BOLD_BLUE}==================================================${NC}"
    echo ""

    if [[ -z "${current_user}" ]]; then
        read_tty "Enter New Username [default: admin]: " new_user
        new_user="${new_user:-admin}"
        read_tty "Enter New Password [default: admin]: " new_pass
        new_pass="${new_pass:-admin}"
    else
        read_tty "Enter New Username [Current: ${current_user}]: " new_user
        new_user="${new_user:-${current_user}}"
        while true; do
            if has_tty; then
                read -rsp "Enter New Password [Current: (hidden)]: " new_pass </dev/tty || true
            else
                read -rsp "Enter New Password [Current: (hidden)]: " new_pass || true
            fi
            echo ""
            if [[ -n "${new_pass}" ]]; then
                break
            fi
            echo -e "${RED}[✖] Password cannot be empty.${NC}"
        done
    fi

    local py="${INSTALL_DIR}/.venv/bin/python"
    if (cd "${INSTALL_DIR}" && "${py}" -m app.cli_helper set-admin "${new_user}" "${new_pass}"); then
        echo -e "\n${GREEN}[✔] Credentials updated for '${new_user}'.${NC}"
    else
        echo -e "\n${RED}[✖] Failed to update credentials.${NC}"
    fi
    pause_prompt
}

view_logs() {
    clear
    echo -e "${BOLD_BLUE}==================================================${NC}"
    echo -e "${BOLD_BLUE}                Panel Service Logs                ${NC}"
    echo -e "${BOLD_BLUE}==================================================${NC}"
    echo ""
    journalctl -u "${SERVICE_NAME}" -n 40 --no-pager 2>/dev/null || echo "journalctl unavailable."
    pause_prompt
}

update_panel() {
    clear
    local latest_ver=""
    latest_ver="$(curl -fsSL --max-time 6 "${PANEL_VERSION_URL}" 2>/dev/null | tr -d '[:space:]' || true)"
    latest_ver="${latest_ver:-${PANEL_VERSION}}"

    echo -e "${BOLD_BLUE}==================================================${NC}"
    echo -e "${BOLD_BLUE}       🦅 BlueFalcon Server Panel (${PANEL_VERSION})       ${NC}"
    echo -e "${BOLD_BLUE}==================================================${NC}"
    echo ""

    if [[ "${PANEL_VERSION}" == "${latest_ver}" ]]; then
        echo -e "  Status          : ${GREEN}Up to date${NC}"
        echo -e "  Current Version : ${BOLD}${PANEL_VERSION}${NC}"
        echo -e "  Latest Version  : ${BOLD}${latest_ver}${NC}"
        pause_prompt
        return 0
    fi

    echo -e "  Status          : ${GREEN}Already installed${NC}"
    echo -e "  Current Version : ${BOLD}${PANEL_VERSION}${NC}"
    echo -e "  Latest Version  : ${CYAN}${BOLD}${latest_ver}${NC}"
    echo ""

    local upd=""
    read_tty "Update BlueFalcon Server Suite & Web Panel to ${latest_ver}? [Y/n]: " upd
    case "${upd:-Y}" in
        [Nn]*) return 0 ;;
        *)
            echo ""
            BF_NO_LAUNCH=1 BF_NON_INTERACTIVE=1 bash "${INSTALL_DIR}/install.sh"
            pause_prompt
            if has_tty; then
                exec "${INSTALL_DIR}/cli.sh" </dev/tty
            else
                exec "${INSTALL_DIR}/cli.sh"
            fi
            ;;
    esac
}

show_help() {
    echo "BlueFalcon Server Panel (${PANEL_VERSION})"
    echo ""
    echo "Usage: bf-panel [command]"
    echo ""
    echo "Commands:"
    echo "  (no args)         Open interactive Panel management menu"
    echo "  status            Show service status, URL & loaded plugin count"
    echo "  url               Print the Web Panel access URL (including secret path if set)"
    echo "  restart           Restart the bluefalcon-panel service"
    echo "  reset-secret-url  Disable Secret Panel URL and restore root login"
    echo "  disable-2fa       Disable 2-Step Login (TOTP 2FA)"
    echo "  clear-lockouts    Unblock all IPs locked by failed login attempts"
    echo "  version           Show installed Panel version"
    echo "  help              Show this help message"
}

security_recovery() {
    local py="${INSTALL_DIR}/.venv/bin/python"
    while true; do
        clear
        local cur_secret=""
        if [[ -x "${py}" ]]; then
            cur_secret="$(cd "${INSTALL_DIR}" && "${py}" -m app.cli_helper get-secret-path 2>/dev/null || true)"
        fi
        echo -e "${BOLD_BLUE}==================================================${NC}"
        echo -e "${BOLD_BLUE}                Security Recovery                 ${NC}"
        echo -e "${BOLD_BLUE}==================================================${NC}"
        echo ""
        echo -e "  Current URL : ${CYAN}$(get_panel_url)${NC}"
        if [[ -n "${cur_secret}" ]]; then
            echo -e "  Secret Path : ${GREEN}/${cur_secret}${NC}"
        else
            echo -e "  Secret Path : ${YELLOW}Off${NC}"
        fi
        echo ""
        echo -e "  ${CYAN}1.${NC} Reset Secret Panel URL (Restore Normal Login)"
        echo -e "  ${CYAN}2.${NC} Disable 2-Step Login (2FA)"
        echo -e "  ${CYAN}3.${NC} Clear Blocked Login IPs"
        echo -e "  ${CYAN}0.${NC} Back"
        echo ""
        local sec_choice=""
        read_tty "Select option [0-3]: " sec_choice
        case "${sec_choice}" in
            1)
                (cd "${INSTALL_DIR}" && "${py}" -m app.cli_helper reset-secret-path)
                echo -e "\n${GREEN}[✔] Secret Panel URL removed. Normal root login restored.${NC}"
                pause_prompt
                ;;
            2)
                (cd "${INSTALL_DIR}" && "${py}" -m app.cli_helper disable-2fa)
                echo -e "\n${GREEN}[✔] 2-Step Login (2FA) has been disabled.${NC}"
                pause_prompt
                ;;
            3)
                local cleared
                cleared="$(cd "${INSTALL_DIR}" && "${py}" -m app.cli_helper clear-lockouts 2>/dev/null || echo '0')"
                echo -e "\n${GREEN}[✔] Cleared ${cleared} blocked login record(s).${NC}"
                pause_prompt
                ;;
            0|"") return 0 ;;
            *)
                echo -e "\n${RED}[✖] Invalid option.${NC}"
                sleep 1
                ;;
        esac
    done
}

show_menu() {
    clear
    echo -e "${BOLD_BLUE}==================================================${NC}"
    echo -e "${BOLD_BLUE}       🦅 BlueFalcon Server Panel (${PANEL_VERSION})       ${NC}"
    echo -e "${BOLD_BLUE}==================================================${NC}"
    echo ""
    print_status_summary
    echo ""
    echo -e "  ${CYAN}1.${NC} Start / Stop Panel"
    echo -e "  ${CYAN}2.${NC} Change Port"
    echo -e "  ${CYAN}3.${NC} Change Username & Password"
    echo -e "  ${CYAN}4.${NC} View Service Logs"
    echo -e "  ${CYAN}5.${NC} Security Recovery (Secret URL / 2FA / Lockouts)"
    echo -e "  ${CYAN}6.${NC} Update Web Panel"
    echo -e "  ${CYAN}7.${NC} Uninstall Web Panel"
    echo -e "  ${CYAN}0.${NC} Exit"
    echo ""
}

main() {
    case "${1:-}" in
        version|-v|--version)
            echo "BlueFalcon Server Panel ${PANEL_VERSION}"
            exit 0
            ;;
        help|-h|--help)
            show_help
            exit 0
            ;;
        status)
            echo ""
            echo -e "${BOLD_BLUE}==================================================${NC}"
            echo -e "${BOLD_BLUE}       🦅 BlueFalcon Server Panel (${PANEL_VERSION})       ${NC}"
            echo -e "${BOLD_BLUE}==================================================${NC}"
            echo ""
            print_status_summary
            echo ""
            exit 0
            ;;
        url)
            get_panel_url
            exit 0
            ;;
        restart)
            require_root
            systemctl restart "${SERVICE_NAME}"
            echo -e "${GREEN}[✔]${NC} ${SERVICE_NAME} restarted."
            exit 0
            ;;
        reset-secret-url)
            require_root
            (cd "${INSTALL_DIR}" && "${INSTALL_DIR}/.venv/bin/python" -m app.cli_helper reset-secret-path)
            echo -e "${GREEN}[✔]${NC} Secret Panel URL reset. Normal root login restored."
            exit 0
            ;;
        disable-2fa)
            require_root
            (cd "${INSTALL_DIR}" && "${INSTALL_DIR}/.venv/bin/python" -m app.cli_helper disable-2fa)
            echo -e "${GREEN}[✔]${NC} 2-Step Login (2FA) disabled."
            exit 0
            ;;
        clear-lockouts)
            require_root
            (cd "${INSTALL_DIR}" && "${INSTALL_DIR}/.venv/bin/python" -m app.cli_helper clear-lockouts >/dev/null)
            echo -e "${GREEN}[✔]${NC} All blocked login IPs cleared."
            exit 0
            ;;
        "") ;;
        *)
            echo -e "${RED}[✖] Unknown command: $1${NC}"
            show_help
            exit 1
            ;;
    esac

    require_root

    while true; do
        show_menu
        local choice=""
        read_tty "Select option [0-7]: " choice
        case "${choice}" in
            1) toggle_service ;;
            2) change_port ;;
            3) change_credentials ;;
            4) view_logs ;;
            5) security_recovery ;;
            6) update_panel ;;
            7)
                if [[ -x "${INSTALL_DIR}/uninstall.sh" ]]; then
                    if has_tty; then
                        bash "${INSTALL_DIR}/uninstall.sh" </dev/tty
                    else
                        bash "${INSTALL_DIR}/uninstall.sh"
                    fi
                    [[ ! -d "${INSTALL_DIR}" ]] && exit 0
                else
                    echo -e "${RED}[✖] Uninstaller not found.${NC}"
                    pause_prompt
                fi
                ;;
            0)
                echo -e "\nBye! Run '${CYAN}bf-panel${NC}' anytime.\n"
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
