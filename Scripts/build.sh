#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

name=Homeport
output="$PWD/dist"
mkdir -p "$output" "$PWD/.build"
work="$(mktemp -d "$PWD/.build/package.XXXXXXXX")"
app="$work/$name.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" "$work/$name.iconset"

for arch in arm64 x86_64; do
    swift build -c release --arch "$arch"
    binary="$(swift build -c release --arch "$arch" --show-bin-path)/$name"
    cp "$binary" "$work/$name-$arch"
done
lipo -create "$work/$name-arm64" "$work/$name-x86_64" -output "$contents/MacOS/$name"
strip -S "$contents/MacOS/$name"
swift Scripts/icon.swift "$work/$name.iconset"
iconutil -c icns "$work/$name.iconset" -o "$contents/Resources/$name.icns"
cp Resources/Info.plist "$contents/Info.plist"
plutil -lint "$contents/Info.plist"
codesign --force --options runtime --sign - "$app"
codesign --verify --deep --strict --all-architectures --verbose "$app"

# Replace the entire bundle so an old embedded component cannot survive an upgrade.
if [[ -e "$output/$name.app" ]]; then
    mv "$output/$name.app" "$work/previous.app"
fi
mv "$app" "$output/$name.app"
ditto -c -k --keepParent "$output/$name.app" "$work/$name.zip"
mv "$work/$name.zip" "$output/$name.zip"
(cd "$output" && LC_ALL=C /usr/bin/shasum -a 256 "$name.zip" > "$name.zip.sha256")
echo "$output/$name.app"

if [[ "${1:-}" == "--dmg" ]]; then
    version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
    image="$name-$version.dmg"
    sips -s format png docs/images/harbor.svg --out "$work/banner.png" >/dev/null
    swift Scripts/installer.swift "$work"
    dmgbuild -s Scripts/dmg.py -D "work=$work" "$name" "$work/$image"
    hdiutil verify -quiet "$work/$image"
    mv "$work/$image" "$output/$image"
    (cd "$output" && LC_ALL=C /usr/bin/shasum -a 256 "$image" > "$image.sha256")
    echo "$output/$image"
fi
