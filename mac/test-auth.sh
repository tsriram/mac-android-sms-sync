#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
test_build_dir=$(mktemp -d "${TMPDIR:-/tmp}/smsync-auth-tests.XXXXXX")
trap 'rm -rf "$test_build_dir"' EXIT

xcrun swiftc -parse-as-library \
    SMSync/Services/SMSSyncClient.swift \
    SMSync/Services/PhoneEndpoint.swift \
    SMSync/Services/SecureConnection.swift \
    SMSync/Services/PairingCredentialStore.swift \
    SMSync/Services/PairingOffer.swift \
    Tests/SMSSyncClientAuthTests.swift \
    -o "$test_build_dir/auth-tests"
"$test_build_dir/auth-tests"
