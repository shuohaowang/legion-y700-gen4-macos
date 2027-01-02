#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
configuration=release
name="语滴"
out="Releases"
if [[ "${1:-}" == "--debug" ]]; then configuration=debug; name="YudiDebug"; out=".build"; fi
mkdir -p Releases .build
flags=(-O -whole-module-optimization)
if [[ "$configuration" == debug ]]; then flags=(-Onone -D DEBUG); fi
staging="$(mktemp -d "$PWD/.build/package.XXXXXX")"
cleanup() {
  if [[ -d "$staging/previous.app" && ! -e "$out/$name.app" ]]; then
    mv "$staging/previous.app" "$out/$name.app" || return
  fi
  if [[ "$staging" == "$PWD"/.build/package.?????? && -d "$staging" ]]; then
    rm -r "$staging"
  fi
}
trap cleanup EXIT
app="$staging/$name.app"
mkdir -p "$app/Contents/Resources/zh-Hans.lproj" "$app/Contents/MacOS"
# SwiftPM can link a product with the deployment target as its SDK version.
# Link the app against the selected SDK so native macOS 26+ styling is enabled.
xcrun swiftc -parse-as-library -swift-version 5 -target arm64-apple-macos15.0 \
  -sdk "$(xcrun --sdk macosx --show-sdk-path)" -module-name Yudi \
  "${flags[@]}" Sources/Yudi/*.swift -o "$app/Contents/MacOS/Yudi"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns Resources/THIRD-PARTY-NOTICES.txt "$app/Contents/Resources/"
if [[ "$configuration" == debug ]]; then
  plutil -replace CFBundleIdentifier -string app.yudi.testdriver "$app/Contents/Info.plist"
fi
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign "${YUDI_SIGN_IDENTITY:--}" --timestamp=none "$app"
codesign --verify --strict --deep "$app"
if [[ -e "$out/$name.app" ]]; then
  existing="$(plutil -extract CFBundleIdentifier raw "$out/$name.app/Contents/Info.plist")"
  test "$existing" = "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")"
  mv "$out/$name.app" "$staging/previous.app"
fi
mv "$app" "$out/"
printf '%s\n' "Built $out/$name.app"
