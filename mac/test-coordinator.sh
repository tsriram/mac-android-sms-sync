#!/bin/bash
# Runs the real sync coordinator against a fake phone on this Mac, with a temporary home folder.
# Give a message count, such as 50000, to test a large history instead of the ordinary scenarios.
set -euo pipefail
cd "$(dirname "$0")"
test_build_dir=$(mktemp -d "${TMPDIR:-/tmp}/smsync-coordinator-tests.XXXXXX")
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
for identity in phone replacement; do
    openssl req -x509 -sha256 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -pkeyopt ec_param_enc:named_curve -nodes \
        -keyout "$test_build_dir/$identity.key" -out "$test_build_dir/$identity.pem" \
        -days 1 -subj '/CN=SMSync' >"$test_build_dir/openssl.log" 2>&1
done
fingerprint=$(openssl x509 -in "$test_build_dir/phone.pem" -outform DER | shasum -a 256 | cut -d' ' -f1)
python3 Tests/fake_phone.py "$test_build_dir" >"$test_build_dir/server.log" 2>&1 &
fixture_pid=$!
sources=()
while IFS= read -r -d '' file; do sources+=("$file"); done \
    < <(find SMSync -name '*.swift' ! -name SMSyncApp.swift -print0)
optimize=(-Onone)
if [ $# -gt 0 ]; then optimize=(-O); fi # Measure what people run.
# DEBUG selects the file-based pairing store, so the login Keychain is never touched.
xcrun swiftc -parse-as-library -swift-version 5 "${optimize[@]}" -D DEBUG "${sources[@]}" Tests/SyncCoordinatorTests.swift \
    -module-name SMSyncCoordinatorTests -o "$test_build_dir/smsync-coordinator-tests" 2>&1 | { grep -E "error:" || true; }
mkdir -p "$test_build_dir/home/Library/Application Support" "$test_build_dir/home/Library/Preferences"
for _ in {1..300}; do
    if [ -f "$test_build_dir/ports" ]; then break; fi
    sleep 0.1
done
read -r port control < "$test_build_dir/ports"
CFFIXED_USER_HOME="$test_build_dir/home" "$test_build_dir/smsync-coordinator-tests" \
    "$port" "$control" "$fingerprint" "$test_build_dir/home" "$@"
