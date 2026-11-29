import 'dart:io';

import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/measure/asset_scan.dart';
import 'package:flutter_perf/src/measure/builds.dart';
import 'package:flutter_perf/src/measure/code_scan.dart';
import 'package:flutter_perf/src/measure/const_scan.dart';
import 'package:flutter_perf/src/measure/device.dart';
import 'package:flutter_perf/src/measure/shell.dart';
import 'package:flutter_perf/src/measure/size_breakdown.dart';
import 'package:flutter_perf/src/measure/timings.dart';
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
    this.breakdown = true,
    this.trace = true,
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

  /// Break the APK down by package (an extra build).
  final bool breakdown;

  /// A second, tracked scroll per screen for widget costs and timelines.
  final bool trace;

  /// A report.json path, `last` for this machine's previous run, `none`, or null for perf_baseline.json.
  final String? baseline;
  final String? label;
  final bool history;
  final bool open;
  final String out;
  final int startupRuns;
}

class ReportResult {
  const ReportResult(
    this.card,
    this.scan,
    this.consts,
    this.assets,
    this.outDir,
  );

  final Scorecard card;
  final CodeScan scan;
  final ConstScan consts;
  final AssetScan assets;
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
  shell.step('looking for widgets that could be const');
  final ConstScan consts = await ConstScan.run(config, shell);
  metrics['missing_const'] = consts.lines.length;
  final AssetScan assets = AssetScan.run(config);
  final List<ReportSection> sections = <ReportSection>[];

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
      if (o.breakdown) {
        final List<SizePart> parts = await apkBreakdown(config, shell);
        if (parts.isNotEmpty) {
          sections.add(
            ReportSection(
              'Biggest parts of the Android APK',
              const <String>['Part', 'Kind', 'Size'],
              <List<String>>[
                for (final SizePart p in parts.take(12))
                  <String>[p.name, p.kind, fmt(p.bytes, 'bytes')],
              ],
              note:
                  'arm64 release build, without obfuscation (analyze-size needs that), so a little bigger than the size above.',
            ),
          );
        }
      }
    }
    if (o.ios) {
      if (await builds.iosAppKb() case final int kb) metrics['ios_app_kb'] = kb;
    }
    if (device != null) {
      final PhoneResult phone = await Timings(
        config,
        shell,
        device,
        out: out,
      ).run(startupRuns: o.startupRuns, benchmark: o.benchmark, trace: o.trace);
      metrics.addAll(phone.metrics);
      bench = phone.benchmark;
      if (phone.screens.isNotEmpty) {
        sections.add(
          ReportSection(
            'Scroll by screen',
            const <String>[
              'Screen',
              'p90 build',
              'p90 raster',
              'Worst frame',
              'Janky frames',
              'GCs (new / old)',
              'Memory after',
            ],
            phone.screens,
            note: phone.screens.length > 1
                ? 'The scroll scores above use the worst screen. Many old-generation GCs while scrolling mean objects are being kept around.'
                : 'Many old-generation GCs while scrolling mean objects are being kept around.',
          ),
        );
      }
      sections.addAll(phone.sections);
    }
  }

  if (assets.unused.isNotEmpty) {
    sections.add(
      ReportSection(
        'Assets nothing refers to',
        const <String>['Asset', 'Size'],
        <List<String>>[
          for (final UnusedAsset a in assets.unused)
            <String>['`${a.path}`', fmt(a.bytes, 'bytes')],
        ],
        note:
            'Not found in Dart code, generated Assets names, pubspec.yaml or other config, or native files. '
            '`flutter_perf clean-assets` asks before deleting each one and puts everything back if the app breaks.',
      ),
    );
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
    findings: <String>[...scan.lines, ...consts.lines.take(20)],
    benchmark: bench,
    sections: sections,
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
  File('$out/findings.txt').writeAsStringSync(
    <String>[...scan.lines, ...consts.lines].map((String l) => '$l\n').join(),
  );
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
  final int auto = scan.autoCount + consts.lines.length;
  if (auto > 0) {
    stdout.writeln(
      '\nflutter_perf: $auto of these can be fixed automatically - run flutter_perf fix',
    );
  }
  stdout.writeln('flutter_perf: report at ${o.out}/report.html');
  if (o.open && stdout.hasTerminal) await _open('$out/report.html');
  return ReportResult(card, scan, consts, assets, out);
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
