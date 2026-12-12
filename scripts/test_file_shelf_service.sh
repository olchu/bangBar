#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/bangbar-file-shelf-service.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT

xcrun swiftc \
    -module-cache-path "$test_dir/module-cache" \
    "$project_dir/BangBar/FileShelfService.swift" "$project_dir/BangBar/FileShelfImporter.swift" "$project_dir/BangBar/FileDragDetector.swift" "$project_dir/BangBar/PNGEncoding.swift" \
    "$project_dir/Tests/FileShelfServiceTests.swift" \
    -o "$test_dir/file-shelf-service-tests"
"$test_dir/file-shelf-service-tests"
