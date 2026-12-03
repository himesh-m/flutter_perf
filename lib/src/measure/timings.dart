import 'dart:io';

import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/measure/device.dart';
import 'package:flutter_perf/src/measure/phone_sections.dart';
import 'package:flutter_perf/src/measure/shell.dart';
import 'package:flutter_perf/src/report/benchmark.dart';
import 'package:flutter_perf/src/report/format.dart';
import 'package:flutter_perf/src/report/scorecard.dart';
import 'package:flutter_perf/src/templates/phone_test.dart';

/// What a phone run measured.
class PhoneResult {
  PhoneResult(this.metrics, this.screens, this.benchmark, this.sections);

  final Map<String, num> metrics;

  /// One row per scrolled screen: name, p90 build, p90 raster, worst frame, janky, GCs, memory.
  final List<List<String>> screens;
  final List<Map<String, String>> benchmark;

  /// Startup split and the most expensive widgets per screen, like DevTools shows them.
  final List<ReportSection> sections;
}

/// Profile-mode timings on a real phone. The app is built once for startup and launched from
/// that build each time; scroll, memory and the benchmark share one test build. Both use the
/// same flavor, so the phone gets one app, not one per step.
class Timings {
  Timings(this.config, this.shell, this.device, {required this.out});

  final PerfConfig config;
  final Shell shell;
  final Device device;

  /// The report folder; timelines go in its traces/ folder.
  final String out;
  final List<ReportSection> _sections = <ReportSection>[];

  /// Taps through the app from where the setup steps end and returns what `_exploreApp` found
  /// (screens, how to reach each, what it left alone), or `{error: ...}`.
  Future<Map<String, Object?>> explore() async {
    if (!_hasIntegrationTest) {
      return <String, Object?>{
        'error':
            'integration_test is not in dev_dependencies - run flutter_perf init',
      };
    }
    shell.step(
      'exploring the app on ${device.name} (up to ${config.exploreMax} screens, ${config.exploreDepth} taps deep - keep it unlocked)',
    );
    final Map<String, Object?> data = await _drive(
      phoneTestFor(
        config.entryImport,
        config.scrollSteps,
        const <ScrollScreen>[],
        benchmark: false,
        asyncMain: _asyncMain,
        trace: false,
        package: config.package,
        libDir: Directory('${config.root}/lib').absolute.uri.toString(),
        explore: true,
        exploreDepth: config.exploreDepth,
        exploreMax: config.exploreMax,
        exploreMinutes: config.exploreMinutes,
        neverTap: config.neverTap,
        appWidgets: appClasses().keys,
      ),
    );
    if (data['scroll_error'] case final Object e) {
      return <String, Object?>{'error': '$e'};
    }
    final Map<String, Object?> found = asMap(data['explore']);
    final List<Object?> failures = data['failures'] is List<Object?>
        ? data['failures'] as List<Object?>
        : <Object?>[];
    // The app threw part-way: keep what was found, and say why it stopped.
    if (found.isNotEmpty && failures.isNotEmpty && found['stopped'] == null) {
      found['stopped'] =
          'the app threw an error (${'${failures.first}'.split('\n').where((String l) => l.trim().isNotEmpty).take(2).join(' ').trim()}) - fix it or add the button that led there to explore.never_tap';
    }
    return found.isEmpty
        ? <String, Object?>{
            'error':
                'the app did not report any screens${data['last_step'] == null ? '' : ' (it stopped at "${data['last_step']}")'} - see ${shell.logPath('flutter_perf_phone')}',
          }
        : found;
  }

