import 'dart:io';

import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/measure/builds.dart';
import 'package:flutter_perf/src/measure/code_scan.dart';
import 'package:flutter_perf/src/measure/device.dart';
import 'package:flutter_perf/src/measure/shell.dart';
import 'package:flutter_perf/src/measure/timings.dart';
import 'package:flutter_perf/src/report/benchmark.dart';
import 'package:flutter_perf/src/report/format.dart';
import 'package:flutter_perf/src/report/html.dart';
import 'package:flutter_perf/src/report/scorecard.dart';

/// What `flutter_perf report` measures and where it writes.
class ReportOptions {
  const ReportOptions({
    this.quick = false,
    this.deviceId,
    this.device = true,
    this.apk = true,
    this.ios = true,
    this.benchmark = true,
    this.baseline,
    this.label,
    this.history = true,
    this.open = true,
    this.out = 'build/flutter_perf',
    this.startupRuns = 5,
  });

  final bool quick;
  final String? deviceId;
  final bool device;
  final bool apk;
  final bool ios;
  final bool benchmark;

  /// A report.json path, `last` for this machine's previous run, `none`, or null for perf_baseline.json.
  final String? baseline;
  final String? label;
  final bool history;
  final bool open;
  final String out;
  final int startupRuns;
}

class ReportResult {
  const ReportResult(this.card, this.scan, this.outDir);

  final Scorecard card;
  final CodeScan scan;
  final String outDir;
}

const String historyDir = '.flutter_perf/history';
const String baselineFile = 'perf_baseline.json';

/// Measures the project, scores it, compares it with the baseline and writes the report.
Future<ReportResult> runReport(PerfConfig config, ReportOptions o) async {
  final String out = '${config.root}/${o.out}';
  final Directory outDir = Directory(out);
  if (outDir.existsSync()) outDir.deleteSync(recursive: true);
  outDir.createSync(recursive: true);
  final Shell shell = Shell(config.root, '$out/logs');
  final Map<String, num> metrics = <String, num>{};

  shell.step('scanning lib/ for lists and images');
  final CodeScan scan = CodeScan.run(config);
  metrics.addAll(scan.metrics);

  Device? device;
  List<Map<String, String>> bench = <Map<String, String>>[];
  if (!o.quick) {
    if (o.device) {
      device = await Device.find(shell, id: o.deviceId);
      // Over Wi-Fi, iOS blocks Flutter from reaching the app unless it has Local Network access,
      // and each phone step then hangs for minutes before failing.
      if (device != null &&
          device.ios &&
          device.wireless &&
          o.deviceId == null) {
        stdout.writeln(
          'flutter_perf: ${device.name.trim()} is connected over Wi-Fi - skipping startup and scroll. '
          'Plug it in by USB, or pass --device ${device.id} to try Wi-Fi anyway',
        );
        device = null;
      } else if (device == null && o.deviceId == null) {
        stdout.writeln(
          'flutter_perf: no phone plugged in - skipping startup and scroll (plug one in by USB)',
        );
      }
    }
    final Builds builds = Builds(config, shell);
    if (o.apk) {
      if (await builds.apkKb() case final int kb) metrics['apk_kb'] = kb;
    }
    if (o.ios) {
      if (await builds.iosAppKb() case final int kb) metrics['ios_app_kb'] = kb;
    }
    if (device != null) {
      final Timings timings = Timings(config, shell, device);
      if (await timings.startupMs(o.startupRuns) case final int ms)
        metrics['startup_ms'] = ms;
      metrics.addAll(await timings.scroll());
      if (o.benchmark) bench = benchmarkRows(await timings.benchmark());
    }
  }

  shell.step('scoring');
  final Map<String, Object?> baseline = readJson(
    _baselinePath(config, o.baseline),
  );
  final String host =
      (await shell.output('hostname', <String>['-s'])) ?? 'this machine';
  final Scorecard card = Scorecard.build(
    metrics: metrics,
    budgets: config.budgets,
    findings: scan.lines,
    benchmark: bench,
    baseline: baseline,
    label: o.label ?? '$host${device == null ? '' : ' + ${device.name}'}',
    commit:
        (await shell.output('git', <String>['rev-parse', '--short', 'HEAD'])) ??
        '-',
    branch:
        (await shell.output('git', <String>[
          'rev-parse',
          '--abbrev-ref',
          'HEAD',
        ])) ??
        '-',
  );

  writeJson('$out/report.json', card.json);
  File('$out/report.md').writeAsStringSync(card.markdown);
  File(
    '$out/findings.txt',
  ).writeAsStringSync(scan.lines.map((String l) => '$l\n').join());
  if (o.history) {
    final Directory h = Directory('${config.root}/$historyDir')
      ..createSync(recursive: true);
    final String stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(RegExp(r'[:.]'), '-')
        .substring(0, 19);
    writeJson('${h.path}/$stamp-${card.json['commit']}.json', card.json);
  }
  File('$out/report.html').writeAsStringSync(
    renderHtml(card.json, readHistory('${config.root}/$historyDir')),
  );

  stdout
    ..writeln()
    ..write(card.markdown);
  if (scan.autoCount > 0) {
    stdout.writeln(
      '\nflutter_perf: ${scan.autoCount} of these can be fixed automatically - run flutter_perf fix',
    );
  }
  stdout.writeln('flutter_perf: report at ${o.out}/report.html');
  if (o.open && stdout.hasTerminal) await _open('$out/report.html');
  return ReportResult(card, scan, out);
}

String? _baselinePath(PerfConfig config, String? choice) {
  if (choice == 'none') return null;
  if (choice == 'last') {
    final Directory h = Directory('${config.root}/$historyDir');
    final List<String> runs = h.existsSync()
        ? (h.listSync().whereType<File>().map((File f) => f.path).toList()
            ..sort())
        : <String>[];
    return runs.isEmpty ? '${config.root}/$baselineFile' : runs.last;
  }
  return choice ?? '${config.root}/$baselineFile';
}

Future<void> _open(String path) async {
  final String? opener = Platform.isMacOS
      ? 'open'
      : (Platform.isLinux ? 'xdg-open' : null);
  if (opener != null) await Process.run(opener, <String>[path]);
}
