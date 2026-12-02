import 'dart:async';
import 'dart:io';

import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/measure/shell.dart';

const String missingConstRule = 'missing_const';

/// The analyzer's own const lints; `dart fix` knows how to fix every one of them.
const List<String> constLints = <String>[
  'prefer_const_constructors',
  'prefer_const_constructors_in_immutables',
  'prefer_const_literals_to_create_immutables',
  'prefer_const_declarations',
];

/// Places under lib/ where `const` is allowed but missing.
class ConstScan {
  ConstScan(this.lines);

  /// `path:line: [missing_const] message`, like the other code findings.
  final List<String> lines;

  Set<String> get files =>
      lines.map((String l) => l.substring(0, l.indexOf(':'))).toSet();

  static Future<ConstScan> run(
    PerfConfig config,
    Shell shell,
  ) => withConstLints(config.root, () async {
    final ProcessResult r = await shell.run('dart', <String>[
      'analyze',
      '--format=machine',
      'lib',
    ], log: 'const-scan');
    final List<String> lines = <String>[];
    for (final String l in '${r.stdout}\n${r.stderr}'.split('\n')) {
      final List<String> f = l.split('|');
      if (f.length < 8 || !constLints.contains(f[2].toLowerCase())) continue;
      final String path = f[3].startsWith(config.root)
          ? f[3].substring(config.root.length + 1)
          : f[3];
      if (!config.inScope(path)) continue;
      lines.add('$path:${f[4]}: [$missingConstRule] ${f.sublist(7).join('|')}');
    }
    return ConstScan(lines);
  });

  /// Adds every missing const under lib/ with `dart fix`. Returns whether it ran.
  static Future<bool> fix(PerfConfig config, Shell shell) =>
      withConstLints(config.root, () async {
        final ProcessResult r = await shell.run('dart', <String>[
          'fix',
          '--apply',
          for (final String c in constLints) '--code=$c',
          'lib',
        ], log: 'const-fix');
        return r.exitCode == 0;
      });
}

const String _backup = '.flutter_perf_analysis_options.yaml';

/// Runs [body] with the const lints switched on. The project's analysis_options.yaml is moved
/// aside, included from a temporary one, and always put back - on errors and Ctrl-C too.
Future<T> withConstLints<T>(String root, Future<T> Function() body) async {
  final File options = File('$root/analysis_options.yaml');
  final File backup = File('$root/$_backup');
  restoreAnalysisOptions(root);
  final bool had = options.existsSync();
  if (had) options.renameSync(backup.path);
  options.writeAsStringSync('''
# Written by flutter_perf for a few seconds; your own file is $_backup and comes back right after.
${had ? 'include: $_backup\n' : ''}linter:
  rules:
${constLints.map((String l) => '    $l: true').join('\n')}
''');
  final StreamSubscription<ProcessSignal> sigint = ProcessSignal.sigint
      .watch()
      .listen((ProcessSignal _) {
        restoreAnalysisOptions(root);
        exit(130);
      });
  try {
    return await body();
  } finally {
    await sigint.cancel();
    restoreAnalysisOptions(root);
  }
}

/// Puts the project's analysis_options.yaml back if a run left it aside.
void restoreAnalysisOptions(String root) {
  final File backup = File('$root/$_backup');
  if (!backup.existsSync()) return;
  final File options = File('$root/analysis_options.yaml');
  if (options.existsSync()) options.deleteSync();
  backup.renameSync(options.path);
}
