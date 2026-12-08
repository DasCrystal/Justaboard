#!/bin/sh
# Builds dist/Justaboard-<arch>.AppImage: the desktop app (desktop/) with the engine (host/).
# Needs flutter, go, and appimagetool (https://github.com/AppImage/appimagetool) on PATH.
set -eu
cd "$(dirname "$0")/.."
root=$(pwd)
arch=$(uname -m)

(cd desktop && flutter build linux --release --no-tree-shake-icons)
bundle="desktop/build/linux/$( [ "$arch" = aarch64 ] && echo arm64 || echo x64 )/release/bundle"
(cd host && CGO_ENABLED=0 go build -trimpath -ldflags "-s -w" -o "$root/$bundle/justaboard-host" .)

appdir=$(mktemp -d)
trap 'rm -rf "$appdir"' EXIT
cp -r "$bundle"/. "$appdir"
cp desktop/assets/icon.png "$appdir/justaboard.png"
cat > "$appdir/justaboard.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Justaboard
Comment=Android 繪圖板、觸控板與快捷鍵
Exec=justaboard
Icon=justaboard
Categories=Utility;
Terminal=false
DESKTOP
cat > "$appdir/AppRun" <<'APPRUN'
#!/bin/sh
exec "$APPDIR/justaboard" "$@"
APPRUN
chmod +x "$appdir/AppRun"
# mktemp makes the directory private; the AppImage has to be readable by everyone who runs it.
chmod -R a+rX "$appdir"

mkdir -p dist
ARCH=$arch appimagetool --no-appstream "$appdir" "dist/Justaboard-$arch.AppImage"
echo "dist/Justaboard-$arch.AppImage"
