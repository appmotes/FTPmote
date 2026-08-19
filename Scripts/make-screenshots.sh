#!/usr/bin/env bash
# make-screenshots.sh — genererer billederne i docs/.
#
# Bemærk: det er renderinger af den faktiske UI-kode i rigtige størrelser, ikke
# skærmbilleder af den kørende app.

set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p docs

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Top-level kode kræver at filen hedder main.swift.
cp Scripts/make-screenshots.swift "$WORK/main.swift"

swiftc -o "$WORK/screenshots" \
  Sources/FTPmote/MenuView.swift \
  Sources/FTPmote/MenuBarIcon.swift \
  Sources/FTPmote/MenuBarPanel.swift \
  Sources/FTPmote/ConnectionEditor.swift \
  Sources/FTPmote/ConnectionStore.swift \
  Sources/FTPmote/SyncEngine.swift \
  Sources/FTPmote/SyncRunner.swift \
  Sources/FTPmote/FTPClient.swift \
  Sources/FTPmote/Keychain.swift \
  "$WORK/main.swift" \
  -target arm64-apple-macos14.0

(cd "$WORK" && ./screenshots "$OLDPWD/docs")
