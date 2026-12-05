#!/bin/bash
# 装 / 卸 Poki → Mornye Desk 的状态同步（launchd，每 2 分钟一次）。
#   sh Scripts/install-poki-bridge.sh            安装
#   sh Scripts/install-poki-bridge.sh --remove   卸载
set -euo pipefail
LABEL=local.mornye.poki-bridge
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
SCRIPT="$(cd "$(dirname "$0")" && pwd)/poki-bridge.mjs"
NODE="$(command -v node)"
if [[ "${1:-}" == "--remove" ]]; then
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  rm -f "$PLIST" "$HOME/Library/Application Support/MornyeDesk/poki.json"
  echo "已卸载"; exit 0
fi
mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$NODE</string><string>$SCRIPT</string></array>
  <key>StartInterval</key><integer>120</integer>
  <key>RunAtLoad</key><true/>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/poki-bridge.log</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/poki-bridge.log</string>
</dict></plist>
PL
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "已安装：$LABEL"
