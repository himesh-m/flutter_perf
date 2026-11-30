import 'dart:io';

import 'package:flutter_perf/src/commands/report.dart';
import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/report/format.dart';

/// Sets size, startup and memory budgets in perf.yaml from the last report: sizes +5%,
/// startup and first screen +30% (phones vary run to run), memory +15%. Returns an exit code.
int runBudgets(PerfConfig config, String out) {
  final Map<String, Object?> metrics = asMap(
    readJson('${config.root}/$out/report.json')['metrics'],
  );
  if (metrics.isEmpty) {
    stderr.writeln(
      'flutter_perf: no report yet - run flutter_perf report first',
    );
    return 1;
  }
  final Map<String, String> set = <String, String>{
    if (asNum(metrics['apk_kb']) case final num kb) 'apk_mb': _mb(kb),
    if (asNum(metrics['ios_app_kb']) case final num kb) 'ios_app_mb': _mb(kb),
    if (asNum(metrics['startup_ms']) case final num ms)
      'startup_ms': '${(ms * 1.3 / 10).ceil() * 10}',
    if (asNum(metrics['first_screen_ms']) case final num ms)
      'first_screen_ms': '${(ms * 1.3 / 10).ceil() * 10}',
    if (asNum(metrics['memory_peak_mb']) case final num mb)
      'memory_peak_mb': '${(mb * 1.15).ceil()}',
  };
  if (set.isEmpty) {
    stderr.writeln(
      'flutter_perf: the last report has no sizes, startup or memory - run a full flutter_perf report',
    );
    return 1;
  }
  final File file = File('${config.root}/${PerfConfig.fileName}');
  String yaml = file.existsSync() ? file.readAsStringSync() : 'budgets:\n';
  set.forEach((String key, String value) {
    final RegExp line = RegExp('^(\\s*)#?\\s*$key:.*\$', multiLine: true);
    final RegExpMatch? m = line.firstMatch(yaml);
    yaml = m != null
        ? yaml.replaceRange(m.start, m.end, '  $key: $value')
        : yaml.replaceFirst('budgets:\n', 'budgets:\n  $key: $value\n');
    stdout.writeln('flutter_perf: budget $key = $value');
  });
  file.writeAsStringSync(yaml);
  return 0;
}

/// Saves the last report as perf_baseline.json, the run every later report compares with.
int runBaseline(PerfConfig config, String out) {
  final File report = File('${config.root}/$out/report.json');
  if (!report.existsSync()) {
    stderr.writeln(
      'flutter_perf: no report yet - run flutter_perf report first',
    );
    return 1;
  }
  report.copySync('${config.root}/$baselineFile');
  stdout.writeln(
    'flutter_perf: saved $baselineFile - commit it so everyone compares with the same run',
  );
  return 0;
}

// KB to MB with 5% headroom, rounded up to 0.1 MB.
String _mb(num kb) => '${(kb * 1.05 / 1024 * 10).ceil() / 10}';
