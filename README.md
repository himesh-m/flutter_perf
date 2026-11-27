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

## Install

Once per machine (needs Flutter on your PATH):

```bash
dart pub global activate --source git https://github.com/himesh-m/flutter_perf.git
```

The repo is private: you need read access, and git must be able to sign in to GitHub (as it does for `git clone`). Make sure `~/.pub-cache/bin` is on your PATH (`dart pub global` prints how if it isn't). To update, run the same command again.

## Use it in a project

```bash
cd your_flutter_app
flutter_perf init       # perf.yaml, .gitignore, integration_test, push check, /perf
flutter_perf report     # measure everything, score it, open the report
flutter_perf budgets    # set size and startup budgets from that run
flutter_perf baseline   # save that run as perf_baseline.json - commit it
```

Then, any time:

| Command | What it does | Time |
|---|---|---|
| `flutter_perf report` | Code scan, Android APK and iOS app size, plus startup, scroll and the fix benchmark on a plugged-in phone | ~12 min with a phone |
| `flutter_perf report --quick` | Code scan only | seconds |
| `flutter_perf fix` | Plans fixes, applies the automatic ones after you say yes, checks analyze and tests, shows before → after | ~1 min |
| `flutter_perf compare main` | Measures `main` and your branch the same way, then shows before → after | 2× a run |
| `git push` | Runs `report --quick` and stops the push if a score dropped | seconds |

Every run writes `build/flutter_perf/report.html`, `report.md` and `report.json`, and saves a copy in `.flutter_perf/history/` for the trend chart.

Common options: `--device <id>`, `--no-phone`, `--no-apk`, `--no-ios`, `--baseline last|none|<file>`, `--no-open`. `flutter_perf <command> --help` lists them all.

## With Claude Code: `/perf`

`init` adds a `/perf` skill (`.claude/skills/perf/SKILL.md`; commit it so the team gets it). In Claude Code, type:

```
/perf            # full run: measure, plan, fix everything, verify, measure again
/perf quick      # code only, no phone
/perf startup    # one aspect: code, size, startup or scroll
```

Claude measures, shows a plan and waits for your yes. It then runs `flutter_perf fix`, fixes the findings `fix` leaves for you (horizontal rows, unsized images, app size, startup, janky scrolling), checks analyze and tests, and shows before → after. It doesn't commit. Skip the skill with `flutter_perf init --no-claude`.

## What it scores

| Aspect | How | Needs |
|---|---|---|
| Code: lists that build every row | `ListView(children: …)`, or a `Column`/`Row` of data inside a scroll view | nothing |
| Code: images decoded at full size | `Image.network` / `CachedNetworkImage` without a cache size, `NetworkImage` outside `ResizeImage` | nothing |
| App size: Android APK (arm64) | Release build, obfuscated, Dart symbols split out | Android SDK |
| App size: iOS app | Unsigned release build | macOS + Xcode |
| Startup to first frame | Median of 5 cold starts in profile mode | a phone |
| Scroll: p90 build / raster, janky frames | Opens the app, follows `scroll.steps`, flings the biggest list | a phone |

A phone run also adds **What the fixes are worth**: a 1,000-row list and a 4000×3000 photo measured without and with each fix, on your phone.

**Scoring:** 100 at or under budget, falling in a straight line to 0 at twice the budget (10% over = 90). Code findings have a budget of 0 and cost 25 each. The overall score averages the aspects both runs measured.

## The phone

- **Plug it in by USB.** The first plugged-in phone is used; simulators and emulators are skipped because their timings mean nothing.
- **iPhone:** Developer Mode on, the Mac trusted, a signing team Xcode can use. Keep it unlocked. Release flavors often can't be signed for a test phone, so `init` points phone runs at your dev flavor (`phone_flavor`). A Wi-Fi-connected iPhone is skipped, since iOS blocks Flutter from reaching the app unless it has Local Network access; pass `--device <id>` to try anyway.
- **Android:** USB debugging on.
- The scroll test runs your real `main()`. If the first screen has no list, set `scroll.steps` in `perf.yaml` to get to one: `type` into fields (found by label or hint), `tap` texts, `wait` for data. A login works this way; use test credentials only, since `perf.yaml` is committed. The older `scroll.tap: [A, B]` still works. Your `.env` files and config are used as they are.

## What `fix` changes

| Finding | Fixed automatically | Left for you, with the reason, when |
|---|---|---|
| List that builds every row | `ListView(children: items.map(…).toList())`, `List.generate`, or a `Column` of data directly in a `SingleChildScrollView` → `ListView.builder` | The rows aren't a plain `.map`/`List.generate`, the `Column` sets layout `ListView` can't keep, it's a horizontal `Row` (needs a fixed height), or it sits in a `Column` without `Expanded` |
| Image at full size | Gets `cacheWidth`/`cacheHeight` (`memCacheWidth` for `CachedNetworkImage`) at 3× its drawn size; or becomes your own sized-image widget if `image_widget` is set | It has no number for width or height, or it's a `NetworkImage` provider |
| Size, startup, scroll timings | — | Always yours; the plan gives a hint for each |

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
  steps:                                   # how to reach the main list
    - type: {Email: perf@example.com, Password: perf1234}   # field label or hint → text
    - tap: Log in                          # any text on screen
    - wait: 2                              # seconds, e.g. while data loads
budgets:
  apk_mb: 25.8                             # set by flutter_perf budgets
  ios_app_mb: 32.1
  startup_ms: 1500
  scroll_p90_build_ms: 8                   # half a 60 Hz frame
  scroll_p90_raster_ms: 8
  jank_pct: 5
  eager_lists: 0
  full_size_images: 0
image_widget:                              # optional
  class: AppNetworkImage
  import: package:my_app/widgets/app_network_image.dart
  url_param: url
exclude: [lib/legacy/]
```

## The push check

`init` adds a few lines to your pre-push hook (it respects `core.hooksPath`, so Husky setups work). It runs `flutter_perf report --quick --fail-on-drop` against `perf_baseline.json`. Skip it once with `FLUTTER_PERF_SKIP=1 git push` when the tooling itself is broken.

## In CI

`flutter_perf report --no-phone --no-ios --no-open --fail-on-drop` scores the code and APK size on a Linux runner and exits 1 when a score drops. Upload `build/flutter_perf/` as an artifact to keep the report.

## Develop

```bash
dart pub get
dart analyze
dart test
dart pub global activate --source path .
```
