#!/bin/bash
set -eu
cd "$(dirname "$0")"
app=.build/Astra.app
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Info.plist "$app/Contents/"
cp Sky.metal Sky.rgba config.example.json "$app/Contents/Resources/"
swiftc -target arm64-apple-macosx13.0 -O -whole-module-optimization -swift-version 5 main.swift Settings.swift Config.swift -o "$app/Contents/MacOS/Astra"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
