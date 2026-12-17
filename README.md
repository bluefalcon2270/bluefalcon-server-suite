<div align="center">

# 🦅 BlueFalcon Server Suite

**Modular Thin Hub launcher for the BlueFalcon Linux VPS server ecosystem.**

![Platform](https://img.shields.io/badge/Platform-Linux-FCC624?style=flat-square&logo=linux&logoColor=black)
![Version](https://img.shields.io/badge/Version-v9.7-007AFF?style=flat-square)
[![Language](https://img.shields.io/badge/Written%20in-Bash-3776AB?style=flat-square&logo=gnu-bash&logoColor=white)](#)
[![License](https://img.shields.io/badge/License-MIT-yellow.svg?style=flat-square)](LICENSE)

</div>

<br>

## 📖 About
**BlueFalcon Server Suite** is a lightweight, zero-dependency Bash **Thin Hub** that installs, launches, updates, and manages standalone `bluefalcon-server-*` tools on Debian & Ubuntu VPS servers.

Each server tool lives in its own isolated repository, install path (`/opt/bluefalcon/<tool>`), and database — ensuring zero cross-module breakage while keeping a single unified entry point (`bf`).

<br>

## 🧩 Ecosystem Components
| Component | Repository | Install Path | Global Command | Description |
| :--- | :--- | :--- | :--- | :--- |
| **Web Panel** | [`bluefalcon-server-panel`](https://github.com/bluefalcon2270/bluefalcon-server-panel) | `/opt/bluefalcon/panel` | `bf-panel` | Unified plugin-based Web Panel with Dashboard, Logs & `+` Module Store |
| **Server Essentials** | [`bluefalcon-server-essentials`](https://github.com/bluefalcon2270/bluefalcon-server-essentials) | `/opt/bluefalcon/essentials` | `bf-essentials` | VPS prep, updates, Docker, SSH, BBR, Fail2Ban, UFW |
| **WARP Server** | [`bluefalcon-warp-server`](https://github.com/bluefalcon2270/bluefalcon-warp-server) | `/opt/bluefalcon/warp` | `bf-warp` | Cloudflare WARP / WARP+ routing with anti-lockout rules |
| **OpenVPN Server** | [`bluefalcon-openvpn-server`](https://github.com/bluefalcon2270/bluefalcon-openvpn-server) | `/opt/bluefalcon/openvpn` | `bf-ovpn` | Dedicated dual-stack OpenVPN server, CLI & Web Panel |
| **WireGuard Server** | [`bluefalcon-wireguard-server`](https://github.com/bluefalcon2270/bluefalcon-wireguard-server) | `/opt/bluefalcon/wireguard` | `bf-wg` | Dedicated dual-stack WireGuard server, QR & Web Panel |
| **AmneziaWG Server** | [`bluefalcon-amneziawg-server`](https://github.com/bluefalcon2270/bluefalcon-amneziawg-server) | `/opt/bluefalcon/amneziawg` | `bf-awg` | Stealth AmneziaWG (AWG 3.1/2.0/1.5) anti-DPI VPN, QR & Web Panel |
| **Xray Server** | [`bluefalcon-xray-server`](https://github.com/bluefalcon2270/bluefalcon-xray-server) | `/opt/bluefalcon/xray` | `bf-xray` | 3X-UI (MHSanaei) Xray Core manager with Reality, Hysteria2 & SSL |

> All components are registered centrally in [`catalog.json`](catalog.json), which powers both the `bf` CLI Hub and the Web Panel's **`+` Add Module** store.

<br>

## 🚀 Quick Install
1. **Connect:** SSH into your Debian/Ubuntu VPS as `root` (or with `sudo`).
2. **Run the Installer:**
   ```bash
   bash <(curl -Ls https://raw.githubusercontent.com/bluefalcon2270/bluefalcon-server-suite/main/install.sh)
   ```
3. **Launch Anytime:**
   ```bash
   bf
   ```
   *(Legacy alias `bfu` is also symlinked for backward compatibility.)*

### CLI Commands
```bash
bf            # Open the interactive Thin Hub menu
bf status     # Show installation status of all standalone modules
bf update     # Update the Server Suite Hub
bf version    # Print installed Hub version
bf help       # Display usage help
```

<br>

## ✨ Features
- **Zero-Bloat Thin Hub:** Pure Bash launcher installed cleanly under `/opt/bluefalcon/suite` with no Python, database, or web-server overhead in the hub itself.
- **Live Module Status:** Automatically detects installed standalone modules, versions, and global `bf-*` shortcuts.
- **Safe TTY & Re-Run Handling:** Live TTY execution for all installers, automatic terminal state restoration (`stty sane` / `tput cnorm`), and clean re-run updates.
- **Isolated Modules:** Uninstalling the Hub leaves all standalone modules under `/opt/bluefalcon/<tool>` intact.

<br>

## 💻 Supported Systems
| Operating System | Compatibility |
| :--- | :---: |
| **Ubuntu 22.04 / 24.04 LTS** | ✅ |
| **Debian 11 / 12 / 13** | ✅ |

<br>

## 📦 Legacy v8.5 Monolith
Looking for the pre-modularization monolithic toolkit (v8.5)? It is preserved intact on the `legacy-v8.5` branch and `v8.5-monolith` Git tag.

<br>

## 📺 Video Tutorial
*(A video tutorial is coming soon! Check back later for a link to the YouTube walkthrough.)*

[![YouTube](https://img.shields.io/badge/YouTube-Subscribe-FF0000?style=for-the-badge&logo=youtube&logoColor=white)](https://www.youtube.com/@BlueFalcon2270)

<br>

## ☕ Support & Donate
If you find this tool helpful and want to support its continued development, consider buying me a coffee or donating via crypto!

- **Gram on ton:** `UQAQ1fZyX_EAcz0Q5z7sEfQxE0SCrVfycq5spWz0OQIOtrJl`
- **Solana:** `CRrd7ABM8ZMLNDPvo6Jkq354FpqoUFcNmuN74ztCUcM1`
- **Ethereum:** `0x1ec913bb2a65968945103da1734e987a9d1926d8`

---
<div align="center">
<i>Created by BlueFalcon</i>
</div>
