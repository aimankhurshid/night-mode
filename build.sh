#!/bin/bash
# Builds "Night Mode.app" into ~/Applications, or into the folder given as the first argument.
set -euo pipefail
cd "$(dirname "$0")"
app="${1:-$HOME/Applications}/Night Mode.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
swiftc -O -target "$(uname -m)-apple-macos14.0" -parse-as-library -o "$app/Contents/MacOS/NightMode.new" NightMode.swift
mv -f "$app/Contents/MacOS/NightMode.new" "$app/Contents/MacOS/NightMode"
codesign -s - --force "$app"
echo "Built: $app"
