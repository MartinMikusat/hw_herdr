#!/bin/sh
# bundle.sh <app_dir> <binary> <version>
#
# Creates a minimal LSUIElement .app bundle around an already built binary and
# ad-hoc signs it. build.sh packages the release artifact with it, and the
# release tool signs and notarizes that bundle.
set -eu

APP_DIR=$1
BINARY=$2
VERSION=$3
BUNDLE_ID=com.halwayland.hw-herdr
EXECUTABLE="$APP_DIR/Contents/MacOS/hw_herdr"

MINOS=$(vtool -show-build "$BINARY" 2>/dev/null | awk '/minos/ {print $2; exit}')
MINOS=${MINOS:-14.0}

mkdir -p "$APP_DIR/Contents/MacOS"
cp -f "$BINARY" "$EXECUTABLE"
mkdir -p "$APP_DIR/Contents/Resources"
cp -f "$(dirname -- "$0")/assets/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"

cat > "$APP_DIR/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key>
	<string>hw_herdr</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>$BUNDLE_ID</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>hw_herdr</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$VERSION</string>
	<key>CFBundleVersion</key>
	<string>$VERSION</string>
	<key>LSApplicationCategoryType</key>
	<string>public.app-category.developer-tools</string>
	<key>LSMinimumSystemVersion</key>
	<string>$MINOS</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSHighResolutionCapable</key>
	<true/>
</dict>
</plist>
EOF

# Ad-hoc signing for local builds; release_macos.py replaces this with Developer ID.
codesign --force --sign - "$APP_DIR" >/dev/null 2>&1 || true
