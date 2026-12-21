#!/bin/zsh
# Builds Heirloom.app (release).
#   scripts/build-app.sh            -> build/stage.noindex/Heirloom.app
#   scripts/build-app.sh --install  -> also installs it to /Applications (or ~/Applications)
#                                      and removes the staged copy
#   add --open to launch the installed app
#
# The app is signed with the Developer ID certificate when the keychain has one (or the one
# HEIRLOOM_IDENTITY names), so that macOS keeps the Full Disk Access grant across rebuilds;
# otherwise ad hoc, and the grant has to be given again after every build.
set -euo pipefail
source "${0:A:h}/_env.sh"

swift build -c release --product Heirloom
swift build -c release --product HeirloomHost
BIN="$(swift build -c release --show-bin-path)/Heirloom"
HELPER_BIN="$(swift build -c release --show-bin-path)/HeirloomHost"

APP="$STAGED_APP"
_heirloom_remove_staged_app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Heirloom"
# The login agent that runs the home host (registered from the app with SMAppService).
mkdir -p "$APP/Contents/Helpers" "$APP/Contents/Library/LaunchAgents"
cp "$HELPER_BIN" "$APP/Contents/Helpers/HeirloomHost"
strip -S -x "$APP/Contents/Helpers/HeirloomHost"
cp "$ROOT/Resources/LaunchAgents/"*.plist "$APP/Contents/Library/LaunchAgents/"
# Debug symbols name the object files and sources by their paths on this Mac; the app does
# not need them.
strip -S -x "$APP/Contents/MacOS/Heirloom"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$APP/Contents/Info.plist"
xcrun xcstringstool compile "$ROOT/Resources/Localizable.xcstrings" --output-directory "$APP/Contents/Resources"
# The catalog's keys are the Chinese text, so Chinese gets no table from the compiler. Without
# one, macOS would fall back to English (the development region), so write it: every key
# standing for itself.
mkdir -p "$APP/Contents/Resources/zh-Hans.lproj"
/usr/bin/python3 - "$ROOT/Resources/Localizable.xcstrings" "$APP/Contents/Resources/zh-Hans.lproj/Localizable.strings" <<'PY'
import json, plistlib, sys
strings = json.load(open(sys.argv[1]))["strings"]
table = {key: key for key, entry in strings.items() if entry.get("shouldTranslate", True)}
with open(sys.argv[2], "wb") as out:
    plistlib.dump(table, out, fmt=plistlib.FMT_BINARY)
PY
# Only whole translations go in: the few Japanese texts left from Strata would make the app
# speak two languages at once. English is complete.
rm -rf "$APP/Contents/Resources/ja.lproj"
# The icon.
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist"
fi

# Self-update (Sparkle, pinned in Package.swift; SwiftPM checks the framework's checksum).
mkdir -p "$APP/Contents/Frameworks"
ditto "$ROOT/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" \
      "$APP/Contents/Frameworks/Sparkle.framework"

# The home host: the service and the tools it runs (scripts/fetch-host-tools.sh pins and checks
# them; cached after the first build).
HOST="$APP/Contents/Resources/Host"
zsh "$ROOT/scripts/fetch-host-tools.sh"
mkdir -p "$HOST"
cp -R "$ROOT/build/host-tools/out/python" "$ROOT/build/host-tools/out/bin" "$ROOT/build/host-tools/out/exiftool" "$HOST/"
rm -f "$HOST/bin/".*-version
find "$HOST" -name __pycache__ -type d -prune -exec rm -rf {} +
for part in service immich; do
    [[ -d "$ROOT/Host/$part" ]] && rsync -a --exclude __pycache__ --exclude '*.pyc' "$ROOT/Host/$part" "$HOST/"
done

IDENTITY="${HEIRLOOM_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}"
# A release needs Apple's secure timestamp; everyday builds skip the round trip.
TIMESTAMP="--timestamp=none"
[[ -n "${HEIRLOOM_RELEASE:-}" ]] && TIMESTAMP="--timestamp"
# Inside out: every executable and library under Host and the helper first, then the app.
{ find "$HOST" -type f -print0; print -n -- "$APP/Contents/Helpers/HeirloomHost\0"; } | while IFS= read -r -d '' f; do
    if [[ "$(file -b "$f")" == Mach-O* ]]; then
        if [[ -n "$IDENTITY" ]]; then
            codesign --force --options runtime "$TIMESTAMP" --sign "$IDENTITY" "$f"
        else
            codesign --force --sign - --timestamp=none "$f"
        fi
    fi
done
# Sparkle's own helpers, then the framework, as Sparkle's documentation orders it.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
sign_sparkle() {
    local who=("$@")
    codesign --force "${who[@]}" "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
    codesign --force "${who[@]}" --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
    codesign --force "${who[@]}" "$SPARKLE/Versions/B/Autoupdate"
    codesign --force "${who[@]}" "$SPARKLE/Versions/B/Updater.app"
    codesign --force "${who[@]}" "$SPARKLE"
}
if [[ -n "$IDENTITY" ]]; then
    sign_sparkle --options runtime "$TIMESTAMP" --sign "$IDENTITY"
else
    sign_sparkle --sign - --timestamp=none
fi
if [[ -n "$IDENTITY" ]]; then
    codesign --force --options runtime "$TIMESTAMP" --sign "$IDENTITY" "$APP"
else
    codesign --force --sign - --timestamp=none "$APP"
fi
codesign --verify --strict --deep "$APP"
echo "Built $APP"

if [[ " $* " == *" --install "* ]]; then
    DEST_DIR="/Applications"
    [[ -w "$DEST_DIR" ]] || DEST_DIR="$HOME/Applications"
    mkdir -p "$DEST_DIR"
    DEST="$DEST_DIR/Heirloom.app"

    # Only the app itself has to quit. `Heirloom --mcp` servers started by AI assistants keep
    # running the old copy until they restart, which is fine.
    app_running() {
        local pid
        for pid in $(pgrep -x Heirloom); do
            [[ "$(ps -o args= -p "$pid")" == *--mcp* ]] || return 0
        done
        return 1
    }
    if app_running; then
        osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
        for _ in {1..20}; do app_running || break; sleep 0.25; done
        if app_running; then
            echo "Heirloom is still running; quit it and re-run." >&2
            exit 1
        fi
    fi

    rm -rf "$DEST"
    cp -R "$APP" "$DEST"
    _heirloom_remove_staged_app
    touch "$DEST"
    "$LSREGISTER" -f "$DEST"
    echo "Installed $DEST"
    if [[ " $* " == *" --open "* ]]; then open "$DEST"; fi
fi
