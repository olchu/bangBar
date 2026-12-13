#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/bangbar-artwork-palette.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT

xcrun swiftc \
    -module-cache-path "$test_dir/module-cache" \
    "$project_dir/BangBar/ArtworkPalette.swift" \
    "$project_dir/Tests/ArtworkPaletteTests.swift" \
    -o "$test_dir/artwork-palette-tests"
"$test_dir/artwork-palette-tests"
