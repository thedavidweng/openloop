# ADR-0009: In-app updates through Sparkle

- Status: Accepted
- Date: 2026-12-06

## Context

The native app shipped without an in-app updater; updating meant downloading
a new DMG by hand. macOS gives non-App Store apps no update API, and the App
Store is not an option: its required App Sandbox would block the local engine
and bundled sidecars OpenLoop works with. Sparkle 2 is the de facto updater
for Developer ID apps: EdDSA-signed archives, a signed feed and the standard
update alert.

This decision copies Sukiru's Sparkle integration
(`thedavidweng/sukiru`, ADR 0015) rather than redesigning it.

## Decision

Embed Sparkle 2.10.0 (`exact:`) in the `OpenLoopAppKit` target only. `OpenLoopCLI`
must not depend on Sparkle. The `OpenLoopApp` executable links with
`-rpath @executable_path/../Frameworks` so the embedded framework resolves.

- The App menu has **Check for OpenLoop Updates…**, and Settings › General
  mirrors Sparkle's automatic-check preference. Sparkle's standard alert is
  the only update UI. Debug builds never start the updater.
- The feed is
  `https://github.com/thedavidweng/OpenLoop/releases/latest/download/appcast.xml`.
  Both the archive and the feed are EdDSA-signed (`SURequireSignedFeed`); the
  private key lives in the `SPARKLE_PRIVATE_KEY` release secret, backed up in
  Bitwarden Secrets Manager as `OPENLOOP_SPARKLE_PRIVATE_KEY`.
- `CFBundleVersion` equals the marketing version so Sparkle can order releases.
- The update archive is `OpenLoop_<version>_aarch64.zip`, a `ditto` of the
  notarized app. The DMG stays for first installs.
- The release build removes Sparkle's XPC services, which only sandboxed apps
  need, and re-signs the remaining Sparkle executables (`Autoupdate`,
  `Updater.app`, the framework) with the Developer ID identity before the app
  is signed and notarized.
- Releases must be published, non-prerelease for `releases/latest` (and thus
  the feed) to move: drafts and prereleases are invisible to it.
- Legacy Tauri installs (≤ v0.2.0) are not migrated. Their endpoint
  `https://api.github.com/repos/openmusic/openloop/releases/latest` belongs to
  an unrelated org (404), returns the wrong format, and v0.2.0 never granted
  the `updater:*` capability. They reinstall manually once; later versions
  update from inside the app.
- The Homebrew cask does not declare `auto_updates true` yet.

## Consequences

- Bumping Sparkle means changing the exact version in `native/Package.swift`
  and `native/Package.resolved` together.
- Losing the EdDSA key strands users on their current version unless the feed
  key is replaced in a manual reinstall.
