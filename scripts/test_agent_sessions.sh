#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/bangbar-agent-sessions.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT

xcrun swiftc \
    -module-cache-path "$test_dir/module-cache" \
    "$project_dir/BangBar/AgentSessions.swift" \
    "$project_dir/Tests/AgentSessionsTests.swift" \
    -o "$test_dir/agent-sessions-tests"
"$test_dir/agent-sessions-tests"
