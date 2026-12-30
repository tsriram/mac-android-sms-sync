#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
test_build_dir=$(mktemp -d "${TMPDIR:-/tmp}/smsync-file-tests.XXXXXX")
trap 'rm -rf "$test_build_dir"' EXIT
for configuration in debug release; do
    flags=(-D SMSYNC_FILE_TEST)
    if [[ "$configuration" == debug ]]; then flags+=(-D DEBUG); fi
    xcrun swiftc -parse-as-library "${flags[@]}" \
        SMSync/Services/SecureConnection.swift \
        SMSync/Services/PhoneEndpoint.swift \
        SMSync/Services/PairingCredentialStore.swift \
        SMSync/Services/FilePairingStore.swift \
        SMSync/Services/PairingStoreFactory.swift \
        Tests/FilePairingStoreTests.swift -o "$test_build_dir/$configuration-tests"
    "$test_build_dir/$configuration-tests"
done
