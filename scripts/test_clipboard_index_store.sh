#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/bangbar-clipboard-index-store.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT

xcrun swiftc \
    -module-cache-path "$test_dir/module-cache" \
    "$project_dir/BangBar/ClipboardIndexStore.swift" "$project_dir/BangBar/ClipboardHistoryItem.swift" \
    "$project_dir/Tests/ClipboardIndexStoreTests.swift" \
    -o "$test_dir/clipboard-index-store-tests"
"$test_dir/clipboard-index-store-tests"
