#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
test_build_dir=$(mktemp -d "${TMPDIR:-/tmp}/smsync-database-tests.XXXXXX")
trap 'rm -rf "$test_build_dir"' EXIT
xcrun swiftc -parse-as-library -D SMSYNC_DATABASE_TEST \
    SMSync/Models/SMSDatabase.swift SMSync/Models/SMSyncEntities.swift \
    SMSync/Models/Conversation.swift SMSync/Models/SMSMessage.swift \
    SMSync/Services/SMSSyncClient.swift SMSync/Services/PhoneEndpoint.swift \
    SMSync/Services/SecureConnection.swift SMSync/Services/PairingOffer.swift SMSync/Services/PairingCredentialStore.swift \
    Tests/SMSDatabaseTests.swift -o "$test_build_dir/database-tests"
"$test_build_dir/database-tests"
