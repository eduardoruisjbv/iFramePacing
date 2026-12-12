#!/bin/zsh
set -eu
cd "$(dirname "$0")"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/iFramePacing.app"
mkdir -p "$app/Contents/MacOS"
swiftc -O -parse-as-library -emit-module -emit-object -module-name FramePacingKit Sources/FramePacingKit/Aligned.swift -emit-module-path "$stage/FramePacingKit.swiftmodule" -o "$stage/Kit.o"
swiftc -I "$stage" "$stage/Kit.o" Timing.swift Tests/main.swift -o "$stage/tests"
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
helper="$app/Contents/Helpers/iFrameView.app"
mkdir -p "$helper/Contents/MacOS"
sed 's/iFramePacing/iFrameView/g;/CFBundleIcon/d' "$app/Contents/Info.plist" > "$helper/Contents/Info.plist"
swiftc -parse-as-library -O -I "$stage" "$stage/Kit.o" Integration/GameSource.swift Integration/Viewer.swift -o "$helper/Contents/MacOS/iFrameView"
codesign --force -s - "$helper"
swiftc -O -I "$stage" "$stage/Kit.o" App.swift Timing.swift Renderer.swift -o "$app/Contents/MacOS/iFramePacing"
codesign --force -s - "$app"
codesign --verify --strict "$app"
ditto "$app" iFramePacing.app
xattr -cr iFramePacing.app
