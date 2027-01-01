#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
id_file="$HOME/Library/Application Support/TownRunners/bundle-id"
bundle_id="app.townrunners.TownRunners"
if [[ -f "$id_file" ]]; then bundle_id="$(cat "$id_file")"; fi
[[ "$bundle_id" =~ ^[a-zA-Z0-9.-]+$ ]] || exit 1
swift build -c release
app="$PWD/dist/Town Runners.app"
mkdir -p "$app/Contents/MacOS"
pkill -x TownRunners || true
cp "$(swift build -c release --show-bin-path)/TownRunners" "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<PLIST
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>TownRunners</string>
<key>CFBundleIdentifier</key><string>$bundle_id</string>
<key>CFBundleName</key><string>Town Runners</string>
<key>CFBundleDisplayName</key><string>Town Runners</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSLocalNetworkUsageDescription</key><string>Show 3D printers announcing their presence on your local network.</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
mkdir -p "$app/Contents/Resources"
cp Limac-LICENSE "$app/Contents/Resources/"
identity="${CODE_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identity="$(security find-identity -v -p codesigning | awk '/"Apple Development:/ && !seen {print $2;seen=1}')"
fi
codesign --force --sign "${identity:--}" "$app"
if [[ ${INSTALL_APP:-0} == 1 ]]; then
  mkdir -p ~/Applications
  ditto "$app" "$HOME/Applications/Town Runners.app"
  app="$HOME/Applications/Town Runners.app"
fi
if [[ ${1:-} == --debug ]]; then exec lldb "$app/Contents/MacOS/TownRunners"; fi
if [[ ${ENABLE_LOGIN:-0} == 1 ]]; then
  /usr/bin/open -n "$app" --args --enable-login
else
  /usr/bin/open -n "$app"
fi
case ${1:-} in
 --verify) sleep 2; pgrep -x TownRunners;;
 --logs) /usr/bin/log stream --predicate 'process == "TownRunners"';;
 --telemetry) /usr/bin/log stream --predicate 'process == "TownRunners"';;
esac
