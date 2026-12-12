#!/bin/zsh
set -e
cd "$(dirname "$0")"
rm -rf MicLock.app && mkdir -p MicLock.app/Contents/MacOS
cp Info.plist MicLock.app/Contents/
swiftc -O -swift-version 5 main.swift -o MicLock.app/Contents/MacOS/MicLock
codesign --force -s - MicLock.app
echo "built: $(pwd)/MicLock.app"
