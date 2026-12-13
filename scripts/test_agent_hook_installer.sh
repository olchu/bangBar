#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/bangbar-agent-hook-installer.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT

xcrun swiftc \
    -module-cache-path "$test_dir/module-cache" \
    "$project_dir/BangBar/AgentHookInstaller.swift" \
    "$project_dir/Tests/AgentHookInstallerTests.swift" \
    -o "$test_dir/agent-hook-installer-tests"
"$test_dir/agent-hook-installer-tests"
