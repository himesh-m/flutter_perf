import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/templates/explore_code.dart';

/// The one test a phone run installs: perf.yaml's setup steps, then every screen
/// (scroll and memory), then, if [benchmark], the fix benchmark.
String phoneTestFor(
  String entryImport,
  List<ScrollStep> setup,
  List<ScrollScreen> screens, {
  required bool benchmark,
  bool asyncMain = false,
  bool trace = true,
  String package = 'app',
  List<ScrollScreen> leaks = const <ScrollScreen>[],
  String libDir = '',
  bool explore = false,
  int exploreDepth = 2,
  int exploreMax = 25,
  int exploreMinutes = 10,
  List<String> neverTap = const <String>[],
  Iterable<String> appWidgets = const <String>[],
}) => '$phoneTest$exploreCode'
    .replaceAll('__EXPLORE__', '$explore')
    .replaceAll('__EXPLORE_DEPTH__', '$exploreDepth')
    .replaceAll('__EXPLORE_MAX__', '$exploreMax')
    .replaceAll('__EXPLORE_MINUTES__', '$exploreMinutes')
    .replaceAll('__NEVER_TAP__', neverTap.map(dartString).join(', '))
    .replaceAll('__APP_WIDGETS__', appWidgets.map(dartString).join(', '))
    .replaceAll(
      '__CALL_MAIN__',
      // `void main() async` can't be awaited by type, but still returns a Future at run time.
      asyncMain
          ? 'final Object? started = Function.apply(app.main, <Object?>[]);\n'
                '    if (started is Future<Object?>) await started;'
          : 'app.main();',
    )
    .replaceAll('__ENTRY__', entryImport)
    .replaceAll('__SETUP__', _steps(setup))
    .replaceAll(
      '__SCREENS__',
      screens.map((ScrollScreen s) => dartString(s.name)).join(', '),
    )
    .replaceAll(
      '__SCREEN_STEPS__',
      screens
          .map((ScrollScreen s) => '<List<String>>[${_steps(s.steps)}]')
          .join(', '),
    )
    .replaceAll('__BENCHMARK__', '$benchmark')
    .replaceAll('__TRACE__', '$trace')
    .replaceAll(
      '__FIRST_SCREEN__',
      '${_onlyWaits(setup) && (screens.isEmpty || _onlyWaits(screens.first.steps))}',
    )
    .replaceAll(
      '__LEAKS__',
      leaks.map((ScrollScreen s) => dartString(s.name)).join(', '),
    )
    .replaceAll(
      '__LEAK_STEPS__',
      leaks
          .map((ScrollScreen s) => '<List<String>>[${_steps(s.steps)}]')
          .join(', '),
    )
    .replaceAll('__PACKAGE__', package)
    .replaceAll('__LIB_DIR__', dartString(libDir));

// main() → first list is only a fair number when nothing has to be typed or tapped first.
bool _onlyWaits(List<ScrollStep> steps) =>
    steps.every((ScrollStep s) => s.kind == 'wait');

String _steps(List<ScrollStep> steps) => steps
    .map(
      (ScrollStep s) =>
          '<String>[${dartString(s.kind)}, ${dartString(s.target)}, ${dartString(s.value)}]',
    )
    .join(', ');

/// [s] as a single-quoted Dart string literal.
String dartString(String s) {
  final String escaped = s
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll(r'$', r'\$')
      .replaceAll('\n', r'\n');
  return "'$escaped'";
}

