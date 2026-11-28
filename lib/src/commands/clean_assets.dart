import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/measure/asset_scan.dart';
import 'package:flutter_perf/src/measure/shell.dart';
import 'package:flutter_perf/src/report/format.dart';

/// Lists unused assets and deletes only the ones the user says yes to, then checks the app
/// still analyzes, builds its asset bundle and passes its tests - or puts everything back.
/// With [yes], only the paths in [only] are deleted: nothing goes without being named.
Future<int> runCleanAssets(
  PerfConfig config, {
  bool yes = false,
  List<String> only = const <String>[],
  bool force = false,
  bool tests = true,
}) async {
  final AssetScan scan = AssetScan.run(config);
  if (scan.manifestRead) {
    stdout.writeln(
      'flutter_perf: the app reads AssetManifest, so it can load any asset by name - nothing is safe to remove automatically',
    );
    return 0;
  }
  for (final String f in scan.keptFolders) {
    stdout.writeln(
      'flutter_perf: kept all of $f - code builds paths into it at runtime',
    );
  }
  if (scan.unused.isEmpty) {
    stdout.writeln('flutter_perf: no unused assets');
    return 0;
  }
  stdout.writeln(
    '\nUnused assets (${fmt(scan.bytes, 'bytes')}). Nothing refers to them in Dart code, generated '
    'Assets names, pubspec.yaml or other config, or Android/iOS/web/desktop files:',
  );
  for (final UnusedAsset a in scan.unused) {
    stdout.writeln('  ${fmt(a.bytes, 'bytes').padLeft(8)}  ${a.path}');
  }

  final List<UnusedAsset> chosen = <UnusedAsset>[];
  if (yes) {
    if (only.isEmpty) {
      stderr.writeln(
        'flutter_perf: --yes needs --only <path,...> naming each asset to delete',
      );
      return 1;
    }
    for (final String p in only) {
      final UnusedAsset? a = scan.unused
          .where((UnusedAsset a) => a.path == p)
          .firstOrNull;
      if (a == null) {
        stderr.writeln(
          'flutter_perf: $p is not in the unused list - not deleting it',
        );
        return 1;
      }
      chosen.add(a);
    }
  } else {
    if (!stdin.hasTerminal) {
      stderr.writeln(
        'flutter_perf: run in a terminal to choose, or pass --yes --only <path,...>',
      );
      return 1;
    }
    stdout.writeln(
      '\nFor each: y = delete, n = keep (default), a = delete this and the rest, q = stop',
    );
    bool all = false;
    for (final UnusedAsset a in scan.unused) {
      if (all) {
        chosen.add(a);
        continue;
      }
      stdout.write('Delete ${a.path} (${fmt(a.bytes, 'bytes')})? [y/N/a/q] ');
      final String answer = stdin.readLineSync()?.trim().toLowerCase() ?? '';
      if (answer == 'q') break;
      if (answer == 'a') all = true;
      if (answer == 'y' || answer == 'a') chosen.add(a);
    }
  }
  if (chosen.isEmpty) {
    stdout.writeln('Nothing deleted.');
    return 0;
  }

  final Shell shell = Shell(
    config.root,
    '${config.root}/build/flutter_perf-assets',
  );
  if (!force) {
    for (final String f in <String>[
      'pubspec.yaml',
      ...chosen.map((UnusedAsset a) => a.path),
    ]) {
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

  final bool testDir = Directory('${config.root}/test').existsSync();
  bool checkTests = tests && testDir;
  if (checkTests) {
    shell.step('running the tests before deleting anything');
    if ((await shell.run('flutter', <String>[
          'test',
        ], log: 'tests-before')).exitCode !=
        0) {
      stdout.writeln(
        'flutter_perf: tests already fail - they won\'t be used as a check',
      );
      checkTests = false;
    }
  }
  final int errorsBefore = await _errors(shell, 'analyze-before');

  final File pubspec = File('${config.root}/pubspec.yaml');
  final String specBefore = pubspec.readAsStringSync();
  final Map<String, Uint8List> saved = <String, Uint8List>{
    for (final UnusedAsset a in chosen)
      a.path: File('${config.root}/${a.path}').readAsBytesSync(),
  };
  for (final UnusedAsset a in chosen) {
    File('${config.root}/${a.path}').deleteSync();
    stdout.writeln('deleted ${a.path}');
  }
  final List<String> emptied = <String>[];
  pubspec.writeAsStringSync(
    unlistAssets(config.root, specBefore, chosen, emptied),
  );

  shell.step(
    'checking the app still analyzes${checkTests ? ', bundles its assets and passes its tests' : ''}',
  );
  await shell.run('flutter', <String>['pub', 'get'], log: 'pub-get');
  // flutter_gen output that names a deleted asset has to be regenerated. build_runner rebuilds
  // every generator, so other committed files it rewrites are put back right after.
  final Map<String, String> gen = <String, String>{
    for (final File f in _dartFiles(config.root))
      if (f.path.endsWith('.gen.dart') &&
          chosen.any((UnusedAsset a) => f.readAsStringSync().contains(a.path)))
        f.path.substring(config.root.length + 1): f.readAsStringSync(),
  };
  if (gen.isNotEmpty) {
    final Set<String> dirty = await _changed(shell);
    await shell.run('dart', <String>[
      'run',
      'build_runner',
      'build',
      '--delete-conflicting-outputs',
    ], log: 'build-runner');
    for (final String f in await _changed(shell)) {
      if (!dirty.contains(f) &&
          !gen.containsKey(f) &&
          !f.startsWith('pubspec')) {
        await shell.run('git', <String>['checkout', '--', f]);
      }
    }
  }
  String? failed;
  final int errorsAfter = await _errors(shell, 'analyze');
  if (errorsAfter > errorsBefore) {
    failed =
        'analyze found ${errorsAfter - errorsBefore} new error(s) (${shell.logPath('analyze')})';
  } else if (checkTests &&
      (await shell.run('flutter', <String>['test'], log: 'tests')).exitCode !=
          0) {
    failed = 'tests failed (${shell.logPath('tests')})';
  }
  if (failed != null) {
    saved.forEach((String path, Uint8List bytes) {
      File('${config.root}/$path')
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);
    });
    pubspec.writeAsStringSync(specBefore);
    gen.forEach(
      (String f, String text) =>
          File('${config.root}/$f').writeAsStringSync(text),
    );
    await shell.run('flutter', <String>['pub', 'get'], log: 'pub-get-restore');
    stderr.writeln(
      'flutter_perf: $failed - every asset and pubspec.yaml are back as they were',
    );
    return 1;
  }
  final int bytes = chosen.fold<int>(0, (int s, UnusedAsset a) => s + a.bytes);
  stdout.writeln(
    '\nRemoved ${chosen.length} asset(s), ${fmt(bytes, 'bytes')}'
    '${emptied.isEmpty ? '' : ', and the now-empty ${emptied.join(', ')} from pubspec.yaml'}. '
    '${checkTests ? 'Analyze and tests pass' : 'No new analyze errors'}. Review with git status, then commit.',
  );
  return 0;
}

/// [spec] without entries for the deleted files, and without folder entries left empty.
String unlistAssets(
  String root,
  String spec,
  List<UnusedAsset> deleted,
  List<String> emptied,
) {
  final Set<String> alone = <String>{
    for (final UnusedAsset a in deleted)
      if (a.listedAlone) a.path,
  };
  final Set<String> folders = <String>{
    for (final UnusedAsset a in deleted)
      if (!a.listedAlone) a.path.substring(0, a.path.lastIndexOf('/') + 1),
  };
  for (final String f in folders) {
    final Directory d = Directory('$root/$f');
    final bool empty =
        !d.existsSync() ||
        d.listSync().every(
          (FileSystemEntity e) => e.uri.pathSegments
              .where((String s) => s.isNotEmpty)
              .last
              .startsWith('.'),
        );
    if (empty) {
      emptied.add(f);
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
  }
  bool listed(String line, String path) => RegExp(
    '^\\s*-\\s*(path:\\s*)?[\'"]?${RegExp.escape(path)}/?[\'"]?\\s*(#.*)?\$',
  ).hasMatch(line);
  final List<String> lines = spec.split('\n');
  final List<String> kept = <String>[
    for (final String l in lines)
      if (!alone.any((String p) => listed(l, p)) &&
          !emptied.any((String f) => listed(l, f.substring(0, f.length - 1))))
        l,
  ];
  // An `assets:` with nothing under it left is dropped too.
  for (int i = 0; i < kept.length; i++) {
    if (!RegExp(r'^\s+assets:\s*$').hasMatch(kept[i])) continue;
    final String? next = kept
        .skip(i + 1)
        .where((String l) => l.trim().isNotEmpty && !l.trim().startsWith('#'))
        .firstOrNull;
    if (next == null || !RegExp(r'^\s+-').hasMatch(next)) kept.removeAt(i);
    break;
  }
  return kept.join('\n');
}

Future<int> _errors(Shell shell, String log) async {
  final ProcessResult r = await shell.run('dart', <String>[
    'analyze',
    '--format=machine',
  ], log: log);
  return '${r.stdout}\n${r.stderr}'
      .split('\n')
      .where((String l) => l.startsWith('ERROR|'))
      .length;
}

List<File> _dartFiles(String root) {
  final Directory lib = Directory('$root/lib');
  if (!lib.existsSync()) return <File>[];
  return lib
      .listSync(recursive: true)
      .whereType<File>()
      .where((File f) => f.path.endsWith('.dart'))
      .toList();
}

/// Tracked files that differ from the last commit.
Future<Set<String>> _changed(Shell shell) async {
  final String? out = await shell.output('git', <String>[
    'diff',
    '--name-only',
    'HEAD',
  ]);
  return (out ?? '').split('\n').where((String f) => f.isNotEmpty).toSet();
}
