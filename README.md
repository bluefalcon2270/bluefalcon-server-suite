<div align="center">

# 🦅 BlueFalcon Server Suite

**Modular Thin Hub & ecosystem for managing Linux VPS and VPN servers.**

![Platform](https://img.shields.io/badge/Platform-Linux-FCC624?style=flat-square&logo=linux&logoColor=black)
![Version](https://img.shields.io/badge/Version-v9.10-007AFF?style=flat-square)
[![Language](https://img.shields.io/badge/Written%20in-Bash-3776AB?style=flat-square&logo=gnu-bash&logoColor=white)](#)
[![License](https://img.shields.io/badge/License-MIT-yellow.svg?style=flat-square)](LICENSE)

</div>

<br>

## 📖 About

**BlueFalcon Server Suite** is a lightweight, zero-dependency Bash **Thin Hub** (`bf`) for Debian & Ubuntu VPS servers. It connects a unified Web Panel and six standalone, isolated server tools — you can install everything together through the Suite, or install any single tool completely on its own.

- **Fully Isolated:** Each tool has its own GitHub repository, install directory (`/opt/bluefalcon/<tool>`), and SQLite database — zero cross-module breakage.
- **One Web Panel, One Port:** When **BlueFalcon Server Panel** is installed, every tool automatically plugs in with its own tab, live logs, and unified UI.
- **Use Together or Standalone:** Uninstalling the Suite hub never removes your installed tools.

<br>

## 🚀 Quick Install (Full Suite Hub)

SSH into your Debian/Ubuntu VPS as `root` (or with `sudo`) and run:

```bash
bash <(curl -Ls https://raw.githubusercontent.com/bluefalcon2270/bluefalcon-server-suite/main/install.sh)
```

Then open the hub anytime with:

```bash
bf            # Open the interactive Thin Hub menu
bf status     # Show installation status of all standalone tools
bf update     # Update the Server Suite Hub
bf version    # Print installed Hub version
bf help       # Display usage help
```

*(Legacy alias `bfu` is also symlinked for backward compatibility.)*

<br>

## 📊 Ecosystem Overview

### Core & System Tools

| Tool | Repository | Install Path | CLI | Summary |
| :--- | :--- | :--- | :--- | :--- |
| **Web Panel** | [`bluefalcon-server-panel`](https://github.com/bluefalcon2270/bluefalcon-server-panel) | `/opt/bluefalcon/panel` | `bf-panel` | Unified Web Dashboard, live resource/network graphs, Logs & **Add Tools** store |
| **Essentials** | [`bluefalcon-server-essentials`](https://github.com/bluefalcon2270/bluefalcon-server-essentials) | `/opt/bluefalcon/essentials` | `bf-essentials` | System updates, Docker & packages, SSH settings, Swap, BBR, UFW & Fail2Ban |

### Network & VPN Servers (Comparison)

| Tool | Repository | CLI | Devices | Speed | Latency | Anti-Block |
| :--- | :--- | :--- | :---: | :---: | :---: | :---: |
| **WARP** | [`bluefalcon-warp-server`](https://github.com/bluefalcon2270/bluefalcon-warp-server) | `bf-warp` | Server-Wide | Very Fast | Low | Medium |
| **OpenVPN** | [`bluefalcon-openvpn-server`](https://github.com/bluefalcon2270/bluefalcon-openvpn-server) | `bf-ovpn` | All Devices | Moderate | Medium | Low |
| **WireGuard** | [`bluefalcon-wireguard-server`](https://github.com/bluefalcon2270/bluefalcon-wireguard-server) | `bf-wg` | All Modern | Ultra Fast | Very Low | Low |
| **AmneziaWG** | [`bluefalcon-amneziawg-server`](https://github.com/bluefalcon2270/bluefalcon-amneziawg-server) | `bf-awg` | AWG / Amnezia | Very Fast | Very Low | Very High |
| **Xray** | [`bluefalcon-xray-server`](https://github.com/bluefalcon2270/bluefalcon-xray-server) | `bf-xray` | v2ray / Hiddify | Very Fast | Low | Extreme |

> All tools are registered in [`catalog.json`](catalog.json), which powers both `bf` and the Web Panel's **Add Tools** store.

<br>

## 🧩 Tools & Installation Guide

Every tool below can be installed **from the Suite (`bf`)**, **from the Web Panel (`+ Add Tools`)**, or **standalone** using its one-line script.

---

### 1. BlueFalcon Server Panel
- **Repository:** [github.com/bluefalcon2270/bluefalcon-server-panel](https://github.com/bluefalcon2270/bluefalcon-server-panel)
- **What it does:** A single, responsive web dashboard (desktop & mobile, light/dark mode) on one port with real-time CPU/RAM/Disk/Network graphs, fault-isolated plugin auto-discovery, live deployment terminal, Preferences, Domain HTTPS (SSL), and a built-in **Add Tools** store.
- **Install via Suite:** Run `bf` → select **Web Panel**.
- **Standalone install:**
  ```bash
  bash <(curl -Ls https://raw.githubusercontent.com/bluefalcon2270/bluefalcon-server-panel/main/install.sh)
  ```
- **CLI command:** `bf-panel` &nbsp;|&nbsp; **Install path:** `/opt/bluefalcon/panel`

---

### 2. BlueFalcon Server Essentials
- **Repository:** [github.com/bluefalcon2270/bluefalcon-server-essentials](https://github.com/bluefalcon2270/bluefalcon-server-essentials)
- **What it does:** Everything needed to prepare and harden a fresh Linux VPS — system update/upgrade & selectable package installer (including Docker), SSH port/password/key login toggles (cloud-init safe with anti-lockout guard), Swap file slider, TCP BBR, UFW firewall, and Fail2Ban.
- **Install via Suite / Panel:** `bf` → **Essentials**, or Web Panel → **Add Tools** → **Essentials**.
- **Standalone install:**
  ```bash
  bash <(curl -Ls https://raw.githubusercontent.com/bluefalcon2270/bluefalcon-server-essentials/main/install.sh)
  ```
- **CLI command:** `bf-essentials` &nbsp;|&nbsp; **Install path:** `/opt/bluefalcon/essentials`

---

### 3. BlueFalcon WARP Server
- **Repository:** [github.com/bluefalcon2270/bluefalcon-warp-server](https://github.com/bluefalcon2270/bluefalcon-warp-server)
- **What it does:** Routes your server's outbound internet through Cloudflare WARP / WARP+ (IPv4 & IPv6) so websites see a clean IP. Includes smart policy routing so SSH, the Web Panel, and all incoming VPN server connections stay reachable.
- **Install via Suite / Panel:** `bf` → **WARP Server**, or Web Panel → **Add Tools** → **WARP**.
- **Standalone install:**
  ```bash
  bash <(curl -Ls https://raw.githubusercontent.com/bluefalcon2270/bluefalcon-warp-server/main/install.sh)
  ```
- **CLI command:** `bf-warp` &nbsp;|&nbsp; **Install path:** `/opt/bluefalcon/warp`

---

### 4. BlueFalcon OpenVPN Server
- **Repository:** [github.com/bluefalcon2270/bluefalcon-openvpn-server](https://github.com/bluefalcon2270/bluefalcon-openvpn-server)
- **What it does:** OpenVPN is the most widely trusted VPN protocol, supported on almost every phone, PC, and router. BlueFalcon automates Easy-RSA PKI setup with dual-stack IPv4/IPv6, random free port selection, bulk user creation, per-user data/time/device limits, bulk actions, and a Config Manager with Download QR codes & `.ovpn` downloads.
- **Install via Suite / Panel:** `bf` → **OpenVPN Server**, or Web Panel → **Add Tools** → **OpenVPN**.
- **Standalone install:**
  ```bash
  bash <(curl -Ls https://raw.githubusercontent.com/bluefalcon2270/bluefalcon-openvpn-server/main/install.sh)
  ```
- **CLI command:** `bf-ovpn` &nbsp;|&nbsp; **Install path:** `/opt/bluefalcon/openvpn`

---

### 5. BlueFalcon WireGuard Server
- **Repository:** [github.com/bluefalcon2270/bluefalcon-wireguard-server](https://github.com/bluefalcon2270/bluefalcon-wireguard-server)
- **What it does:** WireGuard is a modern, lightweight VPN built for maximum speed, very low latency, and great battery life. BlueFalcon configures dual-stack IPv4/IPv6 (`wg0`), WARP-compatible routing, bulk user creation, live traffic/speed tracking, data & expiry limits, bulk actions, and App QR + Download QR codes.
- **Install via Suite / Panel:** `bf` → **WireGuard Server**, or Web Panel → **Add Tools** → **WireGuard**.
- **Standalone install:**
  ```bash
  bash <(curl -Ls https://raw.githubusercontent.com/bluefalcon2270/bluefalcon-wireguard-server/main/install.sh)
  ```
- **CLI command:** `bf-wg` &nbsp;|&nbsp; **Install path:** `/opt/bluefalcon/wireguard`

---

### 6. BlueFalcon AmneziaWG Server
- **Repository:** [github.com/bluefalcon2270/bluefalcon-amneziawg-server](https://github.com/bluefalcon2270/bluefalcon-amneziawg-server)
- **What it does:** AmneziaWG is a stealth upgrade to WireGuard that obfuscates VPN packets to bypass deep packet inspection (DPI) firewalls in restricted countries. Supports **AWG 3.1 (Max Stealth)**, **AWG 2.0**, and **AWG 1.5 (Universal)**, editable & spec-validated stealth parameters (`Jc`, `Jmin`, `Jmax`, `S1–S4`, `H1–H4`, `HeaderProtectionKey`, `RandomTrailers`, `DisableCookies`), optional client-side QUIC/STUN `I1` decoys, bulk users, limits, and QR codes.
- **Install via Suite / Panel:** `bf` → **AmneziaWG Server**, or Web Panel → **Add Tools** → **AmneziaWG**.
- **Standalone install:**
  ```bash
  bash <(curl -Ls https://raw.githubusercontent.com/bluefalcon2270/bluefalcon-amneziawg-server/main/install.sh)
  ```
- **CLI command:** `bf-awg` &nbsp;|&nbsp; **Install path:** `/opt/bluefalcon/amneziawg`

---

### 7. BlueFalcon Xray Server
- **Repository:** [github.com/bluefalcon2270/bluefalcon-xray-server](https://github.com/bluefalcon2270/bluefalcon-xray-server)
- **What it does:** Xray (VLESS + Reality) mimics normal HTTPS traffic to real websites, making it one of the hardest protocols to block in heavily restricted countries. BlueFalcon installs **3X-UI (MHSanaei)** with automated Multi-SNI Reality inbounds, GeoIP country flags, a built-in zero-install browser **SNI Tester**, bulk clients, and optional domain SSL.
- **Install via Suite / Panel:** `bf` → **Xray Server**, or Web Panel → **Add Tools** → **Xray**.
- **Standalone install:**
  ```bash
  bash <(curl -Ls https://raw.githubusercontent.com/bluefalcon2270/bluefalcon-xray-server/main/install.sh)
  ```
- **CLI command:** `bf-xray` &nbsp;|&nbsp; **Install path:** `/opt/bluefalcon/xray`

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
<i>Created with ❤️ by BlueFalcon</i>
</div>
