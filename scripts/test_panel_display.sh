#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/bangbar-panel-display.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT

xcrun swiftc \
    -module-cache-path "$test_dir/module-cache" \
    "$project_dir/BangBar/PanelDisplay.swift" \
    "$project_dir/Tests/PanelDisplayTests.swift" \
    -o "$test_dir/panel-display-tests"
"$test_dir/panel-display-tests"
