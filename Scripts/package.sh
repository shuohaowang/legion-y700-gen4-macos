#!/bin/bash
# Package only reproducible sources and the standalone, verified macOS app.
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/build.sh
version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
stage="$(mktemp -d "$PWD/.build/archive.XXXXXX")"
cleanup() {
  if [[ "$stage" == "$PWD"/.build/archive.?????? && -d "$stage" ]]; then
    rm -r "$stage"
  fi
}
trap cleanup EXIT
sourceZip="语滴-$version-源码.zip"
appZip="语滴-$version-macOS-arm64.zip"
mkdir -p "$stage/Yudi" "$stage/verify"
cp -R Package.swift README.md INSTALL.md .gitignore .swift-format Resources Scripts Sources Tests "$stage/Yudi/"
find "$stage/Yudi" -type f \( -name '.DS_Store' -o -name '._*' -o -name '*.log' \) -delete
ditto -c -k --norsrc --keepParent "$stage/Yudi" "$stage/$sourceZip"
ditto -c -k --norsrc --keepParent "Releases/语滴.app" "$stage/$appZip"
ditto -x -k "$stage/$appZip" "$stage/verify"
ditto -x -k "$stage/$sourceZip" "$stage/verify"
codesign --verify --strict --deep --verbose=2 "$stage/verify/语滴.app"
cmp "$stage/verify/语滴.app/Contents/MacOS/Yudi" "Releases/语滴.app/Contents/MacOS/Yudi"
diff -rq "$stage/Yudi" "$stage/verify/Yudi"
(
  cd "$stage"
  shasum -a 256 "$appZip" "$sourceZip" >SHA256SUMS.txt
  shasum -a 256 -c SHA256SUMS.txt
)
cp "$stage/$sourceZip" "$stage/$appZip" "$stage/SHA256SUMS.txt" Releases/
printf '%s\n' "Install: Releases/$appZip" "Backup: Releases/$sourceZip"
