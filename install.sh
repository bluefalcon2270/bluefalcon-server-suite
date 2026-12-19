#!/usr/bin/env bash
# ==============================================================================
# BlueFalcon Server Suite — Unified Installer (CLI Hub + Web Panel Core)
# Version: v10.1
# Install Path: /opt/bluefalcon/suite (compat symlink: /opt/bluefalcon/panel)
# Global Shortcuts: bf (hub), bf-panel (web panel CLI), bfu (legacy alias)
# Systemd Service: bluefalcon-panel
# ==============================================================================

set -uo pipefail

readonly SUITE_REPO="https://github.com/bluefalcon2270/bluefalcon-server-suite.git"
readonly SUITE_VERSION_URL="https://raw.githubusercontent.com/bluefalcon2270/bluefalcon-server-suite/main/VERSION"
readonly INSTALL_DIR="/opt/bluefalcon/suite"
readonly LEGACY_PANEL_DIR="/opt/bluefalcon/panel"
readonly BIN_BF="/usr/local/bin/bf"
readonly BIN_BFU="/usr/local/bin/bfu"
readonly BIN_PANEL="/usr/local/bin/bf-panel"
readonly SERVICE_NAME="bluefalcon-panel"
readonly SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}.service"
readonly DEFAULT_PORT="2020"
readonly FALLBACK_VERSION="v10.1"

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

