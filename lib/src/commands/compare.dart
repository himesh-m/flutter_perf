import 'dart:io';

import 'package:flutter_perf/src/commands/report.dart';
import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/measure/shell.dart';

/// Measures [ref] in a temporary checkout, then this checkout against it. Returns an exit code.
Future<int> runCompare(PerfConfig config, String ref, ReportOptions o) async {
  final Shell shell = Shell(config.root, '${config.root}/${o.out}-compare');
  if (await shell.output('git', <String>[
        'rev-parse',
        '--verify',
        '--quiet',
        '$ref^{commit}',
      ]) ==
      null) {
    stderr.writeln('flutter_perf: unknown ref $ref');
    return 2;
  }
  final String other =
      '${Directory.systemTemp.createTempSync('flutter_perf_').path}/base';
  shell.step('checking out $ref into $other');
  if ((await shell.run('git', <String>[
        'worktree',
        'add',
        '--detach',
        '--quiet',
        other,
        ref,
      ], log: 'worktree')).exitCode !=
      0) {
    stderr.writeln(
      'flutter_perf: could not check out $ref - see ${shell.logPath('worktree')}',
    );
    return 1;
  }
  try {
    // perf.yaml (if the ref predates it) and the gitignored .env files the app needs to start.
    for (final FileSystemEntity e in Directory(config.root).listSync()) {
      final String name = e.uri.pathSegments
          .where((String s) => s.isNotEmpty)
          .last;
      final bool wanted =
          name == PerfConfig.fileName || name.startsWith('.env');
      if (e is File && wanted && !File('$other/$name').existsSync())
        e.copySync('$other/$name');
    }
    final Shell there = Shell(other, '${config.root}/${o.out}-compare');
    shell.step('preparing $ref (pub get and code generation)');
    await there.run('flutter', <String>['pub', 'get'], log: 'base-pub-get');
    final String pubspec = File('$other/pubspec.yaml').readAsStringSync();
    if (pubspec.contains('intl_utils:')) {
      await there.run('dart', <String>[
        'run',
        'intl_utils:generate',
      ], log: 'base-intl');
    }
    if (pubspec.contains('build_runner:')) {
      await there.run('dart', <String>[
        'run',
        'build_runner',
        'build',
        '--delete-conflicting-outputs',
      ], log: 'base-codegen');
    }
    if (Platform.isMacOS &&
        File('$other/ios/Podfile').existsSync() &&
        o.ios &&
        !o.quick) {
      await Shell(
        '$other/ios',
        '${config.root}/${o.out}-compare',
      ).run('pod', <String>['install'], log: 'base-pods');
    }

    stdout.writeln('\n== Measuring $ref');
    final ReportResult base = await runReport(
      PerfConfig.load(other),
      ReportOptions(
        quick: o.quick,
        deviceId: o.deviceId,
        device: o.device,
        apk: o.apk,
        ios: o.ios,
        benchmark: false,
        baseline: 'none',
        label: ref,
        history: false,
        open: false,
        out: o.out,
      ),
    );
    final String saved = '${config.root}/${o.out}-before.json';
    File('${base.outDir}/report.json').copySync(saved);

    stdout.writeln('\n== Measuring this checkout against $ref');
    await runReport(
      config,
      ReportOptions(
        quick: o.quick,
        deviceId: o.deviceId,
        device: o.device,
        apk: o.apk,
        ios: o.ios,
        benchmark: o.benchmark,
        baseline: saved,
        label: o.label,
        history: o.history,
        open: o.open,
        out: o.out,
      ),
    );
    return 0;
  } finally {
    await shell.run('git', <String>['worktree', 'remove', '--force', other]);
  }
}
