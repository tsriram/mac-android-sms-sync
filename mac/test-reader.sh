#!/bin/bash
# Exercises the reader window's lists off screen, with a temporary history and home folder.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d "${TMPDIR:-/tmp}/smsync-reader-tests.XXXXXX")
trap 'rm -rf "$work"' EXIT
sources=()
while IFS= read -r -d '' file; do sources+=("$file"); done \
    < <(find SMSync -name '*.swift' ! -name SMSyncApp.swift -print0)
# DEBUG selects the file-based pairing store, so the login Keychain is never touched.
xcrun swiftc -parse-as-library -swift-version 5 -D DEBUG -D SMSYNC_DATABASE_TEST "${sources[@]}" Tests/ReaderTests.swift \
    -module-name SMSyncReaderTests -o "$work/reader-tests" 2>&1 | { grep -E "error:" || true; }
mkdir -p "$work/home/Library/Application Support" "$work/home/Library/Preferences"
CFFIXED_USER_HOME="$work/home" "$work/reader-tests"
