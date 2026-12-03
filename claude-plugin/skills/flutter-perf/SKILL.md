---
name: flutter-perf
description: Installs flutter_perf from its repo if it is missing, sets it up in a Flutter project, and runs any of its commands - init, screens, report (startup, scroll, memory, leaks, CPU, network, size, code), quick, fix, clean-assets, budgets, baseline, compare, devtools, ci, update. Use for /flutter-perf <command>, or whenever someone asks to check, measure, score, profile or speed up a Flutter app or set up flutter_perf.
argument-hint: "[init | screens | report | quick | fix | clean-assets | budgets | baseline | compare <branch> | devtools | ci | update]"
---

# /flutter-perf: install, set up and run flutter_perf

`flutter_perf` scores a Flutter app out of 100 for size, startup, scrolling, memory, leaks and
code, names the files, functions and calls behind each problem, fixes what it safely can, and
shows before → after. This skill installs it, sets the project up, then runs what was asked.

**Commands** - the first word after `/flutter-perf` (or the user's own words) picks one:

| Command | Does |
|---|---|
| `init` | Steps 1 and 2: install or update the tool, set this project up, write the steps that reach its lists, then a quick check |
| `screens` | Find the app's screens on the phone, let the user pick which to test, save them in perf.yaml |
| `report` (or nothing) | Step 1, step 2 if `perf.yaml` is missing, then a full measure (phone on USB for startup and scroll) |
| `quick` | Code checks only, no phone, under a minute |
| `fix` | Measure, plan, ask, fix automatically and by hand, verify, before → after |
| `clean-assets` | Delete unused images and fonts, asking for each one |
| `budgets` / `baseline` | Limits from the last run / save it to compare later runs with |
| `compare <branch>` | This branch against another, measured the same way |
| `devtools` | Profile-mode run opened in DevTools |
| `ci` | GitHub workflow that scores every pull request |
| `update` | Reinstall the latest tool from the repo |

Every command starts with step 1.

## 1. Make sure the tool is there (every time, takes a second)

- `flutter --version` must work. If not, say Flutter must be on PATH and stop. If the project
  pins a version (`.fvmrc`, `.fvm/`), use that SDK's `bin` first on PATH.
- `flutter_perf --help` (or `~/.pub-cache/bin/flutter_perf --help`). Missing → install:
  ```
  dart pub global activate --source git https://github.com/himesh-m/flutter_perf.git
  ```
  It's a public repo; a failure here is usually no network or no `git` on PATH - say which.
- `~/.pub-cache/bin` not on PATH → call it by full path and tell the user once to add it.
- "update" → run the same install command; it replaces the old version.

## 2. Set the project up (`init`, or once when `perf.yaml` is missing)

Run from the Flutter project root (the folder with `pubspec.yaml`). No `perf.yaml` there →
`flutter_perf init`. In a git worktree, or when the user doesn't want a push check, use
`flutter_perf init --no-hook` (the hook lives in the repo's shared `.git/hooks`).

Then make the phone run reach real screens. Read the app's first screens (its `main.dart`
home, splash, welcome or login pages) and fill in `perf.yaml`:

- `scroll.steps` - from launch to the main list: `tap` a visible text or an icon button's
  tooltip (a `PopupMenuButton` with no tooltip is "Show menu"), `type` into fields by label or
  hint, `wait` seconds for data. Use `tap_if` for anything that shows only sometimes (a
  welcome page a signed-in app skips, a popup): it taps when the text is there and moves on
  when it isn't. Prefer a guest or demo path; if a login is required, ask the
  user for a **test** account (perf.yaml is committed - never a real password).
- `scroll.screens` - the 2-4 longest, most-used lists (feed, search, chat, catalog), each
  with steps from where the last one ended. The worst one sets the score.
- `leaks:` - 2-3 screens opened and closed often (details pages, chat threads, settings,
  anything holding a controller, stream or timer), as `[{tap: <text or tooltip>}, {back: 1}]`.
- `only:` - only when the user wants one feature (a demo, a big app): the `lib/` folder whose
  code checks and fixes count. Size, startup, scroll and the asset scan still cover the whole
  app.
- Flavors: `init` picks `app.flavor`/`entry` for size and `phone_flavor`/`phone_entry` for the
  phone; check they exist and the phone one can be installed (usually dev or staging).

**With a phone on USB, let the phone find them:** run `flutter_perf screens` (in the
background, ~10 min). It taps through the app from where `scroll.steps` end - never anything
that buys, changes data, posts, signs out or leaves the app (`explore.never_tap` in perf.yaml
adds words) - and prints a numbered list: screen, scroll and/or leaks, how to get there, and
what it left alone. Without a terminal it writes nothing. Show the user the list, ask which
numbers to leave out (AskUserQuestion when available), then run
`flutter_perf screens --skip <numbers>` (or `--yes` for all, `--use <numbers>`) - that reuses the
search, no phone needed. Say what it couldn't reach (buttons with no text or tooltip).

**Without a phone, propose from the code.** Find the candidates in the code (tabs, routes, `ListView`/`SliverList`
screens, detail pages pushed from a list, screens with controllers or subscriptions). Show a
short table - screen, why it matters, scroll or leaks, the steps to reach it - and let the
user pick (AskUserQuestion with multi-select when available). Write only what they chose.

**Plain requests change the list too**: "also test the Orders list", "check Order details for
leaks", "only the checkout feature" → find the screen in the code, add it under
`scroll.screens`, `leaks` or `only`, show the diff, then run.

A screen reachable only through an icon with no text and no tooltip can't be tapped - suggest
giving that icon a `tooltip` (it helps screen readers too) rather than skipping the screen.

Show the user the `perf.yaml` changes. For `init`, finish with `flutter_perf report --quick --no-open`, give the score, and say what to run next (`/flutter-perf report` with a phone on USB, then `/flutter-perf fix`).

## 3. Run what was asked

| The user wants | Run |
|---|---|
| Everything / "how fast is it" | `flutter_perf report --no-open` |
| Quick check, no phone | `flutter_perf report --quick --no-open` |
| Fix the findings | Follow `.claude/skills/perf/SKILL.md` (written by init): measure, plan, yes, `flutter_perf fix`, manual fixes, verify, before → after |
| Only the automatic fixes | `flutter_perf fix` (shows the plan and asks; add `--yes` only if the user said so) |
| Remove unused images/fonts | `flutter_perf clean-assets` - it asks per asset; never pass `--yes` unless told |
| Set limits from this run | `flutter_perf budgets` |
| Save a baseline to compare with | `flutter_perf baseline`, then the user commits `perf_baseline.json` |
| This branch vs another | `flutter_perf compare <branch>` |
| Look at it in DevTools | `flutter_perf devtools` |
| Check every PR on GitHub | `flutter_perf ci`, then tell them which gitignored files (`.env`, keys) the workflow must create from secrets |
| What a flag does | `flutter_perf <command> --help` |

Phone runs:

- `flutter devices` first. Use a **physical** phone on **USB**; a phone marked "(wireless)" or
  a simulator/emulator is skipped and the run measures code and size only - say so.
- Keep the phone unlocked. A full run takes 10-15 minutes: run it in the background and wait
  for it to finish, don't poll.
- Profile builds may rewrite files under `ios/` (Xcode migrations). After the run, show
  `git status`; offer to restore `ios/` and `android/` changes the user didn't make.

## 4. Report back

Read `build/flutter_perf/report.md`. Give the overall score, the worst 3-5 aspects with their
numbers and budgets, and the files or functions named in "Can improve", CPU, Leaks, Network and
Rebuilds sections. Point to `build/flutter_perf/report.html` for the full page. If a step
failed, read `build/flutter_perf/logs/` and say what to change in `perf.yaml`.

## Rules

- Never commit, push or delete anything the user didn't ask for. `fix` and `clean-assets` roll
  back on their own if analyze or tests fail.
- Never write real credentials into `perf.yaml`.
- Don't hand-edit generated files (`*.g.dart`, `*.freezed.dart`, `lib/generated/`).
