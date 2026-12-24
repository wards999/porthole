#!/bin/bash
# Builds build/Porthole.app and a disk image of it. The app is for Apple Silicon.
# ARCH=x86_64 exists only so Intel build machines can try it when no Apple Silicon ones are free.
set -euo pipefail
cd "$(dirname "$0")/.."

version="${VERSION:-0.2.0}" # VERSION is only for trying an update on build machines.
flags=(-c release --arch "${ARCH:-arm64}" -Xswiftc -Osize)
# Lets an update come from this disk. Never used for the app people download.
[ "${TESTING:-}" = 1 ] && flags+=(-Xswiftc -DTESTING)
swift build "${flags[@]}"
app="build/Porthole.app"
rm -rf build
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/AppIcon.iconset
for size in 16 32 128 256 512; do
  sips -z $size $size Icon/icon.png --out "build/AppIcon.iconset/icon_${size}x${size}.png" > /dev/null
  sips -z $((size * 2)) $((size * 2)) Icon/icon.png --out "build/AppIcon.iconset/icon_${size}x${size}@2x.png" > /dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
rm -rf build/AppIcon.iconset
cp "$(swift build "${flags[@]}" --show-bin-path)/Porthole" "$app/Contents/MacOS/Porthole"
strip -x "$app/Contents/MacOS/Porthole"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.wards999.porthole</string>
<key>CFBundleName</key><string>Porthole</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleExecutable</key><string>Porthole</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>${GITHUB_RUN_NUMBER:-1}</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist"

# macOS ties the Accessibility and Screen Recording permissions to the signature. With a certificate
# in MAC_SIGN_P12 and MAC_SIGN_PASSWORD they survive updates; without one, each new build must be
# allowed again. Neither kind is notarized.
if [ -n "${MAC_SIGN_P12:-}" ] && [ -n "${MAC_SIGN_PASSWORD:-}" ]; then
  keychain="$RUNNER_TEMP/sign.keychain-db"; secret="$(uuidgen)"
  security create-keychain -p "$secret" "$keychain"
  security unlock-keychain -p "$secret" "$keychain"
  echo "$MAC_SIGN_P12" | base64 --decode > "$RUNNER_TEMP/sign.p12"
  security import "$RUNNER_TEMP/sign.p12" -k "$keychain" -P "$MAC_SIGN_PASSWORD" -T /usr/bin/codesign
  rm -f "$RUNNER_TEMP/sign.p12"
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$secret" "$keychain" > /dev/null
  security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')
  security find-certificate -p "$keychain" > "$RUNNER_TEMP/sign.pem"
  sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$RUNNER_TEMP/sign.pem"
  identity="$(security find-identity -v -p codesigning "$keychain" | awk '/1\)/ { print $2 }')"
  codesign --force --sign "$identity" --keychain "$keychain" "$app"
else
  codesign --force --sign - "$app"
fi
codesign --verify --strict "$app"
codesign -d -r- "$app"

mkdir build/dmg
ditto "$app" build/dmg/Porthole.app
ln -s /Applications build/dmg/Applications
# hdiutil sometimes reports "Resource busy" on build machines, so allow a few tries.
for try in 1 2 3; do
  hdiutil create -volname Porthole -srcfolder build/dmg -format UDZO -ov "build/Porthole-$version.dmg" && break
  [ "$try" = 3 ] && exit 1
  sleep 5
done
rm -rf build/dmg
ls -l "$app/Contents/MacOS/Porthole" build/*.dmg
