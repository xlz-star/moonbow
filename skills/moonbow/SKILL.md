---
name: moonbow
description: "Build, change, test and ship cross-platform GUI apps in MoonBit with Moonbow (xlz-star/moonbow) and its mb CLI: one codebase for macOS, Windows, Linux, iOS, Android, HarmonyOS NEXT and the web, with GPUI-style entities and elements and a shadcn-style component kit. Use when code imports xlz-star/moonbow, a project has moonbow.json, a task runs mb create, run, build or test, or someone wants a desktop, mobile or web app written in MoonBit. Covers state and layout rules, kit components, async and HTTP, UI tests without a window, rendering a view to PNG so you can look at it, hot reload and packaging. 用 MoonBit 写桌面、手机、鸿蒙或网页界面时使用。"
---

# Moonbow

Written for framework 0.14.x and CLI 0.16.x. Check `xlz-star/moonbow@` in `moon.mod`. If the minor version differs, the docs installed with the project win over this file.

## Look things up, do not guess

Method names resemble GPUI, Flutter and React but often differ. The installed package contains its docs and sources at exactly the version the project uses. `.mooncakes/` appears after the first `mb check`. Examples are only in the [GitHub repository](https://github.com/xlz-star/moonbow/tree/main/examples).

```sh
D=.mooncakes/xlz-star/moonbow            # with a moon.work member, use that directory instead
moon ide doc '@kit.Button'               # every method; first import kit in one of your packages
moon ide doc '@kit.Button::*icon*'       # filter by name
moon ide peek-def '@ui.uniform_list'     # doc comment and source
grep -n '^##' $D/README.md               # tutorial chapters, then read the one you need
```

The docs are in Chinese. Full signatures of a package are in `$D/<package>/pkg.generated.mbti`.

| Task | Read |
|---|---|
| A complete app with tests to copy from | [references/example.md](references/example.md) |
| Loading data, HTTP, cancellation, mocks | [references/async.md](references/async.md), `$D/docs/async.md` |
| Devices, packaging, signing, versions, plugins | [references/platforms.md](references/platforms.md), `$D/cli/README.md` |
| Any kit component in use | [examples/kit_gallery](https://github.com/xlz-star/moonbow/tree/main/examples/kit_gallery) on GitHub |
| Kit overview and theming | README chapter 15, `$D/docs/kit-components-{a,b,c}.md` |
| Keyboard, focus, shortcuts | README chapter 6, `$D/docs/keymap-and-editing.md` |
| Lists, scrolling, pull to refresh | README chapter 7, `$D/docs/scrolling.md` |
| Images and bundled files | `$D/docs/images.md`, `$D/docs/assets.md` |
| Animation in full, page transitions | README chapter 9 |
| Several windows, tray, menus, file dialogs | `$D/docs/windows.md`, `$D/docs/clipboard-and-files.md`, README chapter 16 |
| Saving data | `$D/docs/storage.md` |
| Heavy computation | `$D/docs/worker.md` |
| All test tools | README chapter 14, `$D/docs/testing-golden-channel.md` |

## Start a project

```sh
moon install xlz-star/moonbow-cli/cmd/mb   # needs the MoonBit toolchain, Node.js and a C compiler
mb doctor
mb create my_app --platforms desktop       # always pass --platforms: desktop,ios,android,ohos,web
```

- `app/` holds the shared UI and its tests. `main/` is the desktop entry, `cmd/<platform>/` the others.
- Every entry reads `@app.background` and calls `@app.mount`. Keep both public. Put key bindings and other setup in `mount`: code added to the desktop `main` never runs on phones or the web.
- Add a platform later with `mb create --platforms web .` in the app root. It keeps existing directories.

## Work in this loop

1. Edit, then `mb check`.
2. `mb test`. Use `mb`, not plain `moon test`: it sets up native plugins such as HTTP.
3. Look at the result: render a PNG in a test (below) and open the image. This needs no window or screen access.
4. Run it for real only when that adds something. `mb run` blocks until the window closes. `mb run -w` is a long-lived hot-reload session, so start it in the background, read its log for compile errors, and stop it with SIGTERM.

Finish with `moon fmt`.

## State

- A view is a struct with `impl @ui.Render`. It lives in an `Entity[T]`, created with `app.new_entity` or `cx.new_entity`.
- Change state only inside an entity update, then call `cx.notify()`. Without `notify` the state changes and the screen does not.
- Never call `update` on an entity that is already updating. It aborts the program. In a callback you already have `this`, so change that.
- `render` runs often. Do no I/O and start no tasks there. Keep `ScrollHandle`, `FocusHandle`, `ListState` and child entities in struct fields, never create them in `render`.
- Stateless pieces are plain functions returning `@ui.Div`.

Pick the callback wrapper by what the event passes:

| Callback type | Wrap with |
|---|---|
| `(Window, App)`, e.g. `@kit.Button` `on_click`, `on_action` | `cx.handler((this, window, cx) => ...)` |
| `(Event, Window, App)`, e.g. `@ui.div()` `on_click` | `cx.listener((this, event, window, cx) => ...)` |
| `(Bool, Window, App)`, e.g. `@kit.Switch` or `@kit.Checkbox` `on_click` | `cx.listener((this, on : Bool, window, cx) => ...)` |

## Layout

- `div()` is block layout. Use `flex_row()` or `flex_col()`, or `@kit.h_flex()` and `@kit.v_flex()`.
- Sizes are logical pixels typed `Float`. Literals convert (`.p(16)`), variables do not: `Float::from_int(n)`.
- **An area does not scroll:** give `min_h(0.0)` to every flex ancestor between the window and the `overflow_y_scroll` element.
- **Text runs out of a row instead of wrapping:** give its flex container `min_w(0.0)`, or use `truncate()`.
- `border(1.0)` alone draws nothing. Add `border_color`.
- `hover`, `active` and `focus` can change only background, border color and text color. They switch at once. Add `.transition(@ui.Transition::new(150.0))` to fade.
- Lists: `uniform_list` for equal row heights, `list` for varying heights. Both build only visible rows.
- Popups drawn by hand need `deferred(...)`, or they are clipped and covered.

## Animation

State stays in plain fields. Animation only smooths how a change is drawn, so there is no controller to create or dispose.

| Goal | Use |
|---|---|
| A value that follows state: switch knob, indicator, progress | `window.transition(target, policy)` or `window.spring(target, policy)` in `render`. Both return the value to draw this frame |
| Fade in on appear, loop forever | `el \|> @ui.with_animation(@ui.Animation::new(200.0), (el, t) => el.opacity(t))` |
| Something that also animates while leaving | `@ui.Presence::new(open).with_transition(policy).sample(window)`, then draw while `should_render()` |
| Height follows changing content | `content \|> @ui.animate_size(policy)`, inside the card that has the background |
| List items added, removed or reordered | `@ui.animated_list(items, item => item.id, item => row(item).into_any())` |
| A virtual list or `@kit.List` with animated add, remove and move | `@kit.v_virtual_list(..., key=i => id(i))`, or `@kit.List::new(state).animate_items(path => id(path.row))` |
| A cover that flies from a list to a detail page | `@ui.shared_element(tag, child)` with the same tag in both places. It also follows `@kit.Navigation` and swipe back |

```moonbit nocheck
let x : Float = window.transition(if self.on { 22.0 } else { 2.0 }, @ui.Transition::new(220.0))
```

- `policy` is `@ui.Transition::new(ms).with_easing(EaseInOut)`, or `@ui.Spring::new(ms).with_damping(0.8)` for `spring`.
- **Several animations jump together:** they come from one line of code, in a loop or in a helper called twice, and share one state. Pass `id="row-\{i}"`, or give each parent `div` its own `id`. The log prints `Moonbow: 两个动画在同一帧里共用了一份状态` with the source location.
- Call `transition` and `spring` on every frame the element exists, not inside an `if` that toggles. A skipped frame resets them.
- Run code at the end with `on_finish=cx.handler((this, window, cx) => ...)`.
- In `animated_list`, `render` must use only the item it receives. An item on its way out is no longer in your array.
- **Text of two rows overlaps while they swap:** rows without a background pass through each other. Add `moving=(row, t) => row.bg(paper.opacity((t * 4.0).min(1.0)))`. `t` rises to 1 while the row is under way and falls back to 0. The `* 4.0` makes the background solid at once, so small text below does not show through.
- In tests, step through with `t.pump(ms=100.0)` and finish with `t.pump_and_settle()`.

## Kit

- Call `@kit.setup(app)` once, or components ignore the keyboard.
- Wrap the root view in `@kit.Root::from_view(view)`, in tests too. Opening a dialog without it aborts the program.
- Take colors from `@kit.Theme::global().colors` inside `render`, so dark mode works. Hard-coded colors do not follow the theme.
- Interactive elements need an `id`, unique among siblings. A `div` with `on_click` and no `id` aborts at the first render.
- Icon-only buttons need `a11y_label`.
- `@icons.IconName` is a small subset of Lucide. List it with `moon ide doc '@icons.IconName'`. For anything else use `@ui.svg(svg_source)`.
- Text fields are `@ui.TextInput` entities. Enter is yours to handle: bind an action under a `key_context`.

## Test without a window

In `app/moon.pkg` add `import { "xlz-star/moonbow/testing", "xlz-star/moonbow/testing/golden" } for "wbtest"`, then write `app/*_wbtest.mbt`. `setup` is your own function that calls `@kit.setup` and binds keys:

```moonbit nocheck
@testing.run(setup~, t => {
  let page = t.app().new_entity(Page::new)
  t.mount(_ => @kit.Root::from_view(page)) |> ignore
  t.type_text("milk")                    // goes to the focused text field
  t.tap(@testing.by_text("Add"))         // or by_id("add"), or t.press("enter")
  t.expect_one(@testing.by_text("milk"))
  assert_eq(t.read(page).items.length(), 1)
  t.semantic_tap(@testing.by_role(Button, name="Delete milk")) // icon-only button
  t.pump_and_settle()                    // let the dialog finish opening
})
```

- `println(t.dump())` prints the element tree with positions and sizes. `println(t.semantics_snapshot())` prints what a screen reader sees. Read these before looking at pixels.
- A failed lookup lists what is on screen, or names the element covering the target.
- Time stands still until you advance it: `t.pump(ms=500.0)`, `t.pump_and_settle()` for animations, `t.run_until_parked()` for async work. A test fails if timers, animations or tasks are still pending when it ends.
- `t.expect_accessible()` finds controls without a name.

**See the actual pixels** (desktop only):

```moonbit nocheck
@testing.run(setup~, width=420.0, height=300.0, fonts=System, t => {
  t.mount(Page::new) |> ignore
  @golden.expect_matches(t, "page.png")
})
```

The first run fails and writes `_build/golden/app/page.actual.png`. Open it. When it looks right, `UPDATE_GOLDENS=1 mb test` saves it as the baseline, and later changes also produce a `.diff.png`. Never update a baseline you have not looked at. `fonts=System` gives readable text but differs between machines. For baselines checked in CI, drop it: the default test font draws every character as a block and is the same everywhere.

## Build and ship

- `moonbow.json` can hold `version`, `default_target`, `mobile_script`, `build`/`run` defaults and named `variants`. Precedence is CLI flag > `--variant <name>` > `build`/`run` section > built-in default. `mb config show [--variant <name>]` prints the effective values and where each comes from; `mb config check [--variant <name>]` validates the file, variants, define files, `version`, `mobile_script`, `output_dir`, and any declared `assets`, `fonts`, `links` and `desktop` before compiling.
- `mb build <target>` defaults to release; `mb run` defaults to debug. Targets: desktop, `web`, `apk`, `appbundle`/`aab`, `ios`, `ipa`, `hap`, `app`. `--debug`, `--profile`, `--release`, `--define NAME=VALUE`, `--define-from-file <json|env>`, `--target-platform`, `--split-per-abi`, `--simulator`, `--codesign`/`--no-codesign`, `--export-method`, `--variant`.
- Final artifacts go under `_build/...` by default: `<system>/<mode>/`, `web/<app>/`, `android/apk/`, `android/bundle/`, `ios/<sdk>/`, `ios/archive/`, `ios/ipa/`, `ohos/hap/`, `ohos/app/`. `build.output_dir` (or a variant's, or `mb build --output-dir <dir>`) replaces that leading root (install prefix); relative paths resolve against the app root, missing directories are created, and the app root, its ancestors, `/` and existing files are rejected. Intermediate build files stay in `_build/`. `mb run` ignores the option. A custom `mobile_script` receives `MOONBOW_OUTPUT_DIR` and appends final artifact paths to `$MOONBOW_ARTIFACTS`.
- Every successful `mb build` (and mobile `mb run`) ends with a unified summary on stdout: `✓ <target> <mode> 构建完成，版本 <name>+<number>`, followed by one line per artifact with its path (relative to the app root when inside, absolute otherwise) and size (files and directories; B/KB/MB/GB). Duplicate paths are listed once, custom-script `MOONBOW_ARTIFACTS` entries are included, missing paths show `（未找到）`, and an empty list shows `（没有报告产物）`. `MOONBOW_ARTIFACTS` itself stays one path per line.

## MoonBit notes

- Configuration is `moon.mod` and `moon.pkg`, not the older `.json` files.
- Packages under `moonbitlang/core`, such as `moonbitlang/core/json`, must be imported in `moon.pkg` too.
- Builder calls used as statements return a value: end them with `|> ignore`. `list.child(row) |> ignore` in a loop changes `list` in place.
- `moon explain --diagnostic 4015` explains an error code.
