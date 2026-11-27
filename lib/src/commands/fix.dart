import 'dart:io';

import 'package:flutter_perf/src/commands/report.dart';
import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/fix/fix.dart';
import 'package:flutter_perf/src/fix/fixer.dart';
import 'package:flutter_perf/src/measure/shell.dart';
import 'package:flutter_perf/src/report/format.dart';
import 'package:flutter_perf/src/report/scorecard.dart';

/// Measure → plan → (yes) → apply → analyze + tests (or roll back) → measure again.
/// Returns the process exit code.
Future<int> runFix(
  PerfConfig config,
  ReportOptions measure, {
  bool yes = false,
  bool force = false,
  bool tests = true,
}) async {
  stdout.writeln('== 1/5 Measuring the current state');
  final ReportResult before = await runReport(
    config,
    ReportOptions(
      quick: measure.quick,
      deviceId: measure.deviceId,
      device: measure.device,
      apk: measure.apk,
      ios: measure.ios,
      benchmark: false,
      baseline: measure.baseline,
      open: false,
      out: '${measure.out}-before',
    ),
  );

  stdout.writeln('\n== 2/5 Plan');
  final Map<String, List<PerfItem>> items = before.scan.items;
  for (final MapEntry<String, List<PerfItem>> e in items.entries) {
    for (final PerfItem i in e.value) {
      stdout.writeln(
        i.auto
            ? 'AUTO    ${e.key}:${i.line}  ${i.fix}'
            : 'MANUAL  ${e.key}:${i.line}  [${i.rule}] ${i.reason}',
      );
    }
  }
  final Map<String, Object?> scores = asMap(before.card.json['scores']);
  final Map<String, Object?> metrics = asMap(before.card.json['metrics']);
  for (final Aspect a in aspects.where(
    (Aspect a) => !a.id.startsWith('eager') && !a.id.startsWith('full'),
  )) {
    if ((asNum(scores[a.id]) ?? 100) < 100) {
      stdout.writeln(
        'MANUAL  ${a.label} is ${fmt(asNum(metrics[a.id]), a.unit)}, '
        'budget ${fmt(a.budget(config.budgets), a.unit)}. ${a.hint}',
      );
    }
  }
  final List<String> files = <String>[
    for (final MapEntry<String, List<PerfItem>> e in items.entries)
      if (e.value.any((PerfItem i) => i.auto)) e.key,
  ];
  if (files.isEmpty) {
    stdout.writeln(
      items.isEmpty
          ? 'Nothing to fix in the code.'
          : 'Nothing can be fixed automatically - the MANUAL items are yours.',
    );
    return 0;
  }

  final Shell shell = Shell(config.root, '${config.root}/${measure.out}-fix');
  if (!force) {
    for (final String f in files) {
      final String? status = await shell.output('git', <String>[
        'status',
        '--porcelain',
        '--',
        f,
      ]);
      if (status != null && status.isNotEmpty) {
        stderr.writeln(
          'flutter_perf: $f has uncommitted changes - commit or stash them first, or pass --force',
        );
        return 1;
      }
    }
  }
  final int count = before.scan.autoCount;
  if (!yes) {
    if (!stdin.hasTerminal) {
      stderr.writeln(
        'flutter_perf: pass --yes to apply fixes without a terminal',
      );
      return 1;
    }
    stdout.write(
      '\nApply $count automatic fix(es) to ${files.length} file(s)? [y/N] ',
    );
    if (!<String>[
      'y',
      'yes',
    ].contains(stdin.readLineSync()?.trim().toLowerCase())) {
      stdout.writeln('Nothing changed.');
      return 0;
    }
  }

  // Tests already failing before the fix can't tell us anything about it.
  final bool testDir = Directory('${config.root}/test').existsSync();
  bool checkTests = tests && testDir;
  if (checkTests) {
    shell.step('running the tests before changing anything');
    if ((await shell.run('flutter', <String>[
          'test',
        ], log: 'tests-before')).exitCode !=
        0) {
      stdout.writeln(
        'flutter_perf: tests already fail before the fix - they won\'t be used as a check',
      );
      checkTests = false;
    }
  }

  // Errors already in these files (say, missing generated code) are not the fix's fault.
  final int errorsBefore = await _errors(shell, files, 'analyze-before');

  stdout.writeln('\n== 3/5 Applying');
  final PerfFixer fixer = PerfFixer(config.imageWidget, config.typesRequired);
  final Map<String, String> originals = <String, String>{};
  for (final String f in files) {
    final File file = File('${config.root}/$f');
    originals[f] = file.readAsStringSync();
    file.writeAsStringSync(fixer.apply(originals[f] ?? ''));
    stdout.writeln('changed $f');
  }

  stdout.writeln(
    '\n== 4/5 Checking the app still analyzes${checkTests ? ' and passes its tests' : ''}',
  );
  String? failed;
  final int errorsAfter = await _errors(shell, files, 'analyze');
  if (errorsAfter > errorsBefore) {
    failed =
        'analyze found ${errorsAfter - errorsBefore} new error(s) (${shell.logPath('analyze')})';
  } else if (checkTests &&
      (await shell.run('flutter', <String>['test'], log: 'tests')).exitCode !=
          0) {
    failed = 'tests failed (${shell.logPath('tests')})';
  }
  if (failed != null) {
    originals.forEach(
      (String f, String text) =>
          File('${config.root}/$f').writeAsStringSync(text),
    );
    stderr.writeln('flutter_perf: $failed - every file is back as it was');
    return 1;
  }
  stdout.writeln(
    checkTests ? 'no new analyze errors, tests pass' : 'no new analyze errors',
  );

  stdout.writeln('\n== 5/5 Measuring again');
  await runReport(
    config,
    ReportOptions(
      quick: measure.quick,
      deviceId: measure.deviceId,
      device: measure.device,
      apk: measure.apk,
      ios: measure.ios,
      benchmark: false,
      baseline: '${before.outDir}/report.json',
      open: measure.open,
      out: measure.out,
    ),
  );
  stdout.writeln(
    '\nChanged: ${files.join(', ')}. Review with git diff, then commit.',
  );
  return 0;
}

/// How many analyzer errors [files] have.
Future<int> _errors(Shell shell, List<String> files, String log) async {
  final ProcessResult r = await shell.run('dart', <String>[
    'analyze',
    '--format=machine',
    ...files,
  ], log: log);
  return '${r.stdout}\n${r.stderr}'
      .split('\n')
      .where((String l) => l.startsWith('ERROR|'))
      .length;
}
