// Written by init to .claude/skills/perf/SKILL.md, so Claude Code users get /perf.
const String claudeSkill = r'''
---
name: perf
description: Measure this Flutter app with flutter_perf, fix every performance finding (automatic and manual), verify, and show the score before and after. Use when asked to run flutter_perf, improve performance, fix the scorecard, or for /perf.
---

# /perf: measure, fix everything, prove it

`flutter_perf` scores app size, startup, scrolling, memory and code out of 100, and names the slow functions, leaks and repeated network calls behind them. Your job is to raise
the score as far as it safely goes, then show before → after. Arguments, if given, narrow it:
`quick` (code only), `code`, `size`, `startup`, `scroll`, or a path under `lib/`.

## 1. Measure

- Check `flutter_perf --help` works. If not, tell the user to install it
  (`dart pub global activate --source git https://github.com/himesh-m/flutter_perf.git`) and stop.
- No `perf.yaml`? Run `flutter_perf init` first.
- Run `flutter devices`. A physical phone plugged in → `flutter_perf report --no-open`
  (about 12 min, run it in the background). No phone, or `quick` → `flutter_perf report --quick --no-open`
  and say startup and scroll were not measured.
- Read `build/flutter_perf/report.md` (the scorecard), `report.json` (`scores`, `metrics`,
  `overall`) and `findings.txt` (`file:line: [rule] problem`). Failed steps leave logs in
  `build/flutter_perf/logs/`.
- Scroll not measured because the first screen has no list? Read the app's first screens and
  set `scroll.steps` in `perf.yaml` (`type` into fields by label, `tap` texts, `wait` seconds)
  to reach the main list, with test credentials only. Show the user, then measure again.
- No "Leaks" section? Add `leaks:` to `perf.yaml`: for the main screens, steps that open and
  close each one from where the scroll ends (`[{tap: <button text or tooltip>}, {back: 1}]`).
- Copy `build/flutter_perf/report.json` to `build/flutter_perf-start.json`; that is the "before".
- Before touching code: `git status`. Ask the user to commit or stash if there are changes in
  files you will edit.

## 2. Plan, and get a yes

Show one short table: finding / aspect → what you'll change → automatic or by you. Group by
aspect. Don't edit until the user agrees (they may drop items).

## 3. Automatic fixes

`flutter_perf fix --yes --quick --no-open`: list rewrites, image cache sizes and missing
`const`. It rolls itself back if analyze or tests break; if it does, read the log it names, fix
the cause by hand instead, and carry on.

Unused assets ("Assets nothing refers to" in the report): never delete them yourself. Show the
list and ask the user which to remove, then run
`flutter_perf clean-assets --yes --only <path>,<path>` with exactly those. It checks the app and
restores everything if anything breaks.

## 4. Fix the rest by hand

Follow the project's own CLAUDE.md, lint rules and patterns over anything here. Keep each
change minimal. Never edit generated files.

| Finding | Fix |
|---|---|
| `eager_list`, horizontal `Row` in a scroll view | `SizedBox(height: <row height>)` + `ListView.builder(scrollDirection: Axis.horizontal, …)` |
| `eager_list`, scroll view inside a `Column` | Wrap it in `Expanded`, then `ListView.builder` |
| `eager_list`, `Column` with layout args or mixed children | `CustomScrollView` with `SliverList.builder` for the data part, `SliverToBoxAdapter` for the rest |
| `full_size_image`, no width/height | Give it the size it's drawn at (from its parent), then `cacheWidth` ≈ 3× width |
| `full_size_image`, `NetworkImage` provider | `ResizeImage(NetworkImage(url), width: <3× drawn width>)` |
| App size over budget | Start from the report's "Biggest parts of the Android APK"; compress big images, `deferred as` for heavy screens, drop packages nothing imports. Ask before removing a package or asset |
| Memory over budget | Size images to the drawn size, dispose controllers and streams, don't keep whole model lists in widgets; compare the "Memory after" column per screen |
| Startup over budget | Read "Where startup time goes": a big engine share means native setup or plugins; a big `main()` share means app code. Find awaits in `main()` and the first screen's `initState`; defer what the first frame doesn't need (`unawaited` with a reason, or after `addPostFrameCallback`); lazy DI registrations |
| Scroll build time / jank | Start from "Where scroll time goes" for the worst screen in "Scroll by screen": fix the top widgets marked as yours first: `const` constructors, smaller `BlocBuilder` scopes with `buildWhen`, no sorting/parsing in `build()`, `itemExtent`/`prototypeItem` on fixed-height lists |
| Slow function in "Where CPU time goes" | Your code (a `lib/` path) with a big total: open it, move the work out of the hot path (cache it in state, compute it once in the cubit, `compute()` for heavy parsing) |
| "Rebuilds while nothing was touched" | Find what drives them (timer, stream, `AnimationController.repeat`, a cubit emitting the same state); stop it when off screen, add `buildWhen`, or make states `Equatable` so equal ones don't rebuild |
| Leaks | Each class listed outlives its screen: dispose every controller, cancel subscriptions and timers in `dispose()`/`close()`, remove listeners, don't keep screens' objects in singletons |
| Network repeats | The same call fetched again: cache it in the repository or fetch once and share; failed calls: check the address and error handling |
| First screen slow | Splash delays, sequential awaits before the first screen's data, no cached data; load in parallel (`Future.wait`) and show cached data first |
| Page transitions janky | The opened screen does too much in its first frame: defer heavy work to after the transition, size images, avoid building off-screen tabs |
| Scroll raster time | Fewer `Opacity`/`ClipRRect`/shadows in rows, `RepaintBoundary` around animated parts, sized images |

Anything you can't fix safely: leave it, and say why in the final summary.

## 5. Verify

- `dart analyze` (use `--fatal-infos` if the project's CI does) - no new issues.
- `flutter test` - nothing that passed before fails now.
- If you changed a screen and a phone or simulator is available, open it and check it still looks right.
  With the `dart` MCP server (init adds it to `.mcp.json`), launch the app and use its runtime
  errors and widget tree to confirm the screen still works.

## 6. Measure again and report

- Run the same report as step 1 with `--baseline build/flutter_perf-start.json`.
- Show: overall before → after, a row per aspect that changed, what was fixed (file:line),
  and what's left with the reason.
- If a score didn't move, say so plainly; don't claim a gain the numbers don't show.
- Don't commit. Suggest `git diff` review, then `flutter_perf baseline` and a commit.
''';
