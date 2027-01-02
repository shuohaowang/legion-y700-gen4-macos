#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/build.sh --debug
export YUDI_CHECK_DIR="$PWD/.build/native-check"
mkdir -p "$YUDI_CHECK_DIR"
xcrun swiftc -parse-as-library -swift-version 5 Tests/NativeHost/main.swift -o "$YUDI_CHECK_DIR/YudiTestHost"
exec "$PWD/.build/YudiDebug.app/Contents/MacOS/Yudi" --self-check -AppleLanguages '(zh-Hans)' -AppleLocale 'zh_CN'
