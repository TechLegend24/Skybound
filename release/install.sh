#!/bin/bash
# Installs or updates Skybound in the Applications folder inside your home folder. Needs no admin password.
set -euo pipefail

REPO="TechLegend24/Skybound" # the GitHub repository whose latest release holds Skybound.zip

main() {
  local url="${SKYBOUND_URL:-https://github.com/$REPO/releases/latest/download/Skybound.zip}"
  local apps="${SKYBOUND_APPS:-$HOME/Applications}"
  local app="$apps/Skybound Metal.app"

  [ "$(uname)" = Darwin ] || { echo "Skybound needs a Mac."; exit 1; }
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || { echo "Skybound needs macOS 14 or later."; exit 1; }
  if pgrep -f "$app/Contents/MacOS" >/dev/null; then echo "Quit Skybound first, then run this again."; exit 1; fi

  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
  echo "Downloading Skybound..."
  curl -fL --progress-bar -o "$tmp/Skybound.zip" "$url" || { echo "The download failed. Nothing was changed."; exit 1; }
  ditto -x -k "$tmp/Skybound.zip" "$tmp"
  codesign --verify --deep "$tmp/Skybound Metal.app" || { echo "The download is damaged. Nothing was changed."; exit 1; }

  mkdir -p "$apps"
  rm -rf "$app"
  ditto "$tmp/Skybound Metal.app" "$app"
  echo "Installed: $app"
  [ -n "${SKYBOUND_NO_OPEN:-}" ] || open "$app"
}

main # last, so that a half-downloaded script does nothing
