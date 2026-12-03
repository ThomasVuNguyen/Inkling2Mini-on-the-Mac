#!/usr/bin/env bash
# Install (or remove) a LaunchAgent that keeps the on-demand Inkling server running.
# The server idles at ~0.1-0.5 GB, loads the model on the first request (~5 s), and
# unloads it after INKLING_IDLE_MINUTES (default 10) with no requests.
#
#   ./install-launch-agent.sh              install and start (also starts at every login)
#   ./install-launch-agent.sh uninstall    stop and remove
#   INKLING_IDLE_MINUTES=20 ./install-launch-agent.sh   change the idle timeout
set -euo pipefail

LABEL="com.inkling2mini.server"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/inkling-server.log"
DIR="$(cd "$(dirname "$0")" && pwd)"
DOMAIN="gui/$(id -u)"

launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true

if [[ "${1:-}" == "uninstall" ]]; then
  rm -f "$PLIST"
  echo "Removed $LABEL."
  exit 0
fi

mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$DIR/start-server.sh</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>INKLING_IDLE_MINUTES</key><string>${INKLING_IDLE_MINUTES:-10}</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict>
</plist>
EOF

launchctl bootstrap "$DOMAIN" "$PLIST"
echo "Installed $LABEL (idle unload after ${INKLING_IDLE_MINUTES:-10} min)."
echo "Log: $LOG"
