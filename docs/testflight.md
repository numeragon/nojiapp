# TestFlight workflow setup

The Xcode-generated `NojimaWork` scheme is built and uploaded by `.github/workflows/testflight.yml` on `workflow_dispatch` or a pushed `v*` tag.

## Apple setup (one-time)

1. In Certificates, Identifiers & Profiles, register the app bundle ID and widget bundle ID (`<app bundle ID>.widget`).
2. Register an App Group and associate it with both IDs. The default is `group.jp.personal.nojimawork`.
3. Create the app record in App Store Connect with the same app bundle ID.
4. Create a **Team API key** with permission to upload builds. Keep the `.p8` private key safe; Apple only lets you download it once.
5. Create or select an **Apple Distribution** certificate and export it as a password-protected `.p12` including its private key.
6. Create two **App Store Connect** provisioning profiles: one for the app ID and one for the widget ID. Both profiles must include the registered App Group and the Apple Distribution certificate.

The workflow imports the distribution certificate and profiles from GitHub Secrets into a temporary keychain on the runner. No certificate or provisioning profile is committed to the repository. This avoids Xcode automatic signing creating a fresh development certificate on each ephemeral GitHub runner.

## GitHub repository settings

Add these **Actions secrets**:

- `APPLE_TEAM_ID`
- `ASC_API_KEY_ID`
- `ASC_API_ISSUER_ID`
- `ASC_API_PRIVATE_KEY` — the complete multiline contents of the downloaded `.p8` file
- `IOS_DISTRIBUTION_P12_BASE64` — base64-encoded Apple Distribution `.p12` file
- `IOS_DISTRIBUTION_P12_PASSWORD` — password used when exporting the `.p12`
- `IOS_APP_STORE_PROFILE_BASE64` — base64-encoded App Store provisioning profile for the app
- `IOS_WIDGET_APP_STORE_PROFILE_BASE64` — base64-encoded App Store provisioning profile for the widget extension

Optional **Actions variables** (defaults match the current project settings):

- `APP_BUNDLE_IDENTIFIER` — must be registered in the Apple Developer account
- `APP_GROUP_IDENTIFIER` — must match the App Group registered above
- `APP_MARKETING_VERSION` — if unset, a `v1.2.3` tag becomes version `1.2.3`; manual runs default to `1.0.0`

Never put the `.p8` contents in the repository, workflow YAML, or project files. After pushing the project to GitHub, use **Actions → Build and upload to TestFlight → Run workflow**, or push a version tag such as `v1.0.1`. The first upload still needs the App Store Connect app record and signing/API permissions to be correct.

On macOS, encode the binary signing files before adding them as secrets, for example: `base64 -i AppleDistribution.p12 | pbcopy` and `base64 -i AppStore.mobileprovision | pbcopy`. Do not paste those values into chat.

## Build number

The workflow derives a monotonically increasing build number from the GitHub workflow run number and attempt, so reruns produce a new build number.
