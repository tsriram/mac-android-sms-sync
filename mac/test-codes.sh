#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
test_build_dir=$(mktemp -d "${TMPDIR:-/tmp}/smsync-code-tests.XXXXXX")
trap 'rm -rf "$test_build_dir"' EXIT
xcrun swiftc -parse-as-library SMSync/Services/OTPDetector.swift Tests/OTPDetectorTests.swift -o "$test_build_dir/code-tests"
"$test_build_dir/code-tests"
