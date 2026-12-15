#!/usr/bin/env bash

# ==============================================================================
# BlueFalcon Bootstrapper
# ==============================================================================

BF_VERSION="v$(curl -s https://raw.githubusercontent.com/bluefalcon2270/bluefalcon-server-suite/main/CHANGELOG.md | head -n 1 | grep -oP '(?<=").*?(?=")')"
echo "🦅 Initializing BlueFalcon Server Suite (${BF_VERSION:-latest})..."

# 1. Silently install dependencies
echo "📦 Updating package lists and installing core dependencies (this might take a minute)..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -y > /dev/null 2>&1
apt-get install git curl wget -y > /dev/null 2>&1

# 2. Safely clone or force-update the repository (Preserves data/panel.db and configs!)
if [ -d "/opt/bluefalcon-server-suite/.git" ]; then
    cd /opt/bluefalcon-server-suite
    # Force Git to overwrite modified scripts without touching untracked user data
    git fetch --all > /dev/null 2>&1
    git reset --hard origin/main > /dev/null 2>&1
else
    # Move to a safe directory so we never delete the ground we are standing on
    cd /opt
    git clone -q https://github.com/bluefalcon2270/bluefalcon-server-suite.git
fi

# 3. Create Global Shortcut & Execute
cd /opt/bluefalcon-server-suite
chmod +x setup.sh

# Link the script to the system binary path for global access
ln -sf /opt/bluefalcon-server-suite/setup.sh /usr/local/bin/bfu

# Launch the menu using the new global command
bfu