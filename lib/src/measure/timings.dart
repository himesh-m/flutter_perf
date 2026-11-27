import 'dart:io';

import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/measure/device.dart';
import 'package:flutter_perf/src/measure/shell.dart';
import 'package:flutter_perf/src/report/format.dart';
import 'package:flutter_perf/src/templates/benchmark_test.dart';
import 'package:flutter_perf/src/templates/scroll_test.dart';

/// Profile-mode timings on a real phone: cold start, scrolling, and the fix benchmark.
class Timings {
  Timings(this.config, this.shell, this.device);

  final PerfConfig config;
  final Shell shell;
  final Device device;

  /// Median time to first frame over [runs] cold starts.
  Future<int?> startupMs(int runs) async {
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
        ...config.phoneTargetArgs,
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

  /// p90 build/raster times and janky-frame share while flinging the app's main list.
  Future<Map<String, num>> scroll() async {
    if (!_hasIntegrationTest) return <String, num>{};
    shell.step('profiling a scroll on ${device.name}');
    final String taps = config.scrollTaps
        .map((String t) => "'${t.replaceAll("'", r"\'")}'")
        .join(', ');
    final Map<String, Object?> data = await _drive(
      'flutter_perf_scroll',
      scrollTest
          .replaceAll('__ENTRY__', config.entryImport)
          .replaceAll('__TAPS__', taps),
    );
    if (data['error'] case final Object error) {
      stdout.writeln('flutter_perf: scroll not measured - $error');
      return <String, num>{};
    }
    final Map<String, Object?> s = asMap(data['scroll']);
    final num frames = asNum(s['frame_count']) ?? 0;
    if (frames == 0) {
      stdout.writeln(
        'flutter_perf: scroll not measured - see ${shell.logPath('flutter_perf_scroll')}',
      );
      return <String, num>{};
    }
    final num missed =
        (asNum(s['missed_frame_build_budget_count']) ?? 0) +
        (asNum(s['missed_frame_rasterizer_budget_count']) ?? 0);
    return <String, num>{
      if (asNum(s['90th_percentile_frame_build_time_millis']) case final num v)
        'scroll_p90_build_ms': v,
      if (asNum(s['90th_percentile_frame_rasterizer_time_millis'])
          case final num v)
        'scroll_p90_raster_ms': v,
      'jank_pct': missed / frames * 100,
    };
  }

  /// The raw benchmark result: a 1,000-row list and a large photo, without and with each fix.
  Future<Map<String, Object?>> benchmark() async {
    if (!_hasIntegrationTest) return <String, Object?>{};
    shell.step('running the fix benchmark on ${device.name}');
    return _drive('flutter_perf_benchmark', benchmarkTest);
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
  Future<Map<String, Object?>> _drive(String name, String test) async {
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
        ..._driveFlavor,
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

  /// iOS flavor xcconfigs that pin FLUTTER_TARGET make flutter drive launch the app instead of
  /// the test, so on iOS those apps are driven through the plain Runner scheme.
  List<String> get _driveFlavor {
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
