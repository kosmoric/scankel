#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-1.0.0}"
BUNDLE_DIR="build/linux/x64/release/bundle"
APP_DIR="build/AppDir"
DIST_DIR="dist"

if [[ ! -d "$BUNDLE_DIR" ]]; then
  echo "ERROR: Linux bundle not found at $BUNDLE_DIR. Run 'flutter build linux --release' first."
  exit 1
fi

rm -rf "$APP_DIR"
mkdir -p "$DIST_DIR"
mkdir -p "$APP_DIR/usr/bin"
mkdir -p "$APP_DIR/usr/share/applications"
mkdir -p "$APP_DIR/usr/share/icons/hicolor/256x256/apps"
mkdir -p "$APP_DIR/usr/share/metainfo"

cp -r "$BUNDLE_DIR"/* "$APP_DIR/usr/bin/"
cp packaging/linux/argonscanner.desktop "$APP_DIR/argonscanner.desktop"
cp packaging/linux/argonscanner.desktop "$APP_DIR/usr/share/applications/argonscanner.desktop"

ICON_SRC="assets/icon/argonscanner_256.png"
if [[ -f "$ICON_SRC" ]]; then
  cp "$ICON_SRC" "$APP_DIR/argonscanner.png"
  cp "$ICON_SRC" "$APP_DIR/usr/share/icons/hicolor/256x256/apps/argonscanner.png"
fi

cat > "$APP_DIR/AppRun" <<'EOF'
#!/usr/bin/env bash
HERE="$(dirname "$(readlink -f "${0}")")"
export LD_LIBRARY_PATH="${HERE}/usr/bin/lib:${LD_LIBRARY_PATH:-}"
exec "${HERE}/usr/bin/argon_scanner" "$@"
EOF
chmod +x "$APP_DIR/AppRun"

# Portable tar.gz archive as fallback
tar -czf "$DIST_DIR/ArgonScanner-${VERSION}-linux-x64.tar.gz" -C "$BUNDLE_DIR" .

# Download appimagetool and build AppImage
APPIMAGETOOL="/tmp/appimagetool-x86_64.AppImage"
if [[ ! -f "$APPIMAGETOOL" ]]; then
  wget -q -O "$APPIMAGETOOL" "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage"
  chmod +x "$APPIMAGETOOL"
fi

ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "$APPIMAGETOOL" \
  "$APP_DIR" \
  "$DIST_DIR/ArgonScanner-${VERSION}-x86_64.AppImage"

echo "Built $DIST_DIR/ArgonScanner-${VERSION}-x86_64.AppImage"
