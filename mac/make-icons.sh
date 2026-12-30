#!/bin/bash
# Recreates the app icons for both platforms from SMSync/Views/AppMark.swift.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d "${TMPDIR:-/tmp}/smsync-icons.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/AppIcon.iconset"
xcrun swiftc -parse-as-library -swift-version 5 SMSync/Views/AppMark.swift make-icons.swift -o "$work/make-icons"
"$work/make-icons" "$work/AppIcon.iconset" ../android/app/src/main/res
iconutil -c icns "$work/AppIcon.iconset" -o SMSync/Resources/AppIcon.icns
