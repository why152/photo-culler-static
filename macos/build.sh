#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
app="output/照片筛选.app"
mkdir -p "$app/Contents/MacOS" output/native-module-cache
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
  -module-cache-path output/native-module-cache -parse-as-library \
  macos/PhotoLibrary.swift macos/ReviewModel.swift macos/PhotoImage.swift macos/PhotoCuller.swift \
  -o "$app/Contents/MacOS/PhotoCuller"
cp macos/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
