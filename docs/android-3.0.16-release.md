# Android 3.0.16 (106) release candidate

Package: `cab.reported.nyc`. Based on merged `main` at `b8ef309f`, with pending
Android fixes and the newer media-compression/storage work integrated.

## Google Play release notes

Improved photo and video uploads, with automatic compression for large files while
preserving supported location and capture-time metadata. Added storage checks and
maintenance-mode messaging. Improved viewing photos and managing pending reports.

## Build and verify

From this checkout in PowerShell, with Doppler configured:

```powershell
doppler run --project example-project --config prd -- node tools/prepare-android-production.mjs
python tools/verify-android-production.py
```

The build script requires the existing production Parse app ID/client key, Maps
key and upload-signing secrets. It deliberately uses
`https://parseapi.back4app.com` as the bundled release endpoint; this is not a
server migration. Debug builds use the test Parse endpoint. Temporary signing
material is removed when the build exits normally or reports an error.

Bundle: `native/androidApp/build/outputs/bundle/release/androidApp-release.aab`.
R8 mapping: `native/androidApp/build/outputs/mapping/release/mapping.txt`.

## Preparation results (December 10, 2026)

- Signed release bundle built successfully: 191,626,620 bytes (191.6 MB).
- SHA-256: `831f66ca5031078fda2378aee029a1dbe7febd2dd9d52b069cf8f8376a79beca`.
- 41 tests passed (34 shared and 7 Android), none skipped or failed.
- Release lint passed: 87 warnings and 15 hints, no errors. Warnings remain in
  existing code and are not equivalent to a complete device compatibility test.
- JAR signature verified; signer matches the configured Reported upload certificate.
- All packaged 64-bit native libraries have ELF load alignment of at least 16 KB.
- Bundled production endpoint, version, non-debug build and presence of Maps/app
  configuration verified. Debug compression fixtures are absent.
- Existing Play production remains 3.0.15 (105). No new bundle was uploaded and no
  production rollout started. Temporary inspection edit was discarded.

## Before publishing

- Confirm live Firebase `reported_parse_server_url` and any conditional values
  point at the intended production server. The available Play service account
  returned HTTP 403 when reading Remote Config; this was not verified or changed.
- Confirm `reported_read_only` and `reported_media_upload_max_mb` (default 20 MB).
  Do not disable a planned maintenance period merely to publish a build.
- Smoke-test production Google sign-in and a real upload before rollout. Automated
  checks do not submit any real reports.
- The existing mask-review UI is included, but its production backend integration
  has not been end-to-end verified in this preparation.
- Upload the signed AAB to Play, inspect validation/pre-launch results, and obtain
  approval before starting production rollout. No Play release is published by
  either preparation script.

Existing locally saved sessions are not intentionally cleared by these changes.
A future backend cutover must preserve and validate the original session records.

## Production submission

At the user's explicit request, the verified AAB was uploaded, accepted and the
production edit validated and committed on December 10, 2026 at 14:03 EST.
Track: `production`; release: `3.0.16 (106)`; requested rollout status: `completed`
(all eligible users, subject to Play review/processing and publishing controls).
No existing review was cancelled. This does not independently confirm store
availability on users' devices. Previous preparation results above describe the
state before this submission. Receipt: `native/build/production-106-publish.json`.