// Written into the app for a phone run and deleted after; see Timings.
// The __NAME__ placeholders are filled in by phoneTestFor.
const String phoneTest = r'''
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
// It comes with integration_test, so the app doesn't need to list it.
// ignore: depend_on_referenced_packages
import 'package:vm_service/vm_service.dart' as vm;
// ignore: depend_on_referenced_packages
import 'package:vm_service/vm_service_io.dart';

import '__ENTRY__' as app;

// flutter_perf: opens the app, follows perf.yaml's steps to each screen and flings its biggest
// vertical list while recording frame times and memory; then the fix benchmark.
const List<String> _screens = <String>[__SCREENS__];
const List<List<List<String>>> _screenSteps = <List<List<String>>>[__SCREEN_STEPS__];
const bool _benchmark = __BENCHMARK__;
const bool _trace = __TRACE__;
const bool _firstScreen = __FIRST_SCREEN__;
const List<String> _leaks = <String>[__LEAKS__];
const List<List<List<String>>> _leakSteps = <List<List<String>>>[__LEAK_STEPS__];
const int _cycles = 5;
const String _package = '__PACKAGE__';
// Profile builds name the app's files by their path on the Mac, not package:.
const String _libDir = __LIB_DIR__;
const int _rows = 1000;
const List<List<String>> _setup = <List<String>>[__SETUP__];
// flutter_perf screens: tap through the app to find its screens instead of measuring.
const bool _exploreMode = __EXPLORE__;
const int _exploreDepth = __EXPLORE_DEPTH__;
const int _exploreMax = __EXPLORE_MAX__;
const int _exploreMinutes = __EXPLORE_MINUTES__;
const List<String> _neverTap = <String>[__NEVER_TAP__];
const Set<String> _appWidgets = <String>{__APP_WIDGETS__};
// The app's root widget, kept so a `restart` step can rebuild it fresh.
Widget? _app;

void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  void report(String key, Object? value) {
    binding.reportData = <String, Object?>{...?binding.reportData, key: value};
  }

  // Shows in build/flutter_perf/logs while the run goes, so a stuck step is easy to find.
  void progress(String what) {
    debugPrint('flutter_perf: $what');
    report('last_step', what);
  }

  testWidgets('flutter_perf scroll', (WidgetTester tester) async {
    // DevTools' Network tab reads this log; it has to be on before the app's first request.
    HttpClient.enableTimelineLogging = true;
    final _Vm? v = _trace ? await _Vm.connect() : null;
    final int? appStart = await v?.now();
    final Stopwatch sinceMain = Stopwatch()..start();
    // An async main() (loading .env, say) has to finish before the first screen exists.
    progress('starting the app');
    __CALL_MAIN__
    progress('app started');
    if (_firstScreen) report('first_screen_ms', await _firstScreenMs(tester, sinceMain));
    await _settle(tester);
    _app = _rootWidget(tester);
    for (final List<String> step in _setup) {
      progress('setup step: ${step[0]} ${step[1]}');
      final String? error = await _step(tester, step[0], step[1], step[2]);
      if (error != null) {
        report('scroll_error', error);
        return;
      }
    }
    if (_exploreMode) {
      progress('exploring the app');
      // Saved as it goes, so an error in the app part-way still leaves what was found.
      report('explore', await _exploreApp(tester, progress, (Map<String, Object> m) => report('explore', m)));
      return;
    }
    progress('CPU samples for app start');
    if (v != null && appStart != null) report('cpu_start', await v.hot(appStart));
    report('screens', _screens);
    for (int s = 0; s < _screens.length; s++) {
      progress('screen ${_screens[s]}');
      String? error;
      Future<void> go() async {
        for (final List<String> step in _screenSteps[s]) {
          error = await _step(tester, step[0], step[1], step[2]);
          if (error != null) break;
        }
      }
      // Steps that tap or go back are page transitions; time their frames too.
      if (_screenSteps[s].any((List<String> step) => step[0] != 'wait')) {
        await _watch(binding, go, 'open_$s');
      } else {
        await go();
      }
      final Finder? list = error == null ? _biggestList(tester) : null;
      if (list == null) {
        report('screen_${s}_error', error ?? 'no vertical list on screen - check its steps in perf.yaml');
        // Later screens start from where this one left off, so stop here.
        break;
      }
      final int? scrollStart = await v?.now();
      await binding.watchPerformance(() async {
        for (int i = 0; i < 5; i++) {
          await tester.fling(list, const Offset(0, -500), 2500);
          await _settle(tester);
        }
        for (int i = 0; i < 5; i++) {
          await tester.fling(list, const Offset(0, 500), 2500);
          await _settle(tester);
        }
      }, reportKey: 'scroll_$s');
      // The VM samples the CPU all the time in profile mode; this just reads that window back.
      if (v != null && scrollStart != null) report('cpu_$s', await v.hot(scrollStart));
      final int rss = ProcessInfo.currentRss;
      report('screen_${s}_rss_bytes', rss);
      // Tracing below costs memory too, so the peak is taken before the first trace.
      if (s == 0) report('memory_peak_bytes', ProcessInfo.maxRss);
      if (rss > ((binding.reportData?['memory_peak_bytes'] as int?) ?? 0)) {
        report('memory_peak_bytes', rss);
      }
      if (_trace) {
        // DevTools' "Track widget builds", on a second scroll so it can't slow the one scored above.
        debugProfileBuildsEnabled = true;
        debugProfileLayoutsEnabled = true;
        debugProfilePaintsEnabled = true;
        try {
          final vm.Timeline timeline = await binding.traceTimeline(() async {
            for (final double dy in <double>[-500, -500, 500, 500]) {
              await tester.fling(list, Offset(0, dy), 2500);
              await _settle(tester);
            }
          }, streams: <String>['Dart', 'Embedder', 'GC']);
          report('costs_$s', _costs(timeline));
          report('trace_$s', timeline.toJson());
        } on Object catch (e) {
          report('trace_${s}_error', '$e');
        } finally {
          debugProfileBuildsEnabled = false;
          debugProfileLayoutsEnabled = false;
          debugProfilePaintsEnabled = false;
        }
        // Nothing touched: any widget built now rebuilds by itself (a timer, an endless animation).
        debugProfileBuildsEnabled = true;
        try {
          final vm.Timeline idle = await binding.traceTimeline(
            () => Future<void>.delayed(const Duration(seconds: 2)),
            streams: <String>['Dart', 'Embedder'],
          );
          report('idle_$s', _idle(idle));
        } on Object catch (e) {
          report('idle_${s}_error', '$e');
        } finally {
          debugProfileBuildsEnabled = false;
        }
      }
    }
    if (v != null) {
      report('leaks', _leaks);
      for (int l = 0; l < _leaks.length; l++) {
        progress('leak check ${_leaks[l]}');
        report('leak_$l', await _leakCheck(tester, binding, v, l));
      }
      progress('network calls');
      try {
        report('http', await v.http());
      } on Object catch (e) {
        report('http_error', '$e');
      }
    }
  }, timeout: const Timeout(Duration(minutes: _exploreMode ? _exploreMinutes + 4 : 12)));

  final Map<String, Object?> results = <String, Object?>{};

  Future<void> measureList(
    WidgetTester tester,
    String key,
    Widget list,
  ) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    final Stopwatch sw = Stopwatch()..start();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: list)));
    sw.stop();
    await tester.pumpAndSettle();
    final int built = find.byType(ListTile).evaluate().length;

    final Finder scrollable = find.byType(Scrollable).first;
    await binding.watchPerformance(() async {
      for (int i = 0; i < 4; i++) {
        await tester.fling(scrollable, const Offset(0, -600), 3000);
        await tester.pumpAndSettle();
      }
      for (int i = 0; i < 4; i++) {
        await tester.fling(scrollable, const Offset(0, 600), 3000);
        await tester.pumpAndSettle();
      }
    }, reportKey: '${key}_scroll');

    results['${key}_open_ms'] = sw.elapsedMicroseconds / 1000;
    results['${key}_rows_built'] = built;
  }

  if (_benchmark) {
    testWidgets('list: eager Column vs ListView.builder', (
    WidgetTester tester,
  ) async {
    progress('fix benchmark: lists');
    // Warm-up so the first variant doesn't pay for shader/font loading.
    await measureList(tester, 'warmup', const _LazyList());
    await measureList(tester, 'eager', const _EagerList());
    await measureList(tester, 'lazy', const _LazyList());
  });
  }

  if (_benchmark) {
    testWidgets('image: full decode vs decode at drawn size', (
    WidgetTester tester,
  ) async {
    progress('fix benchmark: images');
    final Uint8List photo = await tester.runAsync(_photoPng) ?? Uint8List(0);

    Future<Map<String, num>> decode(int? targetWidth) async {
      final List<double> times = <double>[];
      int bytes = 0;
      for (int i = 0; i < 6; i++) {
        final Stopwatch sw = Stopwatch()..start();
        final ui.Codec codec =
            await ui.instantiateImageCodec(photo, targetWidth: targetWidth);
        final ui.FrameInfo frame = await codec.getNextFrame();
        sw.stop();
        bytes = frame.image.width * frame.image.height * 4;
        frame.image.dispose();
        codec.dispose();
        if (i > 0) times.add(sw.elapsedMicroseconds / 1000);
      }
      times.sort();
      return <String, num>{
        'decode_ms_median': times[times.length ~/ 2],
        'memory_bytes': bytes,
      };
    }

    // 80 px avatar on a 3x screen = 240 px, which is what AppNetworkImage asks for.
    final Map<String, num>? full = await tester.runAsync(() => decode(null));
    final Map<String, num>? sized = await tester.runAsync(() => decode(240));
    results['image_full'] = full;
    results['image_sized'] = sized;
    results['image_file_bytes'] = photo.length;

    results['build_mode'] = kProfileMode
        ? 'profile'
        : kReleaseMode
            ? 'release'
            : 'debug';
    binding.reportData = <String, Object?>{
      ...?binding.reportData,
      'results': results,
    };
  });
  }
}

// Frames timed like a scroll; a step with no frames (nothing moved) reports nothing.
Future<void> _watch(
  IntegrationTestWidgetsFlutterBinding binding,
  Future<void> Function() action,
  String key,
) async {
  try {
    await binding.watchPerformance(action, reportKey: key);
  } on StateError {
    // No frames to summarize; the action still ran.
  }
}

// main() to the first screen showing a list with nothing loading - what a user waits for.
Future<int?> _firstScreenMs(WidgetTester tester, Stopwatch sinceMain) async {
  while (sinceMain.elapsed < const Duration(seconds: 20)) {
    await tester.pump(const Duration(milliseconds: 16));
    final bool loading = find
        .byWidgetPredicate((Widget w) => w is ProgressIndicator || w is CupertinoActivityIndicator)
        .evaluate()
        .isNotEmpty;
    if (!loading && _biggestList(tester) != null) return sinceMain.elapsedMilliseconds;
  }
  return null;
}

// Frames built and widgets rebuilt while nothing was touched.
Map<String, Object> _idle(vm.Timeline timeline) {
  int frames = 0;
  for (final vm.TimelineEvent e in timeline.traceEvents ?? <vm.TimelineEvent>[]) {
    final Map<String, Object?>? j = e.json;
    if (j != null && j['ph'] == 'B' && j['name'] == 'BUILD') frames++;
  }
  return <String, Object>{
    'frames': frames,
    'widgets': <List<Object>>[
      for (final List<Object> c in _costs(timeline))
        if (c[1] == 'build') c,
    ],
  };
}

// Opens and closes a screen _cycles times and lists the app's classes with more instances
// after than before - each one still alive after its screen closed, like DevTools' memory diff.
Future<Map<String, Object>> _leakCheck(
  WidgetTester tester,
  IntegrationTestWidgetsFlutterBinding binding,
  _Vm v,
  int l,
) async {
  // A restart step puts the app at its start once; the cycles repeat only the rest.
  for (final List<String> step in _leakSteps[l]) {
    if (step[0] != 'restart') continue;
    if (await _step(tester, step[0], step[1], step[2]) case final String e) {
      return <String, Object>{'error': e};
    }
  }
  Future<String?> cycle() async {
    for (final List<String> step in _leakSteps[l]) {
      if (step[0] == 'restart') continue;
      final String? error = await _step(tester, step[0], step[1], step[2]);
      if (error != null) return error;
    }
    return null;
  }

  String? error;
  // The first cycle warms caches up, and its frames are the open/close transition.
  await _watch(binding, () async => error = await cycle(), 'cycle_$l');
  if (error case final String e) return <String, Object>{'error': e};
  try {
    final Map<String, int> before = await v.counts();
    for (int i = 0; i < _cycles; i++) {
      if (await cycle() case final String e) return <String, Object>{'error': e};
    }
    final Map<String, int> after = await v.counts();
    return <String, Object>{
      'grew': <List<Object>>[
        for (final MapEntry<String, int> c in after.entries)
          if (c.value - (before[c.key] ?? 0) >= _cycles) <Object>[c.key, c.value - (before[c.key] ?? 0)],
      ],
    };
  } on Object catch (e) {
    return <String, Object>{'error': '$e'};
  }
}

String _appUrl(String url) => _libDir.isNotEmpty && url.startsWith(_libDir)
    ? 'package:$_package/${url.substring(_libDir.length)}'
    : url;

bool _mine(String? url) =>
    url != null && (url.startsWith('package:$_package/') || url.contains('/$_package/lib/'));

// The app's own VM Service, which is what DevTools talks to.
class _Vm {
  _Vm(this.service, this.isolateId);

  final vm.VmService service;
  final String isolateId;

  static Future<_Vm?> connect() async {
    try {
      final developer.ServiceProtocolInfo info = await developer.Service.getInfo();
      final Uri? uri = info.serverUri;
      final String? id = developer.Service.getIsolateId(Isolate.current);
      if (uri == null || id == null) return null;
      final vm.VmService service = await vmServiceConnectUri(
        'ws://localhost:${uri.port}${uri.path}ws',
      );
      return _Vm(service, id);
    } on Object {
      // Without the VM Service there are no CPU, leak or network details; timings still work.
      return null;
    }
  }

  Future<int> now() async => (await service.getVMTimelineMicros()).timestamp ?? 0;

  // DevTools' CPU profiler, bottom up: [function, script, self µs, total µs], the app's own first.
  Future<Map<String, Object>> hot(int from) async {
    try {
      final int to = await now();
      final vm.CpuSamples s = await service.getCpuSamples(isolateId, from, to - from);
      final int period = s.samplePeriod ?? 0;
      final List<List<Object>> rows = <List<Object>>[
        for (final vm.ProfileFunction f in s.functions ?? <vm.ProfileFunction>[])
          // Engine and VM frames have no script; DevTools hides them by default too.
          if ((f.resolvedUrl ?? '').isNotEmpty &&
              ((f.exclusiveTicks ?? 0) > 0 || (f.inclusiveTicks ?? 0) > 0))
            <Object>[
              _name(f.function as Object?),
              _appUrl(f.resolvedUrl ?? ''),
              (f.exclusiveTicks ?? 0) * period,
              (f.inclusiveTicks ?? 0) * period,
            ],
      ]..sort((List<Object> a, List<Object> b) => (b[2] as int).compareTo(a[2] as int));
      final List<List<Object>> app = <List<Object>>[
        for (final List<Object> r in rows)
          if (_mine(r[1] as String)) r,
      ]..sort((List<Object> a, List<Object> b) => (b[3] as int).compareTo(a[3] as int));
      return <String, Object>{
        'samples': s.sampleCount ?? 0,
        'period_us': period,
        'window_us': to - from,
        'top': rows.take(15).toList(),
        'app': app.take(15).toList(),
      };
    } on Object catch (e) {
      return <String, Object>{'error': '$e'};
    }
  }

  static String _name(Object? f) {
    if (f is vm.FuncRef) {
      final Object? owner = f.owner;
      return owner is vm.ClassRef ? '${owner.name}.${f.name}' : '${f.name}';
    }
    if (f is vm.NativeFunction) return f.name ?? 'native';
    return '$f';
  }

  // Live instances of the app's own classes after a full GC.
  Future<Map<String, int>> counts() async {
    final vm.AllocationProfile p = await service.getAllocationProfile(isolateId, gc: true);
    return <String, int>{
      for (final vm.ClassHeapStats c in p.members ?? <vm.ClassHeapStats>[])
        if (_mine(c.classRef?.library?.uri))
          '${c.classRef?.name}|${c.classRef?.library?.uri}': c.instancesCurrent ?? 0,
    };
  }

  // DevTools' Network tab: [method, address without query, status, ms, bytes, start µs, query hash].
  Future<List<List<Object>>> http() async {
    final vm.HttpProfile p = await service.getHttpProfile(isolateId);
    return <List<Object>>[
      for (final vm.HttpProfileRequestRef r in p.requests)
        if (r.uri.host != 'localhost' && r.uri.host != '127.0.0.1')
          <Object>[
            r.method,
            '${r.uri.scheme}://${r.uri.host}${r.uri.path}',
            r.response?.statusCode ?? 0,
            if (r.endTime case final DateTime end) end.difference(r.startTime).inMilliseconds else -1,
            r.response?.contentLength ?? -1,
            r.startTime.microsecondsSinceEpoch,
            // Query strings can hold tokens, so only whether two requests match is kept.
            r.uri.query.hashCode,
          ],
    ];
  }
}

const Set<String> _phases = <String>{'BUILD', 'LAYOUT', 'PAINT'};

// Self time and count per widget or render object, like DevTools' build/layout/paint tracking:
// [name, kind, count, self microseconds], biggest first.
List<List<Object>> _costs(vm.Timeline timeline) {
  final Map<int, List<List<Object>>> stacks = <int, List<List<Object>>>{};
  final Map<String, List<num>> totals = <String, List<num>>{};
  final List<Map<String, Object?>> events = <Map<String, Object?>>[
    for (final vm.TimelineEvent e in timeline.traceEvents ?? <vm.TimelineEvent>[])
      if (e.json case final Map<String, Object?> j) j,
  ]..sort((Map<String, Object?> a, Map<String, Object?> b) =>
      ((a['ts'] as num?) ?? 0).compareTo((b['ts'] as num?) ?? 0));
  for (final Map<String, Object?> e in events) {
    final String name = '${e['name']}';
    final int tid = (e['tid'] as num?)?.toInt() ?? 0;
    final num ts = (e['ts'] as num?) ?? 0;
    final List<List<Object>> stack = stacks.putIfAbsent(tid, () => <List<Object>>[]);
    if (e['ph'] == 'B') {
      // [name, start, child time, phase]
      final String phase = _phases.contains(name)
          ? name
          : (stack.isEmpty ? '' : stack.last[3] as String);
      stack.add(<Object>[name, ts, 0, phase]);
    } else if (e['ph'] == 'E' && stack.isNotEmpty) {
      final List<Object> open = stack.removeLast();
      final num dur = ts - (open[1] as num);
      if (stack.isNotEmpty) stack.last[2] = (stack.last[2] as num) + dur;
      final String phase = open[3] as String;
      final String n = open[0] as String;
      if (phase.isEmpty || _phases.contains(n) || n.contains(' ')) continue;
      final String kind = !n.startsWith('Render')
          ? 'build'
          : (phase == 'PAINT' ? 'paint' : 'layout');
      final List<num> t = totals.putIfAbsent('$kind|$n', () => <num>[0, 0]);
      t[0] += 1;
      t[1] += dur - (open[2] as num);
    }
  }
  final List<List<Object>> rows = <List<Object>>[
    for (final MapEntry<String, List<num>> t in totals.entries)
      <Object>[t.key.split('|')[1], t.key.split('|')[0], t.value[0], t.value[1]],
  ]..sort((List<Object> a, List<Object> b) => (b[3] as num).compareTo(a[3] as num));
  return rows.take(25).toList();
}

Finder? _biggestList(WidgetTester tester) {
  Finder? biggest;
  double biggestHeight = 0;
  final Finder lists = find.byWidgetPredicate(
    (Widget w) => w is Scrollable && w.axisDirection == AxisDirection.down,
  );
  for (int i = 0; i < lists.evaluate().length; i++) {
    final Finder f = lists.at(i);
    final double h = tester.getSize(f).height;
    if (h > biggestHeight) {
      biggestHeight = h;
      biggest = f;
    }
  }
  return biggest;
}

// One perf.yaml step; returns what went wrong, or null.
Future<String?> _step(WidgetTester tester, String kind, String target, String value) async {
  switch (kind) {
    case 'back':
      for (int i = 0; i < int.parse(value); i++) {
        await tester.binding.handlePopRoute();
        await _settle(tester);
      }
      return null;
    case 'restart':
      final Widget? root = _app;
      if (root == null) return 'the app could not be restarted';
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.pumpWidget(root);
      await _settle(tester);
      for (final List<String> step in _setup) {
        final String? error = await _step(tester, step[0], step[1], step[2]);
        if (error != null) return error;
      }
      return null;
    case 'tap_row':
      final Finder? list = _biggestList(tester);
      if (list == null) return 'no list on screen to tap a row of';
      final Finder rows = find
          .descendant(of: list, matching: find.byWidgetPredicate(_isTappable))
          .hitTestable();
      final int n = int.tryParse(value) ?? 1;
      if (rows.evaluate().length < n) return 'the list on screen has no row $n to tap';
      await tester.tap(rows.at(n - 1));
      await _settle(tester);
      return null;
    case 'wait':
      await tester.pump(Duration(milliseconds: (double.parse(value) * 1000).round()));
      await _settle(tester);
      return null;
    case 'type':
    case 'type_if':
      Finder field = find.byWidgetPredicate(
        (Widget w) =>
            w is TextField &&
            (w.decoration?.labelText == target || w.decoration?.hintText == target),
      );
      if (field.evaluate().isEmpty) {
        field = find.ancestor(of: find.text(target), matching: find.byType(TextField));
      }
      if (field.evaluate().isEmpty) {
        return kind == 'type_if' ? null : 'no text field labelled "$target" to type into';
      }
      await tester.enterText(field.first, value);
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await _settle(tester);
      return null;
    default:
      Finder text = find.text(target);
      // An icon button has no text; its tooltip names it.
      if (text.evaluate().isEmpty) text = find.byTooltip(target);
      if (text.evaluate().isEmpty) {
        return kind == 'tap_if' ? null : 'nothing on screen says "$target" to tap';
      }
      // The same text can be a title and a button, and a whole page can sit in a tap-to-close-
      // keyboard GestureDetector: tap the text whose tappable wrapper is closest - the button.
      Finder hit = text.first;
      int closest = 1 << 30;
      final List<Element> all = text.evaluate().toList();
      for (int i = 0; i < all.length; i++) {
        int depth = 0;
        int found = -1;
        all[i].visitAncestorElements((Element a) {
          depth++;
          if (_isTappable(a.widget)) {
            found = depth;
            return false;
          }
          return true;
        });
        if (found >= 0 && found < closest) {
          closest = found;
          hit = text.at(i);
        }
      }
      await tester.ensureVisible(hit);
      await tester.tap(hit);
      await _settle(tester);
      return null;
  }
}

// Screens with endless animations never settle, so give up waiting after 5 seconds.
Future<void> _settle(WidgetTester tester) async {
  try {
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );
  } on FlutterError {
    await tester.pump(const Duration(milliseconds: 500));
  }
}
// A 4000x3000 noisy image, like a phone photo (noise keeps PNG from compressing it away).
Future<Uint8List> _photoPng() async {
  const int w = 4000;
  const int h = 3000;
  final Uint8List pixels = Uint8List(w * h * 4);
  int seed = 7;
  for (int i = 0; i < pixels.length; i += 4) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    pixels[i] = seed & 0xff;
    pixels[i + 1] = (seed >> 8) & 0xff;
    pixels[i + 2] = (seed >> 16) & 0xff;
    pixels[i + 3] = 0xff;
  }
  final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
    pixels,
  );
  final ui.ImageDescriptor descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: w,
    height: h,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  final ui.Codec codec = await descriptor.instantiateCodec();
  final ui.Image image = (await codec.getNextFrame()).image;
  final ByteData? png = await image.toByteData(format: ui.ImageByteFormat.png);
  return png?.buffer.asUint8List() ?? Uint8List(0);
}

class _Row extends StatelessWidget {
  const _Row(this.i);
  final int i;

  @override
  Widget build(BuildContext context) => ListTile(
        leading: CircleAvatar(child: Text('${i % 100}')),
        // flutter_perf's own sample list, not the app's.
        title: Text('Sample row $i'),
        subtitle: Text(i.isEven ? 'flutter_perf benchmark' : 'list fix comparison'),
        trailing: const Icon(Icons.chevron_right),
      );
}

class _EagerList extends StatelessWidget {
  const _EagerList();

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        child: Column(
          children: List<Widget>.generate(_rows, (int i) => _Row(i)),
        ),
      );
}

class _LazyList extends StatelessWidget {
  const _LazyList();

  @override
  Widget build(BuildContext context) => ListView.builder(
        itemCount: _rows,
        itemBuilder: (BuildContext context, int i) => _Row(i),
      );
}
''';

const String driver = r'''
import 'dart:convert';
import 'dart:io';

// It comes with integration_test, so the app doesn't need to list it.
// ignore: depend_on_referenced_packages
import 'package:flutter_driver/flutter_driver.dart';
import 'package:integration_test/common.dart';

// flutter_perf: saves what the test reported to build/__NAME__.json even when a test failed
// (integrationDriver drops it then), with the failures, so one app error doesn't lose the run.
Future<void> main() async {
  final FlutterDriver driver = await FlutterDriver.connect();
  final String json = await driver.requestData(null, timeout: const Duration(minutes: 20));
  final Response response = Response.fromJson(json);
  await driver.close();
  final Map<String, Object?> out = <String, Object?>{
    ...?response.data,
    'failures': <String>[
      for (final Failure f in response.failureDetails ?? <Failure>[])
        '${f.methodName}: ${f.details}',
    ],
  };
  final File file = File('build/__NAME__.json');
  await file.create(recursive: true);
  await file.writeAsString(const JsonEncoder.withIndent('  ').convert(out));
  exit(response.allTestsPassed ? 0 : 1);
}
''';
