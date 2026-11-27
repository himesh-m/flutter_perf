import 'dart:io';

import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/fix/fix.dart';
import 'package:flutter_perf/src/fix/fixer.dart';
import 'package:flutter_perf/src/fix/image_fix.dart';
import 'package:flutter_perf/src/fix/list_fix.dart';

/// The code findings for every Dart file under lib/, keyed by path relative to the project.
class CodeScan {
  CodeScan(this.items);

  /// Scans `<root>/lib`, skipping generated files, perf.yaml excludes and the app's own image widget.
  factory CodeScan.run(PerfConfig config) {
    final PerfFixer fixer = PerfFixer(config.imageWidget, config.typesRequired);
    final String? widgetFile = switch (config.imageWidget?.import) {
      final String i when i.startsWith('package:${config.package}/') =>
        'lib/${i.substring('package:${config.package}/'.length)}',
      _ => null,
    };
    final Directory lib = Directory('${config.root}/lib');
    final Map<String, List<PerfItem>> items = <String, List<PerfItem>>{};
    if (!lib.existsSync()) return CodeScan(items);
    final List<File> files =
        lib
            .listSync(recursive: true)
            .whereType<File>()
            .where((File f) => f.path.endsWith('.dart'))
            .toList()
          ..sort((File a, File b) => a.path.compareTo(b.path));
    for (final File f in files) {
      final String rel = f.path
          .substring(config.root.length + 1)
          .replaceAll(r'\', '/');
      if (config.excluded(rel) || rel == widgetFile) continue;
      final List<PerfItem> found = fixer.plan(f.readAsStringSync());
      if (found.isNotEmpty) items[rel] = found;
    }
    return CodeScan(items);
  }

  final Map<String, List<PerfItem>> items;

  int count(String rule) => items.values
      .expand((List<PerfItem> l) => l)
      .where((PerfItem i) => i.rule == rule)
      .length;

  int get autoCount => items.values
      .expand((List<PerfItem> l) => l)
      .where((PerfItem i) => i.auto)
      .length;

  Map<String, num> get metrics => <String, num>{
    'eager_lists': count(eagerListRule),
    'full_size_images': count(fullSizeImageRule),
  };

  /// One line per finding: `path:line: [rule] problem`.
  List<String> get lines => <String>[
    for (final MapEntry<String, List<PerfItem>> e in items.entries)
      for (final PerfItem i in e.value)
        '${e.key}:${i.line}: [${i.rule}] ${i.problem}',
  ];
}
