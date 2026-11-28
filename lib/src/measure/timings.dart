import 'dart:io';

import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/measure/device.dart';
import 'package:flutter_perf/src/measure/shell.dart';
import 'package:flutter_perf/src/report/benchmark.dart';
import 'package:flutter_perf/src/report/format.dart';
import 'package:flutter_perf/src/templates/phone_test.dart';

/// What a phone run measured.
class PhoneResult {
  PhoneResult(this.metrics, this.screens, this.benchmark);

  final Map<String, num> metrics;

  /// One row per scrolled screen: name, p90 build, p90 raster, janky frames, memory.
  final List<List<String>> screens;
  final List<Map<String, String>> benchmark;
}

/// Profile-mode timings on a real phone. The app is built once for startup and launched from
/// that build each time; scroll, memory and the benchmark share one test build. Both use the
/// same flavor, so the phone gets one app, not one per step.
class Timings {
  Timings(this.config, this.shell, this.device);

  final PerfConfig config;
  final Shell shell;
  final Device device;

  Future<PhoneResult> run({
    required int startupRuns,
    required bool benchmark,
  }) async {
    final Map<String, num> metrics = <String, num>{};
    if (await startupMs(startupRuns) case final int ms)
      metrics['startup_ms'] = ms;
    if (!_hasIntegrationTest) {
      return PhoneResult(metrics, <List<String>>[], <Map<String, String>>[]);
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
    return PhoneResult(
      metrics,
      screens,
      benchmark ? benchmarkRows(data) : <Map<String, String>>[],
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
    }
    times.sort();
    return times[times.length ~/ 2];
  }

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
      rows.add(<String>[
        names[i],
        fmt(build, 'ms'),
        fmt(raster, 'ms'),
        fmt(jank, 'pct'),
        fmt(rss == null ? null : rss / 1048576, 'mb'),
      ]);
    }
    if (rows.isEmpty && names.isNotEmpty) {
      stdout.writeln(
        'flutter_perf: scroll not measured - see ${shell.logPath('flutter_perf_phone')}',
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
      await shell.run('flutter', <String>[
        'drive',
        '--profile',
        '--no-dds',
        '-d',
        device.id,
        ..._flavorArgs,
        '--driver',
        driverFile.path,
        '--target',
        testFile.path,
      ], log: name);
      return readJson(result.path);
    } finally {
      for (final File f in <File>[testFile, driverFile]) {
        if (f.existsSync()) f.deleteSync();
      }
      if (!hadTestDir) _deleteIfEmpty('${config.root}/integration_test');
      if (!hadDriverDir) _deleteIfEmpty('${config.root}/test_driver');
    }
  }

  /// Flavor and entry for the startup build.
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
