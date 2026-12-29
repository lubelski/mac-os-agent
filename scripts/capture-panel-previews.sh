#!/usr/bin/env bash
# Shows each stand-in state on screen and captures its window into docs/screenshots. It puts a
# window on screen, so ask the owner first. For pull request evidence, scripts/render-previews.sh
# draws the same states offscreen; this script is for what only the window server draws: the
# launcher's real glass, and the system's own window chrome and materials.
# Needs the bundle from scripts/bundle.sh, and Screen Recording permission for the terminal.
#
#   scripts/capture-panel-previews.sh [out-dir]                     the launcher's states
#   scripts/capture-panel-previews.sh --states popover [out-dir]    the chat surface's states
#   scripts/capture-panel-previews.sh --states incognito [out-dir]  the incognito window's states
#   scripts/capture-panel-previews.sh --states "a b" [out-dir]      only the states named, as
#                                                                   `render-previews.sh --list`
#                                                                   lists them
#   scripts/capture-panel-previews.sh --theme tidewater [out-dir]   the launcher in a theme,
#                                                                   without saving it
#   scripts/capture-panel-previews.sh --glass off [out-dir]         as drawn with Use glass off
#   scripts/capture-panel-previews.sh --appearances "dark" [out-dir]  only those appearances
#
# The options can come in any order, before the output folder.
#
# Preview runs never register the hotkey, open the thread, read the Keychain, or touch a saved
# window frame.
set -euo pipefail
cd "$(dirname "$0")/.."

THEME=()
SUFFIX=""
LAUNCHER_STATES=(launcher-rest launcher-results launcher-results-list launcher-app launcher-app-typing launcher-unmatched launcher-agents launcher-windows)
STATES=("${LAUNCHER_STATES[@]}")
APPEARANCES=(dark light)
while [[ "${1:-}" == --* ]]; do
  case "$1" in
    --states)
      if [[ "$2" == "popover" ]]; then
        read -r -a STATES <<<"$(grep -ohE '"popover-[a-z0-9-]+"' Sources/mac-os-agent/ChatSurfacePreview.swift | tr -d '"' | grep -vx 'popover-backdrop' | sort -u | tr '\n' ' ')"
      elif [[ "$2" == "incognito" ]]; then
        STATES=(incognito-empty incognito incognito-closing incognito-app-match)
      elif [[ "$2" == "launcher" ]]; then
        STATES=("${LAUNCHER_STATES[@]}")
      else
        read -r -a STATES <<<"$2"
      fi
      shift 2 ;;
    --theme) THEME+=(--preview-theme "$2"); SUFFIX="$SUFFIX-$2"; shift 2 ;;
    --glass) THEME+=(--preview-glass "$2"); SUFFIX="$SUFFIX-glass-$2"; shift 2 ;;
    --appearances) read -r -a APPEARANCES <<<"$2"; shift 2 ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
done

BIN="build/mac-os-agent dev.app/Contents/MacOS/mac-os-agent-dev"
OUT="${1:-docs/screenshots}"
mkdir -p "$OUT"

# A small helper that prints the window number of a process's largest window on screen: the
# launcher's panel, the chat surface's window, or the incognito window.
HELPER="$(mktemp -d)/preview-window-id"
cat > "$HELPER.swift" <<'SWIFT'
import CoreGraphics
let pid = Int(CommandLine.arguments[1])!
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
var best: (number: Int, area: Double)?
for window in list where (window[kCGWindowOwnerPID as String] as? Int) == pid {
    guard let number = window[kCGWindowNumber as String] as? Int,
          let bounds = window[kCGWindowBounds as String] as? [String: Double] else { continue }
    let area = (bounds["Width"] ?? 0) * (bounds["Height"] ?? 0)
    if area > (best?.area ?? 0) { best = (number, area) }
}
if let best { print(best.number) }
SWIFT
swiftc -O -o "$HELPER" "$HELPER.swift"

for appearance in "${APPEARANCES[@]}"; do
  for state in "${STATES[@]}"; do
    "$BIN" --preview-panel "$state" --appearance "$appearance" ${THEME[@]+"${THEME[@]}"} >/dev/null &
    PID=$!
    sleep 2
    ID="$("$HELPER" "$PID")"
    FILE="$OUT/panel-$state$SUFFIX-$appearance.png"
    if [[ -n "$ID" ]]; then
      screencapture -x -o -l "$ID" "$FILE"
      echo "Captured $FILE"
    else
      echo "warning: no window for $state ($appearance)" >&2
    fi
    kill "$PID"
    wait "$PID" 2>/dev/null || true
  done
done

# Each preview also quits on its own after a few seconds. Report any that did not.
if pgrep -fl "mac-os-agent(-dev)? --preview-panel"; then
  echo "warning: preview processes are still running" >&2
fi
