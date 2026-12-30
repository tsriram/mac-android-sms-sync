#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

usage() {
    echo "Usage: $0 [debug|release]"
    echo "debug: host architecture, build/SMSync.app (default)"
    echo "release: optimized arm64 + x86_64, build/release/SMSync.app"
    echo "Both modes use ad-hoc signing for local use, not public distribution."
}

if [[ $# -gt 1 ]]; then usage >&2; exit 2; fi
configuration="${1:-debug}"
case "$configuration" in
    debug) output_dir="build" ;;
    release) output_dir="build/release" ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
esac

# Assemble and check a fresh bundle before replacing an existing local artifact.
mkdir -p "$output_dir"
staging_dir=$(mktemp -d "$output_dir/.smsync-package.XXXXXX")
trap 'rm -rf "$staging_dir"' EXIT
staged_app="$staging_dir/SMSync.app"
mkdir -p "$staged_app/Contents/MacOS" "$staged_app/Contents/Resources"

if [[ "$configuration" == release ]]; then
    for architecture in arm64 x86_64; do
        triple="$architecture-apple-macosx13.0"
        swift build --configuration release --triple "$triple" --product SMSync
        binary_dir=$(swift build --configuration release --triple "$triple" --show-bin-path)
        cp "$binary_dir/SMSync" "$staging_dir/SMSync-$architecture"
    done
    xcrun lipo -create "$staging_dir/SMSync-arm64" "$staging_dir/SMSync-x86_64" \
        -output "$staged_app/Contents/MacOS/SMSync"
    xcrun lipo "$staged_app/Contents/MacOS/SMSync" -verify_arch arm64 x86_64
else
    swift build --configuration debug --product SMSync
    binary_dir=$(swift build --configuration debug --show-bin-path)
    cp "$binary_dir/SMSync" "$staged_app/Contents/MacOS/SMSync"
fi

cp SMSync/Resources/Info.plist "$staged_app/Contents/Info.plist"
cp SMSync/Resources/AppIcon.icns "$staged_app/Contents/Resources/AppIcon.icns"
plutil -lint "$staged_app/Contents/Info.plist"
# A local signature preserves entitlements; this is not Developer ID signing.
codesign --force --sign - --entitlements SMSync/Resources/SMSync.entitlements "$staged_app"
codesign --verify --strict "$staged_app"

# Keep the previous app until the new bundle has built and passed packaging checks.
if [[ -e "$output_dir/SMSync.app" || -L "$output_dir/SMSync.app" ]]; then
    mv "$output_dir/SMSync.app" "$staging_dir/previous.app"
fi
if ! mv "$staged_app" "$output_dir/SMSync.app"; then
    if [[ -e "$staging_dir/previous.app" || -L "$staging_dir/previous.app" ]]; then
        if ! mv "$staging_dir/previous.app" "$output_dir/SMSync.app"; then
            trap - EXIT
            echo "Could not restore the previous app; preserved at $staging_dir/previous.app" >&2
        fi
    fi
    exit 1
fi

echo "Built locally signed $configuration app: $output_dir/SMSync.app"
echo "Public distribution still requires Developer ID signing and notarization."
