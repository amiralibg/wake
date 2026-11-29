#!/bin/sh
# Installs popular extensions the way Wake does and checks each one in a real
# web view. Downloads from the Chrome Web Store (cached in build/extension-matrix).
# Usage: Scripts/extension-matrix/run.sh [extension id or name …]
set -e
cd "$(dirname "$0")/../.."
out=build/extension-matrix
mkdir -p "$out"
swiftc -swift-version 5 -O Wake/Features/Extensions/ZipExtractor.swift Wake/Features/Extensions/ExtensionCompat.swift Wake/Support/SharedScript.swift Scripts/extension-matrix/main.swift -o "$out/run"
"$out/run" "$@"
