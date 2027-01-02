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

| Command | Output (default root `_build`) |
|---|---|
| `mb build` | Desktop app for the current OS only: `_build/macos/release/<name>.app`, `_build/windows/release/<app>/`, `_build/linux/release/<app>/` |
| `mb build web` | `_build/web/<app>/`, static files |
| `mb build apk` | `_build/android/apk/`. `--split-per-abi`, `--target-platform android-arm64` |
| `mb build appbundle` | `_build/android/bundle/` |
| `mb build ios --simulator` | `_build/ios/iphonesimulator/Runner.app` |
| `mb build ipa` | `_build/ios/archive/Runner.xcarchive`, `_build/ios/ipa/`. `--export-method`, `--no-codesign` |
| `mb build hap` | `_build/ohos/hap/`, unsigned without a signing config |
| `mb build app` | `_build/ohos/app/`, for the HarmonyOS store |

iOS needs macOS and Xcode. Android, HarmonyOS and web builds need macOS or Linux.

- `build.output_dir` (in a variant's `build` too) or `mb build --output-dir <dir>` replaces the leading `_build` root for final artifacts. Relative paths resolve against the app root, nested missing directories are created, and the app root, its ancestors, `/` and existing files are rejected. Intermediate files stay under `_build/`. `mb run` does not take `--output-dir`.
- A successful build ends with a unified summary: `✓ <target> <mode> 构建完成，版本 <name>+<number>`, then one line per artifact (relative path inside the app, absolute outside) with its size; directories are summed recursively. Paths are de-duplicated after resolution. A custom `mobile_script` gets `MOONBOW_OUTPUT_DIR` and reports artifacts by appending one path per line to `$MOONBOW_ARTIFACTS`; those entries enter the same summary. Missing paths show `（未找到）`; no reported artifacts shows `（没有报告产物）`.
- `mb clean` removes `_build/`; outputs written to a custom `output_dir` are left in place.

## `moonbow.json`

```json
{
  "version": "1.2.3+42",
  "default_target": "desktop",
  "assets": ["assets/"],
  "fonts": [{ "family": "Brand", "files": ["assets/fonts/brand.ttf"] }],
  "desktop": { "name": "My Notes", "id": "com.example.notes", "icon": "icon.png" },
  "links": { "schemes": ["com.example.notes"], "domains": ["notes.example.com"] },
  "build": { "mode": "release", "output_dir": "dist" },
  "run": { "target": "desktop", "mode": "debug" },
  "variants": {
    "staging": { "build": { "mode": "profile", "output_dir": "dist-staging", "defines": { "STAGING": true } } }
  }
}
```

- The version is written into every platform project. Override it with `--build-name` and `--build-number`.
- `build` and `run` hold defaults (`target`, `mode`, `target_platform`, `split_per_abi`, `simulator`, `codesign`, `export_method`, `export_options_plist`, `device_id`, `defines`, `defines_from`; `build` also has `output_dir`). `variants.<name>.build`/`.run` override them when `--variant <name>` is passed; CLI flags override everything. Run `mb config show [--variant <name>]` to see effective values and sources, and `mb config check` to validate before building.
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

Windows desktop plugins are C: put `windows.plugin` (C entry symbol), `windows.sources` (`.c/.h` dirs) and optional `static_libs` in `moonbow-plugin.json`, implement the ABI in `include/moonbow/plugin.h` (plus `channel_codec.h`), and let `mb build` compile and link them with MSVC. `mb plugins` generates `_build/moonbow/windows/GeneratedWindowsPlugins.c/.h`. No Windows plugin means `@channel` stays unavailable.

## Upgrade

`mb upgrade` updates the framework in the current project. The CLI is updated by running its `moon install` again. Read the "升级前先看" notes for each skipped version in `$D/CHANGELOG.md` first.

For the full option list and configuration table, read `$D/cli/README.md` (project config, output directory and build summary sections).
