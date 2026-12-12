#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/bangbar-file-converter.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT

xcrun swiftc \
    -module-cache-path "$test_dir/module-cache" \
    "$project_dir/BangBar/FileConverter.swift" \
    "$project_dir/Tests/FileConverterTests.swift" \
    -o "$test_dir/file-converter-tests"
"$test_dir/file-converter-tests"
