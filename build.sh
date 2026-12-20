#!/bin/zsh
# Builds a universal (Apple Silicon + Intel) MicLock.app and MicLock.zip for releases.
set -e
cd "$(dirname "$0")"
rm -rf MicLock.app MicLock.zip build && mkdir -p MicLock.app/Contents/MacOS build
cp Info.plist MicLock.app/Contents/
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $arch-apple-macos13.0 main.swift -o build/MicLock-$arch
done
lipo -create build/MicLock-arm64 build/MicLock-x86_64 -output MicLock.app/Contents/MacOS/MicLock
rm -rf build
codesign --force -s - MicLock.app
ditto -c -k --keepParent MicLock.app MicLock.zip
echo "built: $(pwd)/MicLock.app ($(lipo -archs MicLock.app/Contents/MacOS/MicLock)) and MicLock.zip"
