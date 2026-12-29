#!/usr/bin/env bash
# Builds the app into ./build. Pass --install to move it to ~/Applications and launch it.
#
# There are two kinds of build, and a Mac can have both installed and running:
#   - A release build, with the update feed below, is "mac-os-agent". scripts/release.sh makes it.
#   - A development build, without it, is "mac-os-agent dev". Its identifier, process name, icon,
#     data folder, and shortcuts are its own, and it is in the Dock. Installing one stops and
#     replaces only an earlier development build, never the release.
# --print-identity prints the names this build would have, and builds nothing. They are the ones
# in Sources/MacOSAgentCore/AppBuild.swift, and AppBuildTests checks that the two agree.
#
# Environment, all optional:
#   MAC_OS_AGENT_VERSION           The version to show, such as 1.2.0. Defaults to the latest
#                                  v* tag, or 0.1 without one.
#   MAC_OS_AGENT_FEED_URL          The Sparkle feed. Set by scripts/release.sh, together with
#   MAC_OS_AGENT_PUBLIC_KEY        the public key that updates are signed with. A build
#                                  without these two never updates itself.
#   MAC_OS_AGENT_SIGNING_IDENTITY  The signing identity. See "Sign" below for the default.
set -euo pipefail
cd "$(dirname "$0")/.."

# The feed makes a release build, the rule `AppUpdates.hasFeed` reads back from Info.plist.
UPDATER_KEYS=""
if [[ -n "${MAC_OS_AGENT_FEED_URL:-}" && -n "${MAC_OS_AGENT_PUBLIC_KEY:-}" ]]; then
  UPDATER_KEYS="<key>SUFeedURL</key><string>$MAC_OS_AGENT_FEED_URL</string>
  <key>SUPublicEDKey</key><string>$MAC_OS_AGENT_PUBLIC_KEY</string>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUAutomaticallyUpdate</key><true/>"
  APP_NAME="mac-os-agent"
  EXECUTABLE="mac-os-agent"
  BUNDLE_ID="dev.lubelski.mac-os-agent"
  ICON="AppIcon"
  # Menu bar only, with no Dock icon.
  DOCK_KEYS="<key>LSUIElement</key><true/>"
else
  APP_NAME="mac-os-agent dev"
  # The process's name. macOS keeps 16 characters of it, which this is, so pkill -x below
  # matches it whole and never matches the release.
  EXECUTABLE="mac-os-agent-dev"
  BUNDLE_ID="dev.lubelski.mac-os-agent-dev"
  ICON="AppIconDevelopment"
  DOCK_KEYS="<key>LSUIElement</key><false/>"
fi
RUNNER_ID="$BUNDLE_ID.script-runner"
APP="build/$APP_NAME.app"
DEST=~/Applications/"$APP_NAME.app"

if [[ "${1:-}" == "--print-identity" ]]; then
  printf '%s\n' "name=$APP_NAME" "executable=$EXECUTABLE" "identifier=$BUNDLE_ID" \
    "script-runner=$RUNNER_ID" "icon=$ICON" "app=$APP" "install=$DEST"
  exit 0
fi

# Use full Xcode for SwiftUI without changing the global xcode-select setting.
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/mac-os-agent"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/$EXECUTABLE"
# The helper that runs run_script's scripts, beside the app's executable, where
# `ScriptRunner.bundledHelper` looks for it. It is signed below with its own entitlements.
RUNNER="$APP/Contents/MacOS/mac-os-agent-script-runner"
cp "$(dirname "$BIN")/mac-os-agent-script-runner" "$RUNNER"

# Sparkle, the updater. SwiftPM builds it next to the binary but does not know about app
# bundles, so copy it in and tell the binary where to find it.
ditto "$(dirname "$BIN")/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/$EXECUTABLE"

# SwiftPM writes the deployment target into the binary's SDK field. macOS reads that field
# to decide whether to run the app in a compatibility mode for older apps, so stamp the
# SDK the app was really built with.
MIN_OS=27.0
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
xcrun vtool -set-build-version macos "$MIN_OS" "$SDK_VERSION" -replace \
  -output "$APP/Contents/MacOS/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"
xcrun vtool -set-build-version macos "$MIN_OS" "$SDK_VERSION" -replace -output "$RUNNER" "$RUNNER"
STAMPED="$(xcrun vtool -show-build "$APP/Contents/MacOS/$EXECUTABLE" | awk '$1 == "sdk" { print $2 }')"
if [[ "$STAMPED" != "$SDK_VERSION" ]]; then
  echo "error: the binary is stamped with SDK '$STAMPED', expected '$SDK_VERSION'" >&2
  exit 1
fi

# The app icon. actool compiles the Icon Composer file into Assets.car, which macOS draws
# with the system's glass, and an .icns file, a flat copy for places that read only that.
# Info.plist names both below. This runs before signing, so the signature covers the icon.
# scripts/render-icon.sh redraws the icon's artwork.
#
# The paths are absolute because actool hands the work to a daemon, ibtoold, that outlives
# the command. The daemon resolves a relative path against the folder it was started in,
# which is another project's when that project's build started it. A relative path then
# fails, or compiles that project's icon into this app. On failure, show what actool said.
mkdir -p "$APP/Contents/Resources"
ICON_PLIST_DIR="$(mktemp -d)"
ICON_LOG="$ICON_PLIST_DIR/actool.log"
if ! xcrun actool "$PWD/Resources/$ICON.icon" --compile "$PWD/$APP/Contents/Resources" \
  --platform macosx --minimum-deployment-target "$MIN_OS" --app-icon "$ICON" \
  --output-partial-info-plist "$ICON_PLIST_DIR/icon.plist" --errors --warnings \
  --output-format human-readable-text >"$ICON_LOG" 2>&1; then
  cat "$ICON_LOG" >&2
  echo "error: actool failed to compile Resources/$ICON.icon" >&2
  exit 1
