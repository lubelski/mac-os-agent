#!/usr/bin/env bash
# Draws the app's states (the chat surface, the incognito window, the launcher) and Settings sections to PNG files without putting a window on screen, for
# pull request evidence. Nothing appears, nothing takes focus, and it needs no Screen Recording
# permission, so an agent can run it without asking the owner. See `PreviewRender`.
#
#   scripts/render-previews.sh panel:popover-go-ahead settings:tools:run_script
#   scripts/render-previews.sh --pr 81 panel:popover-go-ahead       renders, then puts them in
#                                                                   the body of pull request 81
#   scripts/render-previews.sh --list                               lists the states
#
# A state is `panel:<name>`, a `--preview-panel` state, `settings:<section>[:<item>]`, a
# `--preview-settings` section with an optional `--preview-item`, or `menubar:states`, the menu
# bar icon's states at 4x and as pixels at 2x and 1x. Options:
#
#   --out <folder>          where the PNGs go, build/renders by default
#   --appearances "dark"    dark and light by default
#   --theme <id>            the launcher in a theme, without saving it
#   --settings-width <points>
#                           Settings that wide, or `minimum` for its minimum width, at the
#                           default height
#   --experiment <key>      Settings with that experiment on, by its `Experiment` raw value.
#                           May be given more than once. Every other experiment is off in a
#                           Settings render, such as openAppsFromChatField
#   --build development     as a development build looks, with its mark, and `-development` in
#                           the file's name. The release's look by default
#   --glass on              keep glass on. Off by default: offscreen, glass and the vibrant
#                           colors drawn on it come out missing, most of all in light mode, while
#                           the theme's opaque fallback draws every box, line, and mark
#   --pr <number>           put the PNGs in that pull request's body with `gh pr edit --attach`,
#                           under a heading of their own. The rest of the body is kept
#   --title "<text>"        that section's heading, "Renders" by default. A second run with
#                           the same title replaces its section, and one with another title,
#                           such as "Before", adds a section beside it
#
# Glass and blur need the window server, so the launcher is drawn with Use glass off. Motion,
# and the launcher's real glass, need scripts/capture-panel-previews.sh, which puts a window on
# screen: ask the owner first.
#
# It uses a debug build, copied to build/render, stamped with the SDK as bundle.sh does (or it
# draws in the old look), and signed ad hoc. Every run uses a fresh temporary data folder.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="build/renders"
APPEARANCES=(dark light)
THEME=()
GLASS=(--preview-glass off)
SETTINGS_WIDTH=()
EXPERIMENTS=()
BUILD=()
SUFFIX=""
PR=""
TITLE="Renders"
STATES=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --out) OUT="$2"; shift 2 ;;
    --appearances) read -r -a APPEARANCES <<<"$2"; shift 2 ;;
    --theme) THEME=(--preview-theme "$2"); shift 2 ;;
    --glass) [[ "$2" == "on" ]] && GLASS=(); shift 2 ;;
    --settings-width) SETTINGS_WIDTH=(--preview-settings-width "$2"); shift 2 ;;
    --experiment) EXPERIMENTS+=(--preview-experiment "$2"); shift 2 ;;
    --build) BUILD=(--preview-build "$2"); [[ "$2" == "release" ]] || SUFFIX="-$2"; shift 2 ;;
    --pr) PR="$2"; shift 2 ;;
    --title) TITLE="$2"; shift 2 ;;
    --list)
      echo "Window states (panel:<name>):"
      grep -ohE 'case "[a-z0-9-]+"(, "[a-z0-9-]+")*:' Sources/mac-os-agent/*Preview.swift \
        | grep -oE '"[a-z0-9-]+"' | tr -d '"' | grep -vE '^(popover|incognito)(-|$)' | sort -u | sed 's/^/  /'
      # The chat surface's and the incognito window's states, listed in arrays.
      grep -ohE '"(popover|incognito)(-[a-z0-9-]+)?"' Sources/mac-os-agent/ChatSurfacePreview.swift | tr -d '"' | grep -vx 'popover-backdrop' | sort -u | sed 's/^/  /'
      echo "Menu bar icon (menubar:<name>):"
      echo "  states"
      echo "Settings sections (settings:<section>[:<item>]):"
      awk '/^public enum SettingsSection/ { on = 1; next } on && /^}/ { exit }
        on && $1 == "case" && $2 !~ /^\./ { if ($3 == "=") { gsub(/"/, "", $4); print "  " $4 } else print "  " $2 }' \
        Sources/MacOSAgentCore/SettingsSections.swift
      exit 0 ;;
    --*) echo "unknown option $1" >&2; exit 2 ;;
    *) STATES+=("$1"); shift ;;
  esac
done
if [[ ${#STATES[@]} -eq 0 ]]; then
  echo "Name at least one state, such as panel:popover-chat or settings:tools:run_script. --list lists them." >&2
  exit 2
fi

if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
swift build --product mac-os-agent >/dev/null
SOURCE="$(swift build --show-bin-path)/mac-os-agent"
BIN="build/render/mac-os-agent"
mkdir -p build/render "$OUT"
cp "$SOURCE" "$BIN"
# The copy finds Sparkle beside it, as the debug binary does.
ln -sfn "$(dirname "$SOURCE")/Sparkle.framework" build/render/Sparkle.framework
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
xcrun vtool -set-build-version macos 27.0 "$SDK_VERSION" -replace -output "$BIN" "$BIN" 2>/dev/null
codesign --force --sign - "$BIN" 2>/dev/null

DATA="$(mktemp -d)"
trap 'rm -rf "$DATA"' EXIT
# Stand-in MCP servers, which only MCP Servers and an MCP tool in Tools show.
scripts/write-sample-mcp-data.sh "$DATA"
FILES=()
for state in "${STATES[@]}"; do
  IFS=: read -r kind name item <<<"$state"
  for appearance in "${APPEARANCES[@]}"; do
    case "$kind" in
      panel)
        file="$OUT/panel-$name$SUFFIX-$appearance.png"
        args=(--preview-panel "$name" ${THEME[@]+"${THEME[@]}"} ${GLASS[@]+"${GLASS[@]}"}) ;;
      menubar)
        file="$OUT/menubar-$name$SUFFIX-$appearance.png"
        args=(--preview-status-icon "$name") ;;
      settings)
        file="$OUT/settings-$name${item:+-$item}$SUFFIX-$appearance.png"
        args=(--preview-settings "$name" ${SETTINGS_WIDTH[@]+"${SETTINGS_WIDTH[@]}"} ${EXPERIMENTS[@]+"${EXPERIMENTS[@]}"})
        [[ -n "$item" ]] && args+=(--preview-item "$item") ;;
      *) echo "unknown state $state: use panel:<name>, settings:<section>[:<item>], or menubar:states" >&2; exit 2 ;;
    esac
    # A render quits on its own. The timeout is only a guard against a state that never draws.
    if ! timeout 20 "$BIN" --data-folder "$DATA" "${args[@]}" ${BUILD[@]+"${BUILD[@]}"} --appearance "$appearance" --render-to "$file"; then
      echo "failed to render $state in $appearance" >&2
      exit 1
    fi
    FILES+=("$file")
  done
done

if [[ -n "$PR" ]]; then
  # The renders go in the pull request's body, in a section of their own between two marker
  # comments named for the title. A run with a title that already has a section replaces that
  # section where it stands. Any other title gets a new section at the end, above a closing
  # "🤖 Generated with" line if there is one, so that line stays last. The rest of the body is
  # kept as it is. `gh pr edit --attach` uploads each file and rewrites the `./<file>.png`
  # reference to point at the upload. The body file sits in the output folder, since gh reads
  # those references relative to the body file's folder.
  BODY="$OUT/.pull-request-body-$$.md"
  SECTION="$OUT/.pull-request-section-$$.md"
  trap 'rm -rf "$DATA" "$BODY" "$SECTION"' EXIT
  ATTACH=()
  {
    echo "<!-- render-previews: $TITLE -->"
    echo "### $TITLE"
    echo
    echo "Drawn offscreen with \`scripts/render-previews.sh\` from stand-in data, with Use glass off."
    echo
    for file in "${FILES[@]}"; do
      label="$(basename "$file" .png)"
      echo "![${label}](./$(basename "$file"))"
      ATTACH+=(--attach "./$(basename "$file")#${label}")
    done
    echo "<!-- /render-previews: $TITLE -->"
  } >"$SECTION"
  gh pr view "$PR" --json body --jq .body \
    | START="<!-- render-previews: $TITLE -->" END="<!-- /render-previews: $TITLE -->" SECTION="$SECTION" awk '
        BEGIN { while ((getline line < ENVIRON["SECTION"]) > 0) section[m++] = line }
        { bare = $0; sub(/\r$/, "", bare) }
        skipping { if (bare == ENVIRON["END"]) skipping = 0; next }
        bare == ENVIRON["START"] { for (j = 0; j < m; j++) out[n++] = section[j]; found = 1; skipping = 1; next }
        { out[n++] = $0 }
        END {
          while (n > 0 && out[n - 1] ~ /^[ \t\r]*$/) n--
          at = n
          if (!found) for (i = 0; i < n; i++) if (out[i] ~ /^🤖 Generated with/) at = i
          k = at
          if (!found) while (k > 0 && out[k - 1] ~ /^[ \t\r]*$/) k--
          for (i = 0; i < k; i++) print out[i]
          if (!found) {
            if (k > 0) print ""
            for (j = 0; j < m; j++) print section[j]
            if (at < n) print ""
          }
          for (i = at; i < n; i++) print out[i]
        }' >"$BODY"
  (cd "$OUT" && gh pr edit "$PR" --body-file "$(basename "$BODY")" "${ATTACH[@]}")
fi
