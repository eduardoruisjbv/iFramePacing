#!/bin/zsh
set -eu
cd "$(dirname "$0")"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/iFramePacing.app"
mkdir -p "$app/Contents/MacOS"
swiftc Timing.swift Tests/main.swift -o "$stage/tests"
"$stage/tests"
cat > "$app/Contents/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.eduardoruisjbv.iFramePacing</string>
<key>CFBundleExecutable</key><string>iFramePacing</string>
<key>CFBundleIconName</key><string>Pulse</string>
<key>CFBundleIconFile</key><string>Pulse</string>
<key>CFBundleName</key><string>iFramePacing</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
mkdir -p "$app/Contents/Resources"
xcrun actool Pulse.icon --compile "$app/Contents/Resources" --app-icon Pulse --platform macosx --minimum-deployment-target 26.0 --output-partial-info-plist "$stage/icon.plist"
swiftc -O App.swift Timing.swift Renderer.swift -o "$app/Contents/MacOS/iFramePacing"
codesign --force -s - "$app"
codesign --verify --strict "$app"
ditto "$app" iFramePacing.app
xattr -cr iFramePacing.app