install_system_deps() {
    local missing=()
    command -v git >/dev/null 2>&1 || missing+=("git")
    command -v curl >/dev/null 2>&1 || missing+=("curl")
    command -v python3 >/dev/null 2>&1 || missing+=("python3")
    python3 -c "import ensurepip, venv" >/dev/null 2>&1 || missing+=("python3-venv")
    python3 -m pip --version >/dev/null 2>&1 || missing+=("python3-pip")
    command -v qrencode >/dev/null 2>&1 || missing+=("qrencode")

    if (( ${#missing[@]} > 0 )); then
        echo -e "${CYAN}[*]${NC} Installing dependencies (${missing[*]})..."
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -y
        apt-get install -y "${missing[@]}"
    else
        echo -e "${GREEN}[✔]${NC} System dependencies ready."
    fi
}

sync_repo() {
    mkdir -p /opt/bluefalcon
    if [[ -d "${INSTALL_DIR}/.git" ]]; then
        echo -e "${CYAN}[*]${NC} Updating ${INSTALL_DIR}..."
        git -C "${INSTALL_DIR}" remote set-url origin "${SUITE_REPO}" 2>/dev/null || true
        git -C "${INSTALL_DIR}" fetch --all --prune
        git -C "${INSTALL_DIR}" reset --hard origin/main
    else
        [[ -d "${INSTALL_DIR}" ]] && rm -rf "${INSTALL_DIR}"
        echo -e "${CYAN}[*]${NC} Cloning BlueFalcon Server Suite into ${INSTALL_DIR}..."
        git clone --depth 1 "${SUITE_REPO}" "${INSTALL_DIR}"
    fi
}

migrate_legacy_panel() {
    # Seamlessly migrate data/certs from legacy standalone /opt/bluefalcon/panel installs (v1.x -> v10.1)
    if [[ -d "${LEGACY_PANEL_DIR}" && ! -L "${LEGACY_PANEL_DIR}" ]]; then
        echo -e "${CYAN}[*]${NC} Migrating existing Web Panel database & certificates into ${INSTALL_DIR}..."
        if [[ "${BF_FROM_PANEL:-0}" != "1" ]] && command -v systemctl >/dev/null 2>&1; then
            systemctl stop "${SERVICE_NAME}" 2>/dev/null || true
        fi
        if [[ -d "${LEGACY_PANEL_DIR}/data" ]]; then
            mkdir -p "${INSTALL_DIR}/data"
            cp -a "${LEGACY_PANEL_DIR}/data/." "${INSTALL_DIR}/data/" 2>/dev/null || true
        fi
        if [[ -d "${LEGACY_PANEL_DIR}/certs" ]]; then
            mkdir -p "${INSTALL_DIR}/certs"
            cp -a "${LEGACY_PANEL_DIR}/certs/." "${INSTALL_DIR}/certs/" 2>/dev/null || true
        fi
        rm -rf "${LEGACY_PANEL_DIR}"
        echo -e "${GREEN}[✔]${NC} Legacy Web Panel data migrated safely."
    fi
    # Maintain compatibility symlink so any legacy path lookup (/opt/bluefalcon/panel) resolves cleanly
    ln -sfn "${INSTALL_DIR}" "${LEGACY_PANEL_DIR}"
}

setup_venv() {
    echo -e "${CYAN}[*]${NC} Preparing isolated Python virtualenv..."
    if [[ ! -x "${INSTALL_DIR}/.venv/bin/python" ]]; then
        rm -rf "${INSTALL_DIR}/.venv"
        if ! python3 -m venv "${INSTALL_DIR}/.venv"; then
            local py_ver
            py_ver="$(python3 -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")' 2>/dev/null || true)"
            echo -e "${YELLOW}[!]${NC} Installing python3-venv (${py_ver:+python${py_ver}-venv })and retrying..."
            export DEBIAN_FRONTEND=noninteractive
            apt-get update -y
            if [[ -n "${py_ver}" ]]; then
                apt-get install -y python3-venv "python${py_ver}-venv" || apt-get install -y python3-venv
            else
                apt-get install -y python3-venv
            fi
            rm -rf "${INSTALL_DIR}/.venv"
            if ! python3 -m venv "${INSTALL_DIR}/.venv"; then
                echo -e "${RED}[✖] Failed to create virtualenv at ${INSTALL_DIR}/.venv.${NC}"
                exit 1
            fi
        fi
    fi
    "${INSTALL_DIR}/.venv/bin/pip" install --quiet --upgrade pip
    if ! "${INSTALL_DIR}/.venv/bin/pip" install --quiet -r "${INSTALL_DIR}/requirements.txt"; then
        echo -e "${RED}[✖] Failed to install Python dependencies from requirements.txt.${NC}"
        exit 1
    fi
    if [[ ! -x "${INSTALL_DIR}/.venv/bin/gunicorn" ]]; then
        echo -e "${RED}[✖] Expected executable ${INSTALL_DIR}/.venv/bin/gunicorn was not installed.${NC}"
        exit 1
    fi
    echo -e "${GREEN}[✔]${NC} Python dependencies ready."
}

check_panel_port_conflict_preinstall() {
    local port="$1"
    if command -v sshd >/dev/null 2>&1; then
        local ssh_p
        ssh_p="$(sshd -T 2>/dev/null | awk '$1=="port"{print $2; exit}' || true)"
        if [[ -n "${ssh_p}" && "${ssh_p}" == "${port}" ]]; then
            echo "Port ${port}/tcp is already in use by SSH."
            return 1
        fi
    fi
    if [[ -f /opt/bluefalcon/openvpn/data/openvpn.db ]] && command -v python3 >/dev/null 2>&1; then
        local ovpn_match
        ovpn_match="$(python3 -c "import sqlite3,sys; c=sqlite3.connect('/opt/bluefalcon/openvpn/data/openvpn.db'); r=c.execute('SELECT protocol,port,is_installed FROM settings WHERE id=1').fetchone(); print('1' if (r and r[2]==1 and str(r[0]).lower()=='tcp' and str(r[1])==sys.argv[1]) else '0')" "${port}" 2>/dev/null || echo '0')"
        if [[ "${ovpn_match}" == "1" ]]; then
            echo "Port ${port}/tcp is already in use by BlueFalcon OpenVPN Server."
            return 1
        fi
    fi
    if [[ -f /etc/x-ui/x-ui.db ]] && command -v python3 >/dev/null 2>&1; then
        local xui_match
        xui_match="$(python3 -c "import sqlite3,sys; c=sqlite3.connect('/etc/x-ui/x-ui.db'); p=c.execute(\"SELECT value FROM settings WHERE key='webPort'\").fetchone(); i=c.execute('SELECT remark FROM inbounds WHERE enable=1 AND port=?',(int(sys.argv[1]),)).fetchone(); print('1' if ((p and str(p[0])==sys.argv[1]) or i) else '0')" "${port}" 2>/dev/null || echo '0')"
        if [[ "${xui_match}" == "1" ]]; then
            echo "Port ${port}/tcp is already in use by 3X-UI (Xray Server)."
            return 1
        fi
    fi
    if command -v ss >/dev/null 2>&1 && ss -tlnH 2>/dev/null | awk '{print $4}' | grep -qE ":${port}$"; then
        echo "Port ${port}/tcp is already in use by another running service."
        return 1
    fi
    return 0
}

prompt_panel_port_upfront() {
    local def_port="${DEFAULT_PORT}"
    echo ""
    while true; do
        local entered_port="" conflict=""
        read_tty "Web Panel Port [default: ${def_port}]: " entered_port
        local candidate="${entered_port:-${def_port}}"
        if [[ "${candidate}" =~ ^[0-9]+$ ]] && (( candidate >= 1024 && candidate <= 65535 )); then
            if ! conflict="$(check_panel_port_conflict_preinstall "${candidate}")"; then
                echo -e "${RED}[✖] ${conflict} Choose another port.${NC}"
                continue
            fi
            CHOSEN_PORT="${candidate}"
            return 0
        fi
        echo -e "${RED}[✖] Invalid port. Must be between 1024 and 65535.${NC}"
    done
}

configure_port() {
    local py="${INSTALL_DIR}/.venv/bin/python"
    if [[ -n "${CHOSEN_PORT:-}" ]]; then
        PANEL_PORT="${CHOSEN_PORT}"
        (cd "${INSTALL_DIR}" && "${py}" -m app.cli_helper set-port "${PANEL_PORT}")
        echo -e "${GREEN}[✔]${NC} Panel port configured: ${BOLD}${PANEL_PORT}${NC}."
        return 0
    fi
    PANEL_PORT="$(cd "${INSTALL_DIR}" && "${py}" -m app.cli_helper get-port 2>/dev/null || echo "${DEFAULT_PORT}")"
}

configure_systemd() {
    echo -e "${CYAN}[*]${NC} Configuring ${SERVICE_NAME} on port ${PANEL_PORT}..."
    local py="${INSTALL_DIR}/.venv/bin/python"
    local ssl_flags=""
    if [[ -x "${py}" ]]; then
        local ssl_raw ssl_en ssl_dom ssl_cert ssl_key
        ssl_raw="$(cd "${INSTALL_DIR}" && "${py}" -m app.cli_helper get-ssl 2>/dev/null || echo '0|||')"
        IFS='|' read -r ssl_en ssl_dom ssl_cert ssl_key <<< "${ssl_raw}"
        if [[ "${ssl_en}" == "1" && -f "${ssl_cert}" && -f "${ssl_key}" ]]; then
            ssl_flags=" --certfile ${ssl_cert} --keyfile ${ssl_key}"
        fi
    fi
    cat > "${SERVICE_FILE}" <<EOF
[Unit]
Description=BlueFalcon Server Suite (Unified Web Panel Core)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=${INSTALL_DIR}
Environment="BF_PANEL_PORT=${PANEL_PORT}"
Environment="BF_MODULES_ROOT=/opt/bluefalcon"
Environment="BF_BIN_DIR=/usr/local/bin"
ExecStart=${INSTALL_DIR}/.venv/bin/gunicorn --workers 1 --threads 8 --timeout 120 --bind 0.0.0.0:${PANEL_PORT}${ssl_flags} wsgi:app
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

    if command -v ufw >/dev/null 2>&1; then
        ufw allow "${PANEL_PORT}/tcp" >/dev/null 2>&1 || true
    fi

    systemctl daemon-reload
    systemctl enable "${SERVICE_NAME}" >/dev/null 2>&1 || true

    # When self-updating from Web Panel, Panel Core schedules systemd-run restart AFTER this script exits 0
    if [[ "${BF_FROM_PANEL:-0}" == "1" ]]; then
        echo -e "${CYAN}[*]${NC} Self-update from Web Panel detected — Panel Core will restart ${SERVICE_NAME} cleanly."
        return 0
    fi

    systemctl restart "${SERVICE_NAME}"

    sleep 2
    if ! systemctl is-active --quiet "${SERVICE_NAME}"; then
        echo -e "${RED}[✖] ${SERVICE_NAME} failed to start. Recent logs:${NC}"
        journalctl -u "${SERVICE_NAME}" -n 20 --no-pager || true
        exit 1
    fi
    echo -e "${GREEN}[✔]${NC} Service ${SERVICE_NAME} is running."
}

configure_shortcuts() {
    chmod +x "${INSTALL_DIR}/hub.sh" "${INSTALL_DIR}/install.sh" "${INSTALL_DIR}/cli.sh" "${INSTALL_DIR}/uninstall.sh" "${INSTALL_DIR}/app/ssl_setup.sh"
    [[ -f "${INSTALL_DIR}/setup.sh" ]] && chmod +x "${INSTALL_DIR}/setup.sh"
    ln -sf "${INSTALL_DIR}/hub.sh" "${BIN_BF}"
    ln -sf "${INSTALL_DIR}/hub.sh" "${BIN_BFU}"
    ln -sf "${INSTALL_DIR}/cli.sh" "${BIN_PANEL}"
}

detect_public_ip() {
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

launch_hub() {
    if [[ "${BF_NO_LAUNCH:-0}" == "1" || "${BF_NON_INTERACTIVE:-0}" == "1" ]]; then
        return 0
    fi
    if has_tty; then
        exec "${BIN_BF}" </dev/tty
    fi
}

main() {
    local latest_ver local_ver
    CHOSEN_PORT=""
    latest_ver="$(fetch_latest_version)"
    local_ver="$(get_local_version)"
    IS_UPGRADE=0
    if [[ -d "${INSTALL_DIR}/.git" && -x "${INSTALL_DIR}/hub.sh" && -x "${INSTALL_DIR}/.venv/bin/gunicorn" ]]; then
        IS_UPGRADE=1
    elif [[ -d "${LEGACY_PANEL_DIR}" && ! -L "${LEGACY_PANEL_DIR}" && -f "${LEGACY_PANEL_DIR}/data/panel.db" ]]; then
        IS_UPGRADE=1
    fi

    # Non-interactive path (Web Panel self-update / Update Components / automation)
    if [[ "${BF_NON_INTERACTIVE:-0}" == "1" ]] || ! has_tty; then
        check_os
        install_system_deps
        sync_repo
        migrate_legacy_panel
        setup_venv
        configure_port
        configure_systemd
        configure_shortcuts
        echo -e "${GREEN}[✔]${NC} BlueFalcon Server Suite ($(get_local_version)) ready on port ${PANEL_PORT}. Commands: ${CYAN}bf${NC}, ${CYAN}bf-panel${NC}"
        return 0
    fi

    if [[ "${IS_UPGRADE}" -eq 1 ]]; then
        # Already on latest version -> open Hub directly
        if [[ -n "${local_ver}" && "${local_ver}" == "${latest_ver}" && -x "${INSTALL_DIR}/.venv/bin/gunicorn" ]]; then
            configure_shortcuts
            launch_hub
            return 0
        fi

        clear
        echo -e "${BOLD_BLUE}==================================================${NC}"
        echo -e "${BOLD_BLUE}       🦅 BlueFalcon Server Suite (${local_ver:-upgrade})       ${NC}"
        echo -e "${BOLD_BLUE}==================================================${NC}"
        echo ""
        echo -e "  Status          : ${GREEN}Already installed${NC}"
        echo -e "  Current Version : ${BOLD}${local_ver:-legacy}${NC}"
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
        # Fresh first-time install -> install immediately (no extra y/n prompt)
        clear
        echo -e "${BOLD_BLUE}==================================================${NC}"
        echo -e "${BOLD_BLUE}       🦅 BlueFalcon Server Suite (${latest_ver})       ${NC}"
        echo -e "${BOLD_BLUE}==================================================${NC}"
        echo ""
        echo -e "  Unified Web Panel + CLI Hub (${CYAN}bf${NC} / ${CYAN}bf-panel${NC})"
        echo -e "  Path : ${INSTALL_DIR}"

        prompt_panel_port_upfront
    fi

    echo ""
    check_os
    install_system_deps
    sync_repo
    migrate_legacy_panel
    setup_venv
    configure_port
    configure_systemd
    configure_shortcuts

    local final_ver pub_ip panel_url
    final_ver="$(get_local_version)"
    panel_url="$("${BIN_PANEL}" url 2>/dev/null || true)"
    if [[ -z "${panel_url}" ]]; then
        pub_ip="$(detect_public_ip)"
        panel_url="http://${pub_ip}:${PANEL_PORT}"
    fi
    echo ""
    echo -e "${GREEN}[✔]${NC} BlueFalcon Server Suite (${final_ver:-${latest_ver}}) is running!"
    echo -e "    Web Panel : ${BOLD}${CYAN}${panel_url}${NC}"
    echo -e "    CLI Hub   : ${CYAN}bf${NC}  |  Panel CLI : ${CYAN}bf-panel${NC}"
    if [[ "${IS_UPGRADE}" -eq 0 ]]; then
        echo -e "    Open the Web Panel URL in your browser to finish setup."
    fi
    sleep 1.5
    launch_hub
}

main "$@"
