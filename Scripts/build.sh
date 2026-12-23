#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

name=Homeport
output="$PWD/dist"
work="$PWD/.build/package"
app="$work/$name.app"
contents="$app/Contents"
mkdir -p "$output" "$work" "$contents/MacOS" "$contents/Helpers" "$contents/Resources" "$work/$name.iconset"

(
    cd Link
    export MACOSX_DEPLOYMENT_TARGET=13.0
    cargo build --locked --release --target aarch64-apple-darwin --target x86_64-apple-darwin
    lipo -create target/{aarch64,x86_64}-apple-darwin/release/homeport-link -output "$contents/Helpers/homeport-link"
)
codesign --force --options runtime --sign - "$contents/Helpers/homeport-link"

for arch in arm64 x86_64; do
    swift build -c release --arch "$arch"
    binary="$(swift build -c release --arch "$arch" --show-bin-path)/$name"
    cp "$binary" "$work/$name-$arch"
done
lipo -create "$work/$name-arm64" "$work/$name-x86_64" -output "$contents/MacOS/$name"
swift Scripts/icon.swift "$work/$name.iconset"
iconutil -c icns "$work/$name.iconset" -o "$contents/Resources/$name.icns"
cp Resources/Info.plist "$contents/Info.plist"
digest="$(LC_ALL=C /usr/bin/shasum -a 256 "$contents/Helpers/homeport-link" | awk '{print $1}')"
plutil -insert HomeportLinkSHA256 -string "$digest" "$contents/Info.plist"
plutil -lint "$contents/Info.plist"
codesign --force --options runtime --sign - "$app"
codesign --verify --deep --strict --all-architectures --verbose "$app"
ditto "$app" "$output/$name.app"
ditto -c -k --keepParent "$app" "$output/$name.zip"
(cd "$output" && LC_ALL=C /usr/bin/shasum -a 256 "$name.zip" > "$name.zip.sha256")
echo "$output/$name.app"
