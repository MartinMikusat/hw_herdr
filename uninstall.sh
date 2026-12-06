#!/bin/sh
set -eu

LABEL=com.halwayland.hw_herdr

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Applications/hw_herdr.app" "/Applications/hw_herdr.app"
rm -f "$HOME/.local/bin/hw_herdr"
echo "[hw_herdr] uninstalled (config and logs kept)"