fi
rm -rf "$ICON_PLIST_DIR"
for f in Assets.car "$ICON.icns"; do
  if [[ ! -f "$APP/Contents/Resources/$f" ]]; then
    echo "error: actool did not produce $f from Resources/$ICON.icon" >&2
    exit 1
  fi
done

GIT_COMMIT="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
if [[ -n "$(git status --porcelain 2>/dev/null)" ]]; then
  GIT_COMMIT="$GIT_COMMIT-dirty"
fi
# The version comes from the latest release tag. The build number is the number of commits,
# which only grows on main. Sparkle compares build numbers to find a newer build.
LATEST_TAG="$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null || true)"
VERSION="${MAC_OS_AGENT_VERSION:-${LATEST_TAG#v}}"
VERSION="${VERSION:-0.1}"
BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>$EXECUTABLE</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>$ICON</string>
  <key>CFBundleIconName</key><string>$ICON</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>MacOSAgentGitCommit</key><string>$GIT_COMMIT</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_OS</string>
  $DOCK_KEYS
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>$APP_NAME controls other apps to carry out what you ask it to do, such as opening a Google Chrome window or running an AppleScript.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>$APP_NAME reads and changes your reminders when you ask it to, such as adding one or marking one done. It asks before deleting any.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>$APP_NAME reads and changes your calendar events when you ask it to, such as finding what is on today or adding an event. It asks before deleting any.</string>
  $UPDATER_KEYS
</dict>
</plist>
PLIST

# Sign. The identity is the first of these that exists:
#   1. MAC_OS_AGENT_SIGNING_IDENTITY, when it is set.
#   2. A Developer ID Application certificate in the keychain, so macOS on another Mac opens
#      the app and notarization accepts it.
#   3. This Mac's self-signed "mac-os-agent development" certificate, so every build has the
#      same identity and macOS keeps the permission grants it gave an earlier build.
#      AGENTS.md says how to create it.
#   4. Ad hoc.
DEVELOPER_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/ { print $2; exit }')"
if [[ -n "${MAC_OS_AGENT_SIGNING_IDENTITY:-}" ]]; then
  IDENTITY="$MAC_OS_AGENT_SIGNING_IDENTITY"
elif [[ -n "$DEVELOPER_ID" ]]; then
  IDENTITY="$DEVELOPER_ID"
elif security find-certificate -c "mac-os-agent development" >/dev/null 2>&1; then
  IDENTITY="mac-os-agent development"
else
  IDENTITY="-"
fi
SIGN=(codesign --force --sign "$IDENTITY")
if [[ "$IDENTITY" == *"Developer ID Application"* ]]; then
  # Notarization needs the hardened runtime and a secure timestamp.
  SIGN+=(--options runtime --timestamp)
fi

# Sparkle's helpers are signed one at a time, innermost first, as its documentation says.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
"${SIGN[@]}" "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
"${SIGN[@]}" --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
"${SIGN[@]}" "$SPARKLE/Versions/B/Autoupdate"
"${SIGN[@]}" "$SPARKLE/Versions/B/Updater.app"
"${SIGN[@]}" "$SPARKLE"
# The script runner is sandboxed, with no other entitlement. A sandboxed tool needs an
# identifier of its own, which names its container.
"${SIGN[@]}" --identifier "$RUNNER_ID" \
  --entitlements Resources/mac-os-agent-script-runner.entitlements "$RUNNER"
# The entitlements let the hardened runtime allow Apple events, Calendar, and Reminders.
# Without the hardened runtime they change nothing.
"${SIGN[@]}" --entitlements Resources/mac-os-agent.entitlements "$APP"
codesign --verify --deep --strict "$APP"
if [[ "$IDENTITY" == "-" ]]; then
  echo "Signed ad hoc. macOS will ask again for permission access after each build."
else
  echo "Signed with \"$IDENTITY\""
fi
echo "Built $APP, version $VERSION ($BUILD_NUMBER), commit $GIT_COMMIT"

if [[ "${1:-}" == "--install" ]]; then
  LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

  # Stop the running copy of this kind of build, never the other, and wait until it has exited, so the old process does not still
  # hold the menu bar item or the hotkey when the new one starts.
  if pkill -x "$EXECUTABLE"; then
    for _ in {1..50}; do
      pgrep -x "$EXECUTABLE" >/dev/null || break
      sleep 0.1
    done
    pkill -9 -x "$EXECUTABLE" || true
  fi

  mkdir -p ~/Applications
  rm -rf "$DEST"
  # Move instead of copy, so only one bundle with this identifier exists.
  mv "$APP" "$DEST"
  "$LSREGISTER" -f "$DEST"
  open "$DEST"
  echo "Installed and launched $DEST"
fi
