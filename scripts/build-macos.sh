#!/bin/sh
# Builds dist/Justaboard.dmg: the desktop app (desktop/) with the engine (host/) inside, for
# Apple silicon and Intel. Run on macOS with Xcode, flutter and go.
#
# Signs ad hoc unless SIGN_IDENTITY names a Developer ID certificate. Ad hoc signatures change
# with every build, so macOS asks for the Accessibility permission again after each one.
set -eu
cd "$(dirname "$0")/.."
root=$(pwd)
identity=${SIGN_IDENTITY:--}

(cd desktop && flutter build macos --release --no-tree-shake-icons)
app="desktop/build/macos/Build/Products/Release/Justaboard.app"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for a in arm64 amd64; do
  (cd host && CGO_ENABLED=1 GOARCH=$a MACOSX_DEPLOYMENT_TARGET=15.0 go build -trimpath -ldflags "-s -w" -o "$tmp/host-$a" .)
done
lipo -create -output "$app/Contents/MacOS/justaboard-host" "$tmp/host-arm64" "$tmp/host-amd64"

codesign --force --options runtime --timestamp=none --sign "$identity" "$app/Contents/MacOS/justaboard-host"
codesign --force --options runtime --timestamp=none --sign "$identity" "$app"

mkdir -p "$tmp/dmg" dist
cp -R "$app" "$tmp/dmg/"
ln -s /Applications "$tmp/dmg/Applications"
hdiutil create -volname Justaboard -srcfolder "$tmp/dmg" -ov -format UDZO "$root/dist/Justaboard.dmg"
echo "dist/Justaboard.dmg"
