#!/usr/bin/env bash
# ==============================================================================
# BlueFalcon Server Suite — Legacy Compatibility Entrypoint
# Redirects legacy setup.sh calls to the v9.0 Thin Hub launcher (hub.sh).
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
exec "${SCRIPT_DIR}/hub.sh" "$@"
