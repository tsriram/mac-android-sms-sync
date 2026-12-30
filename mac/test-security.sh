#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
test_build_dir=$(mktemp -d "${TMPDIR:-/tmp}/smsync-security-tests.XXXXXX")
fixture_pid=""
cleanup() {
    test_status=$?
    if [ -n "$fixture_pid" ]; then
        kill "$fixture_pid" 2>/dev/null || true
        wait "$fixture_pid" 2>/dev/null || true
    fi
    if [ "$test_status" -ne 0 ] && [ -f "$test_build_dir/server.log" ]; then cat "$test_build_dir/server.log"; fi
    rm -rf "$test_build_dir"
}
trap cleanup EXIT
openssl req -x509 -sha256 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -pkeyopt ec_param_enc:named_curve -nodes \
    -keyout "$test_build_dir/key.pem" -out "$test_build_dir/cert.pem" \
    -days 1 -subj '/CN=SMSync' >"$test_build_dir/openssl.log" 2>&1
openssl x509 -in "$test_build_dir/cert.pem" -outform DER -out "$test_build_dir/cert.der"
fingerprint=$(python3 -c 'import hashlib, pathlib, sys; print(hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())' "$test_build_dir/cert.der")
python3 Tests/tls_fixture.py "$test_build_dir" >"$test_build_dir/server.log" 2>&1 &
fixture_pid=$!
for attempt in {1..50}; do
    if [ -f "$test_build_dir/port" ]; then break; fi
    sleep 0.1
done
xcrun swiftc -parse-as-library \
    SMSync/Services/SMSSyncClient.swift \
    SMSync/Services/PhoneEndpoint.swift \
    SMSync/Services/SecureConnection.swift \
    SMSync/Services/PairingCredentialStore.swift \
    SMSync/Services/PairingOffer.swift \
    SMSync/Services/PairingManager.swift \
    SMSync/Services/FilePairingStore.swift \
    SMSync/Services/PairingStoreFactory.swift \
    Tests/SecureConnectionTests.swift -o "$test_build_dir/security-tests"
"$test_build_dir/security-tests" "$(cat "$test_build_dir/port")" "$fingerprint" "$test_build_dir/events"
