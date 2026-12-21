#!/usr/bin/env bash
# Type-check the independent SwiftUI, model, and AppKit sources without resolving
# the network SDK. Also parse the entire app, including its composition root.
set -euo pipefail
cd "$(dirname "$0")/.."
sources=()
for file in apps/macos/ProjectOS/*.swift; do
  case "$file" in
    */Service.swift|*/ProjectOSApp.swift) ;;
    *) sources+=("$file");;
  esac
done
swiftc -frontend -parse apps/macos/ProjectOS/*.swift
swiftc -typecheck -swift-version 6 -target "$(uname -m)-apple-macosx15.0" "${sources[@]}"
