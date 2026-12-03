# flutter_perf

**A performance scorecard for any Flutter app.** One command measures app size, startup, scrolling and the code, scores each out of 100, compares it with the last run, lists exactly what to fix, and opens an HTML report. `flutter_perf fix` fixes the common problems for you and shows before → after.

```
## Performance scorecard: 100/100 (▲ 50 vs baseline)

| Aspect                            | Baseline | Now     | Change | Score     | Budget   |
|-----------------------------------|----------|---------|--------|-----------|----------|
| App size: Android APK (arm64)     | 24.5 MB  | 24.5 MB | same   | 100 → 100 | ≤ 25.8 MB|
| Startup to first frame            | 230 ms   | 224 ms  | −3%    | 100 → 100 | ≤ 300 ms |
| Scroll: janky frames              | 0.0%     | 0.0%    | same   | 100 → 100 | ≤ 5.0%   |
| Code: lists that build every row  | 1        | 0       | −1     | 75 → 100  | ≤ 0      |
| Code: images decoded at full size | 1        | 0       | −1     | 75 → 100  | ≤ 0      |
```

**Guide:** https://himesh-m.github.io/flutter_perf/guide.html - one page: setup, choosing screens, commands, what each finding means.

## Quickest start: Claude Code

Once per machine, in Claude Code:

```
/plugin marketplace add himesh-m/flutter_perf
/plugin install flutter-perf@flutter-perf
```

Then, in any Flutter project:

| Command | Does |
|---|---|
| `/flutter-perf:init` | Installs the tool if missing, sets the project up, writes the steps that reach its lists and the leak checks, quick check |
| `/flutter-perf:screens` | Find the app's screens on the phone, pick which to test, save them in `perf.yaml` |
| `/flutter-perf:report` | Measure everything (phone on USB for startup, scroll, memory, leaks, CPU, network) |
| `/flutter-perf:quick` | Code checks only, no phone |
| `/flutter-perf:fix` | Plan, ask, fix automatically and by hand, verify, before -> after |
| `/flutter-perf:clean-assets` | Delete unused assets, asking for each |
| `/flutter-perf:budgets`, `:baseline` | Limits from the last run / save it to compare with |
| `/flutter-perf:compare <branch>` | This branch against another |
| `/flutter-perf:devtools`, `:ci`, `:update` | DevTools / PR workflow / latest tool |

Plain requests work too ("check this app's performance"). The plugin updates itself; its source is [`claude-plugin/`](claude-plugin/).

Without plugins, one file gives the same as `/flutter-perf init`, `/flutter-perf report` and so on:

```bash
mkdir -p ~/.claude/skills/flutter-perf && curl -fsSL https://raw.githubusercontent.com/himesh-m/flutter_perf/main/claude-plugin/skills/flutter-perf/SKILL.md -o ~/.claude/skills/flutter-perf/SKILL.md
```

## Install

Once per machine (needs Flutter on your PATH):

```bash
dart pub global activate --source git https://github.com/himesh-m/flutter_perf.git
```