  Future<PhoneResult> run({
    required int startupRuns,
    required bool benchmark,
    bool trace = true,
  }) async {
    final Map<String, num> metrics = <String, num>{};
    if (await startupMs(startupRuns) case final int ms)
      metrics['startup_ms'] = ms;
    if (!_hasIntegrationTest) {
      return PhoneResult(
        metrics,
        <List<String>>[],
        <Map<String, String>>[],
        _sections,
      );
    }
    shell.step(
      'profiling ${config.screens.length} screen(s)${benchmark ? ' and the fix benchmark' : ''} on ${device.name}',
    );
    final Map<String, Object?> data = await _drive(
      phoneTestFor(
        config.entryImport,
        config.scrollSteps,
        config.screens,
        benchmark: benchmark,
        asyncMain: _asyncMain,
        trace: trace,
        package: config.package,
        leaks: config.leaks,
        libDir: Directory('${config.root}/lib').absolute.uri.toString(),
      ),
    );
    for (final Object? f
        in data['failures'] is List<Object?>
            ? data['failures'] as List<Object?>
            : <Object?>[]) {
      // Often the app's own bug (a timer using context after dispose, say) - worth knowing.
      stdout.writeln(
        'flutter_perf: the app threw during the phone test - ${'$f'.split('\n').take(3).join(' ')}',
      );
    }
    final List<List<String>> screens = _screens(data, metrics);
    if (trace) {
      _traces(data);
      if (screens.isNotEmpty || data['first_screen_ms'] != null) {
        _sections.addAll(
          PhoneSections(data, config.package, appClasses()).build(metrics),
        );
      }
    }
    return PhoneResult(
      metrics,
      screens,
      benchmark ? benchmarkRows(data) : <Map<String, String>>[],
      _sections,
    );
  }

