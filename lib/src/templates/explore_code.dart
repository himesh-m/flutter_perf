// Appended to the phone test. `flutter_perf screens` runs it with _exploreMode on: from where
// perf.yaml's setup steps end, it taps what is on each screen, notes the screens that open and
// how to reach them, and goes back - never tapping anything that buys, changes data, posts,
// signs out or leaves the app.
const String exploreCode = r'''

// --- flutter_perf screens -----------------------------------------------------------------

Widget? _rootWidget(WidgetTester tester) {
  final Iterable<Element> views = find.byType(View).evaluate();
  return views.isEmpty ? null : (views.first.widget as View).child;
}

bool _isTappable(Widget w) =>
    (w is InkResponse && w.onTap != null) ||
    (w is GestureDetector && w.onTap != null) ||
    (w is CupertinoButton && w.onPressed != null);

final RegExp _pageLike = RegExp(r'(Page|Screen|View|Menu|Tab|Sheet|Dialog|Route)$');

// The screen on show: the innermost of the app's own widgets that looks like a page and is
// actually visible (a hidden tab in an IndexedStack isn't).
String _screenName(WidgetTester tester) {
  String? page;
  String? any;
  final Finder mine = find
      .byWidgetPredicate((Widget w) => _appWidgets.contains(w.runtimeType.toString().split('<').first))
      .hitTestable();
  for (final Element e in mine.evaluate()) {
    final String n = e.widget.runtimeType.toString().split('<').first;
    any = n; // innermost, when nothing looks like a page
    if (_pageLike.hasMatch(n)) page = n;
  }
  return page ?? any ?? 'Start';
}

bool _isAt(WidgetTester tester, String name) =>
    _screenName(tester) == name || _visibleApp(tester).contains(name);

// The app's own widgets on show, outermost first.
List<String> _visibleApp(WidgetTester tester) => <String>[
  for (final Element e in find
      .byWidgetPredicate((Widget w) => _appWidgets.contains(w.runtimeType.toString().split('<').first))
      .hitTestable()
      .evaluate())
    e.widget.runtimeType.toString().split('<').first,
];

// A tap that draws something over the screen (an overlay, a sheet) has no page of its own:
// name it after the innermost app widget that wasn't there before.
String _newName(WidgetTester tester, List<String> before, String fallback) {
  final List<String> fresh = <String>[
    for (final String n in _visibleApp(tester))
      if (!before.contains(n)) n,
  ];
  if (fresh.isEmpty) return fallback;
  return fresh.lastWhere(_pageLike.hasMatch, orElse: () => fresh.last);
}

Route<Object?>? _topRoute(WidgetTester tester) {
  final Iterable<Element> scaffolds = find.byType(Scaffold).hitTestable().evaluate();
  return scaffolds.isEmpty ? null : ModalRoute.of(scaffolds.last);
}

// What a button says: its tooltip (icon buttons), else its first Text.
String? _labelOf(Element e) {
  String? label;
  int up = 0;
  e.visitAncestorElements((Element a) {
    final Widget w = a.widget;
    if (w is Tooltip && (w.message ?? '').trim().isNotEmpty) {
      label = w.message;
      return false;
    }
    return ++up < 6;
  });
  if (label != null) return label?.trim();
  void dig(Element c) {
    if (label != null) return;
    final Widget w = c.widget;
    if (w is Tooltip && (w.message ?? '').trim().isNotEmpty) {
      label = w.message;
    } else if (w is Text && (w.data ?? '').trim().isNotEmpty) {
      label = w.data;
    }
    if (label == null) c.visitChildren(dig);
  }

  e.visitChildren(dig);
  return label?.trim();
}

// Switches, checkboxes and text fields change settings or need input - never tapped.
bool _isInput(Element e) {
  bool input = false;
  bool isInput(Widget w) =>
      w is EditableText || w is Switch || w is CupertinoSwitch || w is Checkbox ||
      w is Radio<Object?> || w is Slider || w is CupertinoSlider;
  void dig(Element c) {
    if (input) return;
    if (isInput(c.widget)) {
      input = true;
      return;
    }
    c.visitChildren(dig);
  }

  dig(e);
  e.visitAncestorElements((Element a) {
    if (isInput(a.widget)) input = true;
    return !input;
  });
  return input;
}

// The never-tap word in [label], if any (whole words, any case).
String? _unsafe(String label) {
  final String l = label.toLowerCase();
  for (final String w in _neverTap) {
    if (RegExp('(^|[^a-z])${RegExp.escape(w)}([^a-z]|\$)').hasMatch(l)) return w;
  }
  return null;
}

// Steps worth trying on this screen, what was left alone and why, and how many tappable
// things had no text or tooltip to tap them by.
(List<List<String>>, List<List<String>>, int) _targets(WidgetTester tester, String screen) {
  final List<List<String>> steps = <List<String>>[];
  final List<List<String>> skipped = <List<String>>[];
  final Set<String> labels = <String>{};
  int unlabeled = 0;
  final Finder? list = _biggestList(tester);
  final Set<Element> rows = list == null
      ? <Element>{}
      : find.descendant(of: list, matching: find.byWidgetPredicate(_isTappable)).evaluate().toSet();
  bool rowTried = false;
  for (final Element e in find.byWidgetPredicate(_isTappable).hitTestable().evaluate()) {
    if (_isInput(e)) continue;
    final String? label = _labelOf(e);
    final String? bad = label == null ? null : _unsafe(label);
    // One row of the main list is enough to find its detail page; its text is often live data.
    if (rows.contains(e)) {
      if (rowTried) continue;
      rowTried = true;
      if (bad != null) {
        skipped.add(<String>[label ?? 'first row', screen, bad]);
      } else {
        steps.add(<String>['tap_row', '', '1']);
      }
      continue;
    }
    if (label == null) {
      unlabeled++;
      continue;
    }
    if (label.length > 40 || !labels.add(label)) continue;
    if (bad != null) {
      skipped.add(<String>[label, screen, bad]);
      continue;
    }
    steps.add(<String>['tap', label, '']);
  }
  return (steps, skipped, unlabeled);
}

class _Found {
  _Found(this.name, this.steps, {required this.route, required this.pushes, required this.depth, required this.list});

  final String name;
  final List<List<String>> steps;
  final bool route;
  final int pushes;
  final int depth;
  final bool list;

  Map<String, Object> toJson() => <String, Object>{
    'name': name,
    'steps': steps,
    'route': route,
    'pushes': pushes,
    'depth': depth,
    'list': list,
  };
}

// Gets back to [s]: already there; or one tap away (a tab - the tap that last led to it, or its
// own last step); or restart the app and follow its steps again, which is slower.
Future<bool> _goTo(WidgetTester tester, _Found s, Map<String, List<String>> reach) async {
  if (_isAt(tester, s.name)) return true;
  if (!s.route) {
    for (final List<String>? quick in <List<String>?>[reach[s.name], s.steps.isEmpty ? null : s.steps.last]) {
      if (quick == null || quick[0] != 'tap') continue;
      if (await _step(tester, quick[0], quick[1], quick[2]) == null && _isAt(tester, s.name)) return true;
    }
  }
  if (await _step(tester, 'restart', '', '') != null) return false;
  for (final List<String> step in s.steps) {
    if (await _step(tester, step[0], step[1], step[2]) != null) return false;
  }
  return _isAt(tester, s.name);
}

bool _leftApp() {
  final AppLifecycleState? state = WidgetsBinding.instance.lifecycleState;
  return state == AppLifecycleState.paused || state == AppLifecycleState.hidden;
}

Future<Map<String, Object>> _exploreApp(
  WidgetTester tester,
  void Function(String) progress,
  void Function(Map<String, Object>) save,
) async {
  final Stopwatch clock = Stopwatch()..start();
  final _Found start = _Found(
    _screenName(tester),
    <List<String>>[],
    route: false,
    pushes: 0,
    depth: 0,
    list: _biggestList(tester) != null,
  );
  final List<_Found> found = <_Found>[start];
  final Set<String> seen = <String>{start.name};
  final List<_Found> queue = <_Found>[start];
  final List<List<String>> skipped = <List<String>>[];
  int unlabeled = 0;
  String? stopped;
  // Labels already tried anywhere (tab bars show on every screen) and the tap that reaches a screen.
  final Set<String> tried = <String>{};
  final Map<String, List<String>> reach = <String, List<String>>{};
  Map<String, Object> result() => <String, Object>{
    'screens': <Map<String, Object>>[for (final _Found s in found) s.toJson()],
    'skipped': skipped,
    'unlabeled': unlabeled,
    'seconds': clock.elapsed.inSeconds,
    if (stopped != null) 'stopped': stopped,
  };
  save(result());
  while (queue.isNotEmpty && stopped == null) {
    final _Found at = queue.removeAt(0);
    if (!await _goTo(tester, at, reach)) {
      skipped.add(<String>[at.name, at.name, 'could not reach it again']);
      continue;
    }
    final (List<List<String>> taps, List<List<String>> skips, int blank) = _targets(tester, at.name);
    skipped.addAll(skips);
    unlabeled += blank;
    for (final List<String> tap in taps) {
      if (found.length >= _exploreMax) {
        stopped = 'found $_exploreMax screens (explore.max_screens)';
        break;
      }
      if (clock.elapsed > const Duration(minutes: _exploreMinutes)) {
        stopped = 'explored for $_exploreMinutes minutes (explore.minutes)';
        break;
      }
      if (tap[0] == 'tap' && !tried.add(tap[1])) continue;
      if (!_isAt(tester, at.name) && !await _goTo(tester, at, reach)) break;
      final Route<Object?>? before = _topRoute(tester);
      final List<String> shownBefore = _visibleApp(tester);
      progress('exploring ${at.name}: ${tap[0]} ${tap[1]}'.trim());
      if (await _step(tester, tap[0], tap[1], tap[2]) != null) continue;
      if (_leftApp()) {
        skipped.add(<String>[tap[1].isEmpty ? 'first row' : tap[1], at.name, 'opened another app']);
        stopped = 'a tap opened another app - add its text to explore.never_tap in perf.yaml';
        break;
      }
      final bool pushed = _topRoute(tester) != before;
      String name = _screenName(tester);
      // Same page underneath but something new on show: an overlay or sheet.
      if (name == at.name || !_pageLike.hasMatch(name)) {
        name = _newName(tester, shownBefore, name);
      }
      if (!pushed && tap[0] == 'tap') reach[name] = tap;
      if (name != at.name && seen.add(name)) {
        final _Found s = _Found(
          name,
          <List<String>>[...at.steps, tap],
          route: pushed,
          pushes: at.pushes + (pushed ? 1 : 0),
          depth: at.depth + 1,
          list: _biggestList(tester) != null,
        );
        found.add(s);
        if (s.depth < _exploreDepth) queue.add(s);
        save(result());
      }
      if (pushed) await _step(tester, 'back', '', '1');
    }
  }
  return result();
}
''';
