#!/bin/sh
# Builds libghostty-vt from Ghostty's source at the commit in
# Support/ghostty.commit, and packs it as build/vt/GhosttyVt.xcframework for
# SwiftPM. Zig's own xcframework step runs `xcodebuild`, which the command
# line tools do not have, so this script writes the xcframework's Info.plist
# itself. Nothing here is committed; a run with the same commit does nothing.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
commit=$(cat "$root/Support/ghostty.commit")
src="$root/build/ghostty"
out="$root/build/vt/GhosttyVt.xcframework"
stamp="$root/build/vt/commit"

if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$commit" ] && [ -d "$out" ]; then
    exit 0
fi

if [ ! -d "$src/.git" ]; then
    git init -q "$src"
    git -C "$src" remote add origin https://github.com/ghostty-org/ghostty.git
fi
git -C "$src" fetch -q --depth 1 origin "$commit"
git -C "$src" checkout -q --detach FETCH_HEAD
(cd "$src" && zig build -Demit-lib-vt -Doptimize=ReleaseFast)

lib="$out/macos-arm64"
rm -rf "$out"
mkdir -p "$lib/Headers"
cp "$src/zig-out/lib/libghostty-vt.a" "$lib/"
cp -R "$src/zig-out/include/ghostty" "$lib/Headers/"
cat >"$lib/Headers/module.modulemap" <<'EOF'
module GhosttyVt {
    umbrella header "ghostty/vt.h"
    export *
}
EOF
cat >"$out/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>AvailableLibraries</key>
    <array>
        <dict>
            <key>LibraryIdentifier</key>
            <string>macos-arm64</string>
            <key>LibraryPath</key>
            <string>libghostty-vt.a</string>
            <key>HeadersPath</key>
            <string>Headers</string>
            <key>SupportedArchitectures</key>
            <array>
                <string>arm64</string>
            </array>
            <key>SupportedPlatform</key>
            <string>macos</string>
        </dict>
    </array>
    <key>CFBundlePackageType</key>
    <string>XFWK</string>
    <key>XCFrameworkFormatVersion</key>
    <string>1.0</string>
</dict>
</plist>
EOF
echo "$commit" >"$stamp"
echo "build/vt/GhosttyVt.xcframework from Ghostty $commit"
