# Release packaging

## Mac local bundles

From the repository root:

```sh
# Host architecture, debug configuration (default).
bash mac/build-app.sh debug

# Optimized executable containing Apple Silicon and Intel slices.
bash mac/build-app.sh release
```

Outputs are `mac/build/SMSync.app` and `mac/build/release/SMSync.app`, respectively.
The script builds each release architecture explicitly with a macOS 13.0 deployment
target, gets its output path from SwiftPM, and combines the executables with `lipo`.
The minimum OS also appears in Package.swift and the bundled Info.plist; keep these
three declarations aligned when changing OS support.

Both modes copy the application Info.plist and apply the existing network/Bluetooth
entitlements using an ad-hoc signature. The script checks plist syntax and the bundle
signature; release packaging also requires both arm64 and x86_64 slices. It assembles
in a temporary directory and replaces the prior artifact only after these steps
succeed. Debug and release artifacts are separate. It does not launch the app,
register a login item, request permissions, upload, or install anything.

The package manifest excludes the plist and entitlement files from SwiftPM source
handling because the bundle script owns their placement/signing. No runtime resource
bundle is currently required. Future images, localized resources, or other assets
must be incorporated into packaging when introduced.

**These are local development artifacts, not public release downloads.** An ad-hoc
signature does not establish a trusted publisher or satisfy notarization. Compiling
both architectures does not establish runtime support on Intel or macOS 13. Builds
are repeatable commands, not yet proven byte-for-byte reproducible artifacts; record
the source revision, Swift/Xcode SDK toolchain, and version for eventual releases.

## Remaining release work

- Mac Developer ID signing with hardened runtime, entitlement review, notarization,
  stapling, and Gatekeeper acceptance on a clean installation.
- Mac application icon/assets, distributable archive/installer, update policy and
  delivery mechanism, and version/build-number discipline.
- Signed Android release packaging and key management, optimized release configuration,
  artifact/version checks, and the intended installer/store distribution path.
- Build provenance/checksums and reproducibility, installation/upgrade/recovery checks,
  supported OS/architecture runtime checks, and the release gates in TODO.md.

Signing credentials, notarization credentials, and any store accounts remain external
inputs. Never commit private keys or credentials. Android permission/distribution
requirements are tracked in `ANDROID_DISTRIBUTION.md`; this packaging work does not
complete those gates.
