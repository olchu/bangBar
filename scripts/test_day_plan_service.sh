#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/bangbar-day-plan-service.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT

xcrun swiftc \
    -module-cache-path "$test_dir/module-cache" \
    "$project_dir/BangBar/DayPlanService.swift" "$project_dir/BangBar/DayIdentifier.swift" \
    "$project_dir/Tests/DayPlanServiceTests.swift" \
    -o "$test_dir/day-plan-service-tests"
"$test_dir/day-plan-service-tests"
