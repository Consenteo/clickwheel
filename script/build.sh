#!/bin/zsh
# Builds build/Clickwheel.app and signs it, so macOS remembers the permissions you grant.
#   script/build.sh [debug|release]      (OUT=<folder> builds somewhere else)
set -e
cd "${0:A:h}/.."
CONFIG=${1:-release}
swift build -c $CONFIG --quiet
BIN=$(swift build -c $CONFIG --show-bin-path)/Clickwheel
APP=${OUT:-build}/Clickwheel.app
rm -rf $APP && mkdir -p $APP/Contents/{MacOS,Resources}
cp $BIN $APP/Contents/MacOS/
cp Resources/*.{heic,json,wav,icns} $APP/Contents/Resources/
cat > $APP/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.consenteo.clickwheel</string>
<key>CFBundleName</key><string>Clickwheel</string>
<key>CFBundleExecutable</key><string>Clickwheel</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>NSHumanReadableCopyright</key><string>Made by Consenteo. MIT License.</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>LSApplicationCategoryType</key><string>public.app-category.music</string>
<key>NSAppleEventsUsageDescription</key><string>Clickwheel plays, pauses and skips songs in Music and Spotify.</string>
<key>NSAppleMusicUsageDescription</key><string>Clickwheel shows your playlists, albums and artists on its screen.</string>
</dict></plist>
P
ID=$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')
codesign --force --sign "${ID:--}" $APP
echo "$APP"
