# TestFlight workflow setup

The shared `NojimaWork-CI` Xcode scheme is built and uploaded by `.github/workflows/testflight.yml` on `workflow_dispatch` or a pushed `v*` tag.

## Apple setup (one-time)

1. In Certificates, Identifiers & Profiles, register the app bundle ID and widget bundle ID (`<app bundle ID>.widget`).
2. Register an App Group and associate it with both IDs. The default is `group.jp.personal.nojimawork`.
3. Create the app record in App Store Connect with the same app bundle ID.
4. Create a **Team API key** with permission to manage signing assets and upload builds. Keep the `.p8` private key safe; Apple only lets you download it once.

The workflow uses Xcode automatic signing with the App Store Connect key; no distribution certificate or provisioning profile is committed to the repository.

## GitHub repository settings

Add these **Actions secrets**:

- `APPLE_TEAM_ID`
- `ASC_API_KEY_ID`
- `ASC_API_ISSUER_ID`
- `ASC_API_PRIVATE_KEY` — the complete multiline contents of the downloaded `.p8` file

Optional **Actions variables** (defaults match the current project settings):

- `APP_BUNDLE_IDENTIFIER` — must be registered in the Apple Developer account
- `APP_GROUP_IDENTIFIER` — must match the App Group registered above
- `APP_MARKETING_VERSION` — if unset, a `v1.2.3` tag becomes version `1.2.3`; manual runs default to `1.0.0`

Never put the `.p8` contents in the repository, workflow YAML, or project files. After pushing the project to GitHub, use **Actions → Build and upload to TestFlight → Run workflow**, or push a version tag such as `v1.0.1`. The first upload still needs the App Store Connect app record and signing/API permissions to be correct.

## Build number

The workflow derives a monotonically increasing build number from the GitHub workflow run number and attempt, so reruns produce a new build number.
