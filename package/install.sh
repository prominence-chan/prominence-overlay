#!/bin/bash
# Installs the prominence overlay and prominence-chan (the bot it needs) from this bundle (macOS or Linux).
#   ./install.sh              install both, start the overlay
#   ./install.sh --no-start   install only
# PROMINENCE_DIR=<folder> puts the bot somewhere other than ~/prominence-chan. An existing bot there is left alone.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BOT_DIR="${PROMINENCE_DIR:-$HOME/prominence-chan}"
START=1
[ "${1:-}" = "--no-start" ] && START=0

# --- the bot ---
if [ -e "$BOT_DIR/bot.py" ]; then
  echo "prominence-chan is already in $BOT_DIR, leaving it as it is"
else
  mkdir -p "$BOT_DIR"
  cp -R "$HERE/prominence-chan/." "$BOT_DIR/"
  echo "prominence-chan -> $BOT_DIR"
fi
if command -v python3 >/dev/null; then
  python3 -m pip install --user -q -r "$BOT_DIR/requirements.txt" 2>/dev/null \
    || echo "note: install the bot's requirements yourself: python3 -m pip install -r $BOT_DIR/requirements.txt"
else
  echo "note: the bot needs Python 3.10+ (python3 isn't on PATH)"
fi

# --- the overlay ---
case "$(uname)" in
Darwin)
  APP="$HOME/Applications/ProminenceOverlay.app"
  AGENT="$HOME/Library/LaunchAgents/com.prominence.overlay.plist"
  LOG="$HOME/Library/Logs/ProminenceOverlay.log"
  DOMAIN="gui/$(id -u)"
  launchctl bootout "$DOMAIN/com.prominence.overlay" 2>/dev/null || true
  pkill -x ProminenceOverlay 2>/dev/null || true
  mkdir -p "$HOME/Applications" "$(dirname "$AGENT")" "$(dirname "$LOG")"
  rm -rf "$APP"
  ditto "$HERE/overlay/ProminenceOverlay.app" "$APP"
  xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
  sed -e "s#@APP@#$APP#" -e "s#@LOG@#$LOG#" "$APP/Contents/Resources/com.prominence.overlay.plist.in" > "$AGENT"
  echo "overlay -> $APP (starts at login; switch that off in its setup panel)"
  if [ $START = 1 ]; then
    launchctl bootstrap "$DOMAIN" "$AGENT" 2>/dev/null || open "$APP"
  fi
  ;;
Linux)
  BIN="$HOME/.local/bin/prominence-overlay"
  mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications" "$HOME/.local/share/icons/hicolor/128x128/apps"
  install -m 755 "$HERE"/overlay/*.AppImage "$BIN"
  [ -f "$HERE/overlay/prominence-overlay.png" ] && \
    cp "$HERE/overlay/prominence-overlay.png" "$HOME/.local/share/icons/hicolor/128x128/apps/prominence-overlay.png"
  cat > "$HOME/.local/share/applications/prominence-overlay.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Prominence Overlay
Comment=prominence-chan, floating over every app
Exec=$BIN
Icon=prominence-overlay
Categories=Utility;
DESKTOP
  echo "overlay -> $BIN (start at login: the switch in its setup panel)"
  command -v fusermount >/dev/null || echo "note: AppImages need libfuse2 (or run it with --appimage-extract-and-run)"
  if [ $START = 1 ]; then
    nohup "$BIN" >/dev/null 2>&1 &
  fi
  ;;
*)
  echo "this installer is for macOS and Linux"; exit 1 ;;
esac

echo
echo "next: set the bot up by following $BOT_DIR/SETUP.md, then start it; the overlay connects on its own."
