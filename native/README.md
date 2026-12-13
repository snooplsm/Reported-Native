# Native apps

## Structure

- `androidApp/`: Jetpack Compose Android UI and platform integrations.
- `iosApp/`: SwiftUI iOS UI and platform integrations.
- `shared/`: Kotlin Multiplatform API clients, authentication, profile, reports, session storage, drafts, and use cases.

Both apps use unidirectional data flow. See [UDF.md](UDF.md) for the state/action/effect contract.
The native apps include media capture and selection, location, complaint animations, report submission, social sign-in, and on-device analysis features.

## Prerequisites

- Android: JDK 21, Android SDK, and an emulator or connected device. Use the checked-in Gradle wrapper.
- iOS: macOS, Xcode with the iOS SDK, XcodeGen, and JDK 21 for the shared Kotlin framework build.
- Configure Parse before building, as described below. Google sign-in and other provider integrations also require configuration for your own accounts; see `androidApp/build.gradle.kts` and `iosApp/project.yml` for supported settings.

## Android

From this directory:

```sh
./gradlew :androidApp:assembleDebug
./gradlew :androidApp:installDebug
```

Set `sdk.dir` in ignored `local.properties` if your Android SDK is not found automatically.

## iOS

From this directory:

```sh
cd iosApp
python3 scripts/prepare-onnxruntime.py
xcodegen generate
open ReportediOS.xcodeproj
```

Select the `ReportediOS` scheme and an installed simulator, then Run. Xcode resolves Swift packages and builds the shared Kotlin framework. Physical-device and distribution builds require your own Apple signing setup.
Regenerate the Xcode project after changing `project.yml`.
Keep code signing enabled for simulator builds (ad-hoc identity `-` works from
`xcodebuild`). Do not use `CODE_SIGNING_ALLOWED=NO`: it strips the keychain
entitlements needed by Google sign-in, Firebase installations, and saved sessions,
causing Security error `-34018` even though the app launches.

ONNX Runtime is pinned to 1.32.0 on Android and iOS. The iOS preparation step
verifies Microsoft's NuGet binary against its published SHA-512 and downloads
matching Objective-C bindings from the pinned official release commit. It avoids
the unavailable upstream Swift-package repository and keeps generated dependencies
out of Git. Python 3.9 or newer is required. To reuse a download, pass
`--nuget /path/to/microsoft.ml.onnxruntime.1.32.0.nupkg`.

## Parse configuration

### Mobile media upload size

Firebase Remote Config `reported_media_upload_max_mb` defaults to 20 decimal MB
per file; valid integer values are 1–100. Larger photos use a bounded JPEG-quality
search and dimension reduction, retaining supported capture EXIF/GPS metadata.
Larger videos display a compression notice. Resolution is reduced from 4K to
1440p, then to 1080p if necessary, before searching lower bitrates. Every attempt
starts from the original, preserves the full clip and supported capture metadata,
and does not upscale smaller videos. Originals are not
modified. If an upload copy cannot fit safely, submission stops and keeps the draft.
Before each compression pass, free cache storage must be at least the source file
size; insufficient or unverifiable storage prevents compression with an error.
The parameter is included in the template; publishing it is a separate operation.

### Read-only maintenance mode

Publish the Firebase Remote Config boolean `reported_read_only=true` to pause
mobile uploads, submissions, account creation/social sign-in, profile/report edits,
deletes, and background mask-review writes. Report browsing and password sign-in
remain available. Both apps display a persistent notice; local drafts are retained.
Set it back to `false` to resume writes (the bundled default is `false`).
Real-time Remote Config listeners activate updates while the app is running;
otherwise the last activated value is used until a successful fetch. The Firebase
Remote Config Realtime API must be enabled. Already-sent requests cannot be undone.
This requires an updated mobile build and is not a server security boundary:
enforce maintenance on the backend as well to cover older apps and other clients.

Set these environment variables before running Gradle or `xcodebuild`:

```bash
export REPORTED_PARSE_SERVER_URL="https://your-parse-server.example"
export REPORTED_PARSE_APPLICATION_ID="your-application-id"
export REPORTED_PARSE_JAVASCRIPT_KEY="your-client-key"
```

For local development, both builds also read these names as `NAME=value` entries
in ignored `native/local.properties`. Environment variables take precedence.
Android additionally supports Gradle properties. Missing or blank settings fail
the build. CI should supply all three environment variables.

Android debug builds use `REPORTED_DEBUG_PARSE_SERVER_URL` (default
`https://testparse.rprtd.app/parse`) instead of the production Parse URL, even when
Firebase has an activated URL override. HTTPS is required; the previous local HTTP
exception has been removed. The server must accept the configured Parse client
credentials. Release builds keep the production URL and Firebase behavior.
Debug builds use the original `REPORTED_PARSE_APPLICATION_ID` and
`REPORTED_PARSE_JAVASCRIPT_KEY`, matching release credentials; only the server URL
is overridden for testing. The test server must accept those client credentials.

iOS Debug builds use the same HTTPS test URL (or `REPORTED_DEBUG_PARSE_SERVER_URL`
from the environment/local properties), retain the original Parse application ID
and client key, and ignore Firebase's Parse URL override. Release builds retain
the production settings. Validate configuration with
`python -m unittest discover -s iosApp/scripts -p test_parse_config.py`.

iOS generates `ParseConfig.plist` inside the built app; runtime environment
variables can override it when launching from Xcode. After changing `project.yml`,
run `xcodegen generate` in `native/iosApp`. Rebuild after changing configuration.
The client credentials are still bundled in the apps; do not use a Parse master
key here. Removing source literals does not remove previous Git history.

Dependency and plugin versions are centralized in `gradle/libs.versions.toml`. The build scripts remain Kotlin DSL. Both Android modules use the Java 21 toolchain. On macOS, set `JAVA_HOME` with `export JAVA_HOME=$(/usr/libexec/java_home -v 21)`.

Android `minSdk`, `targetSdk`, `versionCode`, and `versionName` are configured in `gradle.properties` using the `reported.` prefix. Both Android modules share `reported.minSdk`.

The Android build uses AGP 9.4 / Gradle 9.6 with built-in Kotlin; `shared` uses the Android-KMP library plugin. Compile SDK is 37; target and minimum SDK remain in `gradle.properties`. Run shared JVM tests with `./gradlew :shared:testAndroidHostTest`.