  /// Median time to first frame over [runs] cold starts of one profile build.
  Future<int?> startupMs(int runs) async {
    shell.step('building the profile app for ${device.name}');
    final String? binary = await _profileBuild();
    shell.step(
      'measuring startup on ${device.name} ($runs cold starts - keep it unlocked)',
    );
    final File info = File('${config.root}/build/start_up_info.json');
    final List<int> times = <int>[];
    final List<Map<String, Object?>> starts = <Map<String, Object?>>[];
    for (int i = 1; i <= runs; i++) {
      if (info.existsSync()) info.deleteSync();
      await shell.run('flutter', <String>[
        'run',
        '--profile',
        '--trace-startup',
        '-d',
        device.id,
        if (binary != null) '--use-application-binary=$binary' else ..._appArgs,
      ], log: 'startup');
      final num? micros = asNum(
        readJson(info.path)['timeToFirstFrameRasterizedMicros'],
      );
      if (micros == null) {
        final bool signing = File(
          shell.logPath('startup'),
        ).readAsStringSync().contains('Development Team');
        stdout.writeln(
          'flutter_perf: startup run $i failed - see ${shell.logPath('startup')}'
          '${signing ? '\n  This build could not be signed for the phone - set app.phone_flavor in perf.yaml '
                    'to a flavor it can install (often development).' : ''}',
        );
        return null;
      }
      times.add(micros ~/ 1000);
      starts.add(readJson(info.path));
      if (i == 1) _saveStartupTrace();
    }
    starts.sort(
      (Map<String, Object?> a, Map<String, Object?> b) =>
          (asNum(a['timeToFirstFrameRasterizedMicros']) ?? 0).compareTo(
            asNum(b['timeToFirstFrameRasterizedMicros']) ?? 0,
          ),
    );
    _startupSplit(starts[starts.length ~/ 2]);
    times.sort();
    return times[times.length ~/ 2];
  }

  /// DevTools' app-start view: how the median cold start splits between engine and app.
  void _startupSplit(Map<String, Object?> run) {
    final num? engine = asNum(run['timeToFrameworkInitMicros']);
    final num? app = asNum(run['timeAfterFrameworkInitMicros']);
    final num? first = asNum(run['timeToFirstFrameMicros']);
    final num? drawn = asNum(run['timeToFirstFrameRasterizedMicros']);
    if (engine == null || app == null || first == null || drawn == null) return;
    final num total = drawn;
    String pct(num v) => total == 0 ? '-' : '${(v / total * 100).round()}%';
    _sections.add(
      ReportSection(
        'Where startup time goes',
        const <String>['Phase', 'Time', 'Share'],
        <List<String>>[
          <String>[
            'Engine start → Flutter ready (native, engine, Dart VM)',
            fmt(engine / 1000, 'ms'),
            pct(engine),
          ],
          <String>[
            'Flutter ready → first frame built (your `main()` and first screen)',
            fmt(app / 1000, 'ms'),
            pct(app),
          ],
          <String>[
            'First frame built → on screen (raster)',
            fmt((drawn - first) / 1000, 'ms'),
            pct(drawn - first),
          ],
        ],
        note:
            'Median of the cold starts. The startup timeline is in `traces/startup.json`; open it in https://ui.perfetto.dev.',
      ),
    );
  }

  void _saveStartupTrace() {
    final File t = File('${config.root}/build/start_up_timeline.json');
    if (!t.existsSync()) return;
    Directory('$out/traces').createSync(recursive: true);
    t.copySync('$out/traces/startup.json');
  }

  /// Writes each screen's timeline to traces/ and turns its costs into a table.
  void _traces(Map<String, Object?> data) {
    final List<Object?> names = data['screens'] is List<Object?>
        ? data['screens'] as List<Object?>
        : <Object?>[];
    final Map<String, String> yours = appClasses();
    for (int i = 0; i < names.length; i++) {
      if (data['trace_${i}_error'] case final Object error) {
        stdout.writeln(
          'flutter_perf: no widget timings for "${names[i]}" - $error',
        );
        continue;
      }
      final String file = 'traces/scroll-${i + 1}-${_slug('${names[i]}')}.json';
      if (data['trace_$i'] case final Map<String, Object?> trace) {
        Directory('$out/traces').createSync(recursive: true);
        writeJson('$out/$file', trace);
      }
      final List<Object?> costs = data['costs_$i'] is List<Object?>
          ? data['costs_$i'] as List<Object?>
          : <Object?>[];
      if (costs.isEmpty) continue;
      _sections.add(
        ReportSection(
          'Where scroll time goes: ${names[i]}',
          const <String>[
            'Widget / render object',
            'Work',
            'Yours',
            'Times',
            'Self time',
          ],
          <List<String>>[
            for (final Object? c in costs.take(12))
              if (c is List<Object?> && c.length == 4)
                <String>[
                  '`${c[0]}`',
                  '${c[1]}',
                  yours['${c[0]}'] ?? '',
                  '${c[2]}',
                  fmt((asNum(c[3]) ?? 0) / 1000, 'ms'),
                ],
          ],
          note:
              'From a second scroll with DevTools-style build, layout and paint tracking (it slows the app, so '
              'scores come from the first). "Yours" names the file in lib/. Full timeline: `$file`, '
              'open in https://ui.perfetto.dev.',
        ),
      );
    }
  }

  /// Widget and render object classes declared in lib/, with their files.
  /// Widget classes declared in lib/, with their files.
  Map<String, String> appClasses() => appWidgetClasses(config);

  String _slug(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-|-$'), '');

  /// Path to a signed profile build of the app, or null to let flutter run build it.
  Future<String?> _profileBuild() async {
    final ProcessResult r = await shell.run('flutter', <String>[
      'build',
      if (device.ios) 'ios' else 'apk',
      '--profile',
      ..._appArgs,
    ], log: 'profile-build');
    if (r.exitCode != 0) {
      stdout.writeln(
        'flutter_perf: profile build failed - startup falls back to flutter run (${shell.logPath('profile-build')})',
      );
      return null;
    }
    final Directory out = Directory(
      device.ios
          ? '${config.root}/build/ios/iphoneos'
          : '${config.root}/build/app/outputs/flutter-apk',
    );
    if (!out.existsSync()) return null;
    final List<FileSystemEntity> built =
        out
            .listSync()
            .where(
              (FileSystemEntity e) => device.ios
                  ? e is Directory && e.path.endsWith('.app')
                  : e is File && e.path.endsWith('profile.apk'),
            )
            .toList()
          ..sort(
            (FileSystemEntity a, FileSystemEntity b) =>
                b.statSync().modified.compareTo(a.statSync().modified),
          );
    return built.isEmpty ? null : built.first.path;
  }

  /// Per-screen rows; the worst screen sets the scroll metrics, as a user feels the worst one.
  List<List<String>> _screens(
    Map<String, Object?> data,
    Map<String, num> metrics,
  ) {
    if (data['scroll_error'] case final Object error) {
      stdout.writeln('flutter_perf: scroll not measured - $error');
      return <List<String>>[];
    }
    final List<String> names = <String>[
      for (final Object? n
          in data['screens'] is List<Object?>
              ? data['screens'] as List<Object?>
              : <Object?>[])
        '$n',
    ];
    final List<List<String>> rows = <List<String>>[];
    for (int i = 0; i < names.length; i++) {
      if (data['screen_${i}_error'] case final Object error) {
        stdout.writeln('flutter_perf: "${names[i]}" not measured - $error');
        break;
      }
      final Map<String, Object?> s = asMap(data['scroll_$i']);
      final num frames = asNum(s['frame_count']) ?? 0;
      if (frames == 0) continue;
      final num build =
          asNum(s['90th_percentile_frame_build_time_millis']) ?? 0;
      final num raster =
          asNum(s['90th_percentile_frame_rasterizer_time_millis']) ?? 0;
      final num jank =
          ((asNum(s['missed_frame_build_budget_count']) ?? 0) +
              (asNum(s['missed_frame_rasterizer_budget_count']) ?? 0)) /
          frames *
          100;
      final num? rss = asNum(data['screen_${i}_rss_bytes']);
      _worst(metrics, 'scroll_p90_build_ms', build);
      _worst(metrics, 'scroll_p90_raster_ms', raster);
      _worst(metrics, 'jank_pct', jank);
      final num worst = <num>[
        asNum(s['worst_frame_build_time_millis']) ?? 0,
        asNum(s['worst_frame_rasterizer_time_millis']) ?? 0,
      ].reduce((num a, num b) => a > b ? a : b);
      rows.add(<String>[
        names[i],
        fmt(build, 'ms'),
        fmt(raster, 'ms'),
        fmt(worst, 'ms'),
        fmt(jank, 'pct'),
        '${asNum(s['new_gen_gc_count']) ?? 0} / ${asNum(s['old_gen_gc_count']) ?? 0}',
        fmt(rss == null ? null : rss / 1048576, 'mb'),
      ]);
    }
    if (rows.isEmpty && names.isNotEmpty) {
      stdout.writeln(
        'flutter_perf: scroll not measured${data['last_step'] == null ? '' : ' - it stopped at "${data['last_step']}"'} - see ${shell.logPath('flutter_perf_phone')}',
      );
    }
    if (asNum(data['memory_peak_bytes']) case final num peak
        when rows.isNotEmpty) {
      metrics['memory_peak_mb'] = peak / 1048576;
    }
    return rows;
  }

  void _worst(Map<String, num> metrics, String key, num value) {
    final num? was = metrics[key];
    if (was == null || value > was) metrics[key] = value;
  }

  bool get _asyncMain {
    final File entry = File(
      '${config.root}/${config.phoneEntry ?? config.entry}',
    );
    return entry.existsSync() &&
        RegExp(
          r'Future(<void>)?\s+main\s*\(|main\s*\([^)]*\)\s*async',
        ).hasMatch(entry.readAsStringSync());
  }

  bool get _hasIntegrationTest {
    final bool has = File(
      '${config.root}/pubspec.yaml',
    ).readAsStringSync().contains('integration_test:');
    if (!has)
      stdout.writeln(
        'flutter_perf: scroll needs integration_test in dev_dependencies - run flutter_perf init',
      );
    return has;
  }

  /// Writes [test] and a driver into the app, runs flutter drive in profile mode, deletes both,
  /// and returns what the test reported.
  Future<Map<String, Object?>> _drive(String test) async {
    const String name = 'flutter_perf_phone';
    final File testFile = File('${config.root}/integration_test/$name.dart');
    final File driverFile = File(
      '${config.root}/test_driver/${name}_driver.dart',
    );
    final File result = File('${config.root}/build/$name.json');
    final bool hadTestDir = Directory(
      '${config.root}/integration_test',
    ).existsSync();
    final bool hadDriverDir = Directory(
      '${config.root}/test_driver',
    ).existsSync();
    try {
      testFile
        ..createSync(recursive: true)
        ..writeAsStringSync(test);
      driverFile
        ..createSync(recursive: true)
        ..writeAsStringSync(driver.replaceAll('__NAME__', name));
      if (result.existsSync()) result.deleteSync();
      // A test that doesn't compile makes flutter drive start the last app built instead,
      // and then wait forever for a test that never runs. Catch it here.
      final ProcessResult analyzed = await shell.run('dart', <String>[
        'analyze',
        '--format=machine',
        testFile.path,
      ], log: '$name-analyze');
      final String? compileError = '${analyzed.stdout}\n${analyzed.stderr}'
          .split('\n')
          .where((String l) => l.startsWith('ERROR|'))
          .map((String l) => l.split('|').sublist(7).join('|'))
          .firstOrNull;
      if (compileError != null) {
        return <String, Object?>{
          'scroll_error':
              'the phone test flutter_perf wrote does not compile for this app ($compileError) - '
              'please report it at github.com/himesh-m/flutter_perf/issues',
        };
      }
      final ProcessResult drive = await shell.run(
        'flutter',
        <String>[
          'drive',
          '--profile',
          '--no-dds',
          // Without it, flutter drive uninstalls the app at the end - and the phone's copy of
          // the app, with its data (a signed-in test account), goes with it.
          '--keep-app-running',
          '-d',
          device.id,
          ..._flavorArgs,
          '--driver',
          driverFile.path,
          '--target',
          testFile.path,
        ],
        log: name,
        timeout: const Duration(minutes: 30),
        // Either line means the test will never report back: stop instead of waiting.
        stopOn: RegExp(
          'Could not build the precompiled application|Your debugging device seems wirelessly connected',
        ),
      );
      if (!result.existsSync() &&
          '${drive.stdout}'.contains('seems wirelessly connected')) {
        return <String, Object?>{
          'scroll_error':
              '${device.name.trim()} is on Wi-Fi, where iOS blocks the test from reporting back - plug it in by USB',
        };
      }
      if (!result.existsSync() &&
          '${drive.stdout}'.contains(
            'Could not build the precompiled application',
          )) {
        return <String, Object?>{
          'scroll_error':
              'the test app did not build for the phone - see ${shell.logPath(name)}',
        };
      }
      return readJson(result.path);
    } finally {
      for (final File f in <File>[testFile, driverFile]) {
        if (f.existsSync()) f.deleteSync();
      }
      if (!hadTestDir) _deleteIfEmpty('${config.root}/integration_test');
      if (!hadDriverDir) _deleteIfEmpty('${config.root}/test_driver');
    }
  }

  /// Flavor and entry for the startup build, and for `flutter_perf devtools`.
  List<String> get appArgs => _appArgs;

  List<String> get _appArgs => <String>[
    ..._flavorArgs,
    '-t',
    config.phoneEntry ?? config.entry,
  ];

  /// iOS flavor xcconfigs that pin FLUTTER_TARGET make flutter drive launch the app instead of
  /// the test, so on iOS those apps go through the plain Runner scheme - for startup too, so
  /// every step installs the same app.
  List<String> get _flavorArgs {
    final String? flavor = config.phoneFlavorOrDefault;
    if (flavor == null) return const <String>[];
    if (device.ios) {
      final Directory xc = Directory('${config.root}/ios/Flutter');
      final bool pinned =
          xc.existsSync() &&
          xc.listSync().whereType<File>().any(
            (File f) =>
                f.path.endsWith('.xcconfig') &&
                f.readAsStringSync().contains('FLUTTER_TARGET='),
          );
      if (pinned) return const <String>[];
    }
    return <String>['--flavor', flavor];
  }

  void _deleteIfEmpty(String path) {
    final Directory d = Directory(path);
    if (d.existsSync() && d.listSync().isEmpty) d.deleteSync();
  }
}

/// Widget classes declared in [config]'s lib/, with their files.
Map<String, String> appWidgetClasses(PerfConfig config) {
  final Map<String, String> found = <String, String>{};
  final Directory lib = Directory('${config.root}/lib');
  if (!lib.existsSync()) return found;
  final RegExp cls = RegExp(
    r'^class\s+(\w+)\b[^{]*\bextends\s+(\w+)',
    multiLine: true,
  );
  for (final File f
      in lib
          .listSync(recursive: true)
          .whereType<File>()
          .where((File f) => f.path.endsWith('.dart'))) {
    final String rel = f.path.substring(config.root.length + 1);
    if (config.excluded(rel)) continue;
    for (final RegExpMatch m in cls.allMatches(f.readAsStringSync())) {
      final String parent = m.group(2) ?? '';
      if (parent.contains('Widget') ||
          parent.startsWith('Render') ||
          parent.contains('Scroll') ||
          parent.contains('Builder')) {
        found[m.group(1) ?? ''] = '`$rel`';
      }
    }
  }
  return found;
}