Make sure `~/.pub-cache/bin` is on your PATH (`dart pub global` prints how if it isn't). To update, run the same command again.

## Use it in a project

```bash
cd your_flutter_app
flutter_perf init       # perf.yaml, .gitignore, integration_test, push check, /perf, Dart MCP server
                        # (--no-hook skips the push check, e.g. in a git worktree)
flutter_perf report     # measure everything, score it, open the report
flutter_perf budgets    # set size and startup budgets from that run
flutter_perf baseline   # save that run as perf_baseline.json - commit it
```

Then, any time:

| Command | What it does | Time |
|---|---|---|
| `flutter_perf report` | Code scan, Android APK and iOS app size with a breakdown by package, plus startup, scroll, memory and the fix benchmark on a plugged-in phone | ~10 min with a phone |
| `flutter_perf report --quick` | Code scan only | under a minute |
| `flutter_perf fix` | Plans fixes, applies the automatic ones after you say yes, checks analyze and tests, shows before → after | ~1 min |
| `flutter_perf devtools` | Runs the app in profile mode on the phone with the report's flavor; press `v` for DevTools | until you quit |
| `flutter_perf clean-assets` | Lists assets nothing refers to and deletes only the ones you say yes to, one by one | ~1 min |
| `flutter_perf ci` | Adds a GitHub Actions workflow that scores each pull request and posts the scorecard on it | once |
| `flutter_perf compare main` | Measures `main` and your branch the same way, then shows before → after | 2× a run |
| `git push` | Runs `report --quick` and stops the push if a score dropped | seconds |

Every run writes `build/flutter_perf/report.html`, `report.md` and `report.json`, and saves a copy in `.flutter_perf/history/` for the trend chart.

Common options: `--device <id>`, `--no-phone`, `--no-apk`, `--no-ios`, `--no-breakdown`, `--no-trace`, `--baseline last|none|<file>`, `--no-open`. `flutter_perf <command> --help` lists them all.

## Choosing what to test

Startup, size, code checks and network always cover the whole app. Screens are tested only when `perf.yaml` lists them, and where you list one decides what it's tested for:

| To test | List it under | Pick |
|---|---|---|
| Scrolling | `scroll.screens` | Your longest, most-used lists: a feed, search results, chat, a catalog. The worst one sets the score. |
| Leaks | `leaks` | Screens opened and closed a lot: details pages, chat threads, settings, anything with a controller, stream or timer. |
| Code checks | `only` (optional) | One feature folder, for a big app or a demo. Without it, all of `lib/`. |

**Let it find them.** With a phone on USB, `flutter_perf screens` (or `/flutter-perf:screens`) taps through the app from where your setup steps end, two taps deep, and lists every screen it reached, what it can test there and how it got there. Everything is ticked; leave out what you don't want and it writes the rest into `perf.yaml` (the old one is kept in `build/flutter_perf/`). `--skip 3,5`, `--use 1,2` and `--yes` choose without asking; `--again` looks again after the app changes.

It is careful with your app:

- **Never buys, changes data, posts or signs out:** skips any button whose text or tooltip has a word like pay, buy, subscribe, delete, remove, send, post, share, like, follow, save, add, confirm or sign out. Add your own with `explore: never_tap: [...]`.
- **Never types or toggles:** text fields, switches, checkboxes, sliders and radios are left alone.
- **Never leaves the app:** skips terms, privacy, help, website and social links; if a tap still opens another app, it stops.
- **One row per list**, **2 taps deep, 25 screens, 10 minutes** (`explore: depth:` / `max_screens:` / `minutes:`).
- **Shows what it skipped and why, writes nothing until you choose,** and backs up `perf.yaml` (to `build/flutter_perf_screens/`). Screens and leak checks you wrote by hand stay.

Use a test account in the setup steps: opening screens can still make the app itself call its server (a sign-in, a view count, a saved setting), and every restart signs in again. Buttons with no text and no tooltip can't be tapped; it counts them, and a tooltip fixes it (screen readers need one too).

Or tell Claude: *"also test the Orders and Chat lists, and check Order details and Settings for leaks"*. It reads your code, writes the steps, and shows the change before running. `/flutter-perf:init` suggests screens the same way and asks before saving. The [`perf.yaml`](#perfyaml) section has the step syntax.

## Getting the most out of it

- **Start a project:** `init` → `screens` → `report` with a phone → `budgets` → `baseline`, then commit `perf.yaml` and `perf_baseline.json`. Later runs show the change against it.
- **While building:** `/flutter-perf:quick` (under a minute, no phone). The push check runs it for you.
- **Before a release or big PR:** `/flutter-perf:report` on a phone, then `/flutter-perf:fix`. `compare main` shows what your branch changed.
- **Keep it from slipping:** `/flutter-perf:ci` scores every pull request.
- **Measure where users are:** a mid-range or older phone if you have one, unlocked, on USB.
- **Closest to production:** `phone_flavor: staging` when your phone can install it.
- **Cover what users do most:** 2-4 main lists, 2-3 often-opened screens for leaks. More screens, longer run.
- **Big app:** one feature at a time with `only:`, so each fix stays small.

| The report shows | Usually means | Do |
|---|---|---|
| Lists that build every row | `Column` / `ListView(children:)` over a long list | `fix` rewrites it to `ListView.builder` |
| Images decoded at full size | A large photo drawn small | `fix` adds `cacheWidth`/`cacheHeight` |
| Slow startup or first screen | Work before the first frame, splash delays, calls one after another | Defer SDK setup, load in parallel, show cached data |
| Your function high in CPU | Parsing, formatting or sorting in `build()` or on scroll | Move it to the cubit or an isolate; compute once |
| A class in Leaks | Undisposed controller, subscription or timer; a global list | Dispose or cancel it |
| Rebuilds while idle | A timer, stream or animation that never stops | Stop it off screen, or rebuild a smaller widget |
| Network repeats / failures | The same call again / a broken address | Cache or call once / fix the address |
| Janky page transition | Heavy work while the screen opens | Load after the animation, show a placeholder |

## With Claude Code: `/perf`

`init` adds a `/perf` skill (`.claude/skills/perf/SKILL.md`; commit it so the team gets it). In Claude Code, type:

```
/perf            # full run: measure, plan, fix everything, verify, measure again
/perf quick      # code only, no phone
/perf startup    # one aspect: code, size, startup or scroll
```

Claude measures, shows a plan and waits for your yes. It then runs `flutter_perf fix`, fixes the findings `fix` leaves for you (horizontal rows, unsized images, app size, startup, janky scrolling), checks analyze and tests, and shows before → after. It doesn't commit. Skip the skill with `flutter_perf init --no-claude`.

`init` also adds Dart's own MCP server (`dart mcp-server`) to `.mcp.json`, so Claude can launch the app and read its widget tree and runtime errors while it checks a fix. Claude Code asks once before using it.

## What it scores

| Aspect | How | Needs |
|---|---|---|
| Code: lists that build every row | `ListView(children: …)`, or a `Column`/`Row` of data inside a scroll view | nothing |
| Code: images decoded at full size | `Image.network` / `CachedNetworkImage` without a cache size, `NetworkImage` outside `ResizeImage` | nothing |
| Code: widgets that could be const | The analyzer's `prefer_const_*` lints, switched on for the scan only | nothing |
| App size: Android APK (arm64) | Release build, obfuscated, Dart symbols split out | Android SDK |
| App size: iOS app | Unsigned release build | macOS + Xcode |
| Startup to first frame | Median of 5 cold starts in profile mode | a phone |
| Scroll: p90 build / raster, janky frames | Opens the app, follows `scroll.steps`, flings the biggest list on each of `scroll.screens`; the worst screen counts | a phone |
| Startup: `main()` to the first list | From `main()` until the first screen shows a list with nothing loading (only when no typing or tapping comes first) | a phone |
| Memory: peak while scrolling | The app's peak memory (max RSS) after scrolling every screen, before the benchmark | a phone |
| Memory: classes left alive after a screen closes | Each `leaks:` check closes and reopens a screen 5 times; your classes that gain an instance per close are leaks (25 points each) | a phone |

The report also shows:
- **Biggest parts of the Android APK**: Dart code per package, native libraries, assets per package (one extra `--analyze-size` build; skip it with `--no-breakdown`).
- **Scroll by screen**: p90 build/raster, worst frame, janky frames, garbage collections and memory per screen.
- **Where startup time goes**: engine start → Flutter ready → your `main()` and first screen → on screen.
- **Where scroll time goes**, per screen: the widgets and render objects with the most build, layout and paint time, which ones are yours (with the file), and how often each ran.
- **Where CPU time goes**, at app start and while scrolling each screen: your functions (with the `lib/` file) by total time, then the busiest functions overall.
- **Page transitions**: frames while the steps tap into and back out of screens.
- **Rebuilds while nothing was touched**: frames and widgets built during 2 idle seconds per screen (a timer or stream rebuilding for nothing).
- **Leaks**: the class, its file and how many instances stayed alive.
- **Network calls during the run**: per address (ids folded into `:id`): count, repeats of the same call, failures, median and slowest time, bytes. Query strings are never saved.
- **Assets nothing refers to**, for `clean-assets`.
- **What the fixes are worth** on a phone run: a 1,000-row list and a 4000×3000 photo measured without and with each fix.

**Scoring:** 100 at or under budget, falling in a straight line to 0 at twice the budget (10% over = 90). Code findings have a budget of 0 and cost 25 each (missing `const`: 2 each). The overall score averages the aspects both runs measured.

**Flavors:** sizes use `app.flavor` (what users download); phone runs use `app.phone_flavor` (a build the test phone can install). `init` picks a `prod…` and a `dev…` flavor. Nothing to pass on the command line.

## DevTools data, without opening DevTools

DevTools shows data the Flutter engine records; the report reads the same data on the command line:

| DevTools view | In the report |
|---|---|
| Performance: frame chart | Scroll p90 build/raster, worst frame, janky frames (`watchPerformance` frame timings) |
| Performance: Track widget builds / layouts / paints | "Where scroll time goes": a second scroll per screen with `debugProfileBuildsEnabled`, `debugProfileLayoutsEnabled` and `debugProfilePaintsEnabled` on. Tracking slows the app, so scores come from the first, untracked scroll |
| Timeline | `build/flutter_perf/traces/*.json` (startup and each screen); open them in [Perfetto](https://ui.perfetto.dev) |
| App start | "Where startup time goes" (`--trace-startup`) |
| CPU Profiler (bottom up) | "Where CPU time goes": the VM's CPU samples for app start and each scroll (`getCpuSamples`) |
| Memory: diff snapshots | "Leaks": instance counts of your classes after a forced GC, before and after 5 closes (`getAllocationProfile`) |
| Memory | Peak memory and GC counts while scrolling |
| Inspector: rebuild counts | "Rebuilds while nothing was touched", and the counts in "Where scroll time goes" |
| Network | "Network calls during the run" (`dart:io` HTTP profile, so Dio and `package:http` both show) |

To dig into one screen by hand, run `flutter_perf devtools` and press `v`.

## The phone

- **Plug it in by USB.** The first plugged-in phone is used; simulators and emulators are skipped because their timings mean nothing.
- **One app, two builds:** startup builds the app once and launches it 5 times; scroll, memory and the benchmark run from one test build. Both use the same flavor, so the phone ends up with one app.
- **iPhone:** Developer Mode on, the Mac trusted, a signing team Xcode can use. Keep it unlocked. Release flavors often can't be signed for a test phone, so `init` points phone runs at your dev flavor (`phone_flavor`). A Wi-Fi-connected iPhone is skipped, since iOS blocks Flutter from reaching the app unless it has Local Network access; pass `--device <id>` to try anyway.
- **Android:** USB debugging on.
- **Your app and its data stay.** The test build installs over the app and is left installed, so a sign-in you make by hand on the phone is still there for the next run.
- The scroll test runs your real `main()`. If the first screen has no list, set `scroll.steps` in `perf.yaml` to get to one: `type` into fields (found by label or hint), `tap` texts, `wait` for data. A login works this way; use test credentials only, since `perf.yaml` is committed. The older `scroll.tap: [A, B]` still works. Your `.env` files and config are used as they are.

## What `fix` changes

| Finding | Fixed automatically | Left for you, with the reason, when |
|---|---|---|
| List that builds every row | `ListView(children: items.map(…).toList())`, `List.generate`, or a `Column` of data directly in a `SingleChildScrollView` → `ListView.builder` | The rows aren't a plain `.map`/`List.generate`, the `Column` sets layout `ListView` can't keep, it's a horizontal `Row` (needs a fixed height), or it sits in a `Column` without `Expanded` |
| Image at full size | Gets `cacheWidth`/`cacheHeight` (`memCacheWidth` for `CachedNetworkImage`) at 3× its drawn size; or becomes your own sized-image widget if `image_widget` is set | It has no number for width or height, or it's a `NetworkImage` provider |
| Widget that could be const | `dart fix` adds `const` (after the list rewrites, so new code gets it too) | — |
| Unused asset | Never by `fix`: run `clean-assets`, which asks per file | — |
| Size, startup, scroll, memory | — | Always yours; the plan gives a hint for each |

Only the rewritten code is reformatted. Files with uncommitted changes are refused unless you pass `--force`. If the fix adds analyzer errors or breaks tests that passed before, every file is put back as it was. Nothing is committed for you.

## perf.yaml

`flutter_perf init` writes it from what it finds (flavors in Gradle or Xcode schemes, `main_<flavor>.dart`, an image widget that already sets `cacheWidth`):

```yaml
app:
  flavor: production                       # omit for apps without flavors
  entry: lib/main_production.dart
  phone_flavor: development                # phone runs: a build your test phone can install
  phone_entry: lib/main_development.dart
scroll:
  steps:                                   # once, at the start (a login, say)
    - type: {Email: perf@example.com, Password: perf1234}   # field label or hint → text
    - tap: Log in                          # any text on screen
    - tap_if: Not now                      # only if it shows (a popup, a welcome page)
    - wait: 2                              # seconds, e.g. while data loads
  screens:                                 # optional: scroll several screens
    - name: Shop
    - name: Orders
      steps: [{back: 1}, {tap: Orders}]    # back = the system back button
    - name: Order details
      steps: [{restart: true}, {tap: Orders}, {tap_row: 1}]   # start over; first row of the list
leaks:                                     # optional: steps that close and reopen a screen
  - name: Settings
    steps: [{tap: Settings}, {back: 1}]    # tap matches text, or an icon button's tooltip
# Without leaks:, every screen whose steps start with back is checked.
explore:                                   # optional: flutter_perf screens
  never_tap: [Launch, Go live]             # words to add to the built-in never-tap list
  depth: 2                                 # taps deep
  max_screens: 25
budgets:
  apk_mb: 25.8                             # set by flutter_perf budgets
  ios_app_mb: 32.1
  startup_ms: 1500
  first_screen_ms: 2500                    # set by flutter_perf budgets
  scroll_p90_build_ms: 8                   # half a 60 Hz frame
  scroll_p90_raster_ms: 8
  jank_pct: 5
  eager_lists: 0
  full_size_images: 0
  missing_const: 0
  leaks: 0
  memory_peak_mb: 260                      # set by flutter_perf budgets
image_widget:                              # optional
  class: AppNetworkImage
  import: package:my_app/widgets/app_network_image.dart
  url_param: url
exclude: [lib/legacy/]
only: [lib/features/home/]                # optional: code checks and fix look only here
```

## Deleting unused assets

`flutter_perf clean-assets` never deletes anything you didn't say yes to:

1. An asset is only listed when nothing refers to it: Dart code (path, file name, name without extension, flutter_gen's `Assets.x.y`), the rest of `pubspec.yaml` and other root config (launcher icons, splash), and every Android, iOS, web and desktop file. A folder that code builds paths into (`'assets/images/$name'`) is kept whole, and an app that reads `AssetManifest` gets no suggestions at all.
2. It asks per file: `y` delete, `n` keep (default), `a` this and the rest, `q` stop. Without a terminal it needs `--yes --only <path,...>` naming each one.
3. It refuses if `pubspec.yaml` or those assets have uncommitted changes (`--force` to allow).
4. It deletes them, removes their `pubspec.yaml` entries (and folders left empty), runs `pub get` and flutter_gen if you use it, then checks analyze and `flutter test` (which bundles every asset). If anything breaks, every file and `pubspec.yaml` go back as they were.

## The push check

`init` adds a few lines to your pre-push hook (it respects `core.hooksPath`, so Husky setups work). It runs `flutter_perf report --quick --fail-on-drop` against `perf_baseline.json`. Skip it once with `FLUTTER_PERF_SKIP=1 git push` when the tooling itself is broken.

## In CI

`flutter_perf ci` writes `.github/workflows/flutter_perf.yml`. On each pull request it scores the code and APK size on a Linux runner against `perf_baseline.json`, posts `report.md` as a PR comment (updating it on later pushes), uploads `build/flutter_perf/`, and fails when a score dropped. It needs only the gitignored files the build needs (`.env`) created from secrets in the step it marks.

CI runners have no phone, so startup, scroll, memory and leaks stay a local `flutter_perf report` with a phone plugged in.

## Develop

```bash
dart pub get
dart analyze
dart test
dart pub global activate --source path .
```
