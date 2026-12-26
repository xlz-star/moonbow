# Devices, packaging and plugins

`mb <command> --help` lists every option. The full manual is `$D/cli/README.md`.

## Run

| Command | Notes |
|---|---|
| `mb devices` | Desktop, booted iOS simulators, connected Android and HarmonyOS devices |
| `mb run` | Desktop, debug build. Blocks until the window closes |
| `mb run -d android --device-id emulator-5554` | Also `ios`, `ohos` |
| `mb run -d web` | Builds and serves on port 8000. Change it with `MOONBOW_WEB_PORT` |
| `mb run -w -d <platform>` | Hot reload for desktop, Android, HarmonyOS and the iOS simulator. Not for the web or a physical iPhone. Debug only |

In a watch session, saving a changed `render`, helper or handler keeps the running state. Changing struct fields, dependencies or native code restarts the app. Tests are not watched.

## Build

`build` defaults to release, `run` to debug.

| Command | Output |
|---|---|
| `mb build` | Desktop app for the current OS only: `_build/macos/release/<name>.app`, `_build/windows/release/<app>/`, `_build/linux/release/<app>/` |
| `mb build web` | `_build/web/<app>/`, static files |
| `mb build apk` | `_build/android/apk/`. `--split-per-abi`, `--target-platform android-arm64` |
| `mb build appbundle` | `_build/android/bundle/` |
| `mb build ios --simulator` | `_build/ios/iphonesimulator/Runner.app` |
| `mb build ipa` | `_build/ios/ipa/`. `--export-method`, `--no-codesign` |
| `mb build hap` | `_build/ohos/hap/`, unsigned without a signing config |
| `mb build app` | `_build/ohos/app/`, for the HarmonyOS store |

iOS needs macOS and Xcode. Android, HarmonyOS and web builds need macOS or Linux.

## `moonbow.json`

```json
{
  "version": "1.2.3+42",
  "assets": ["assets/"],
  "fonts": [{ "family": "Brand", "files": ["assets/fonts/brand.ttf"] }],
  "desktop": { "name": "My Notes", "id": "com.example.notes", "icon": "icon.png" },
  "links": { "schemes": ["com.example.notes"], "domains": ["notes.example.com"] }
}
```

- The version is written into every platform project. Override it with `--build-name` and `--build-number`.
- Files under `assets` are read with `@assets.load("logo.png")`, or shown with `@ui.img(@ui.ImageSource::asset("logo.png"))`.
- `--define API_URL=https://...` is read with `@appinfo.constant("API_URL")`. The value ends up in the binary, so never pass secrets.
- Phone and web apps have one window. Desktop apps can open several.

## Signing

- Android: `android/key.properties`. Without it the release package uses the debug certificate and cannot be published.
- iOS: `mb build ipa` looks for matching provisioning profiles for the app and each extension.
- HarmonyOS: `signingConfigs` in `ohos/build-profile.json5`, or `OHOS_SIGNING_CONFIG` pointing to a JSON file.
- Desktop: `$D/docs/desktop-release.md`.

Never commit keys, and ask the user before publishing or uploading anything.

## Plugins

```sh
moon add xlz-star/moonbow_webview          # web pages; not on Linux or the web
moon add xlz-star/moonbow_secure_storage   # passwords and tokens
mb plugins                                 # updates moonbow.plugins.lock and native registration
```

Review and commit `moonbow.plugins.lock`: it lists native dependencies and permissions. Release builds fail when it is out of date. To write a plugin, read `$D/docs/plugins.md`.

## Upgrade

`mb upgrade` updates the framework in the current project. The CLI is updated by running its `moon install` again. Read the "升级前先看" notes for each skipped version in `$D/CHANGELOG.md` first.
