import 'dart:convert';
import 'dart:io';

import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/measure/shell.dart';

/// One part of the APK: a Dart package, a native library, a package's assets, and so on.
class SizePart {
  const SizePart(this.name, this.kind, this.bytes);

  final String name;
  final String kind;
  final int bytes;
}

/// What the arm64 APK is made of, biggest first, from `flutter build apk --analyze-size`.
/// It's a separate build: analyze-size can't be combined with obfuscation.
Future<List<SizePart>> apkBreakdown(PerfConfig config, Shell shell) async {
  if (!Directory('${config.root}/android').existsSync()) return <SizePart>[];
  shell.step('breaking the APK down by package (analyze-size build)');
  final ProcessResult r = await shell.run('flutter', <String>[
    'build',
    'apk',
    '--release',
    '--analyze-size',
    '--target-platform',
    'android-arm64',
    ...config.targetArgs,
  ], log: 'apk-analyze-size');
  final String? path = RegExp(
    r'analysis can be found at: (\S+\.json)',
  ).firstMatch('${r.stdout}')?.group(1);
  if (r.exitCode != 0 || path == null || !File(path).existsSync()) {
    stdout.writeln(
      'flutter_perf: APK breakdown failed - see ${shell.logPath('apk-analyze-size')}',
    );
    return <SizePart>[];
  }
  final Object? json = jsonDecode(File(path).readAsStringSync());
  return json is Map<String, Object?> ? breakdownFrom(json) : <SizePart>[];
}

/// The parts of an analyze-size tree, biggest first.
List<SizePart> breakdownFrom(Map<String, Object?> root) {
  final List<SizePart> parts = <SizePart>[];
  final Map<String, int> dart = <String, int>{};
  for (final Map<String, Object?> top in _kids(root)) {
    final String n = _name(top);
    switch (n) {
      case 'lib':
        for (final Map<String, Object?> abi in _kids(top)) {
          if (_name(abi) != 'arm64-v8a') continue;
          for (final Map<String, Object?> so in _kids(abi)) {
            final String lib = _name(so);
            if (lib.contains('Dart AOT')) {
              for (final Map<String, Object?> p in _kids(so)) {
                final String pkg = _name(p);
                final String key = pkg.startsWith('package:')
                    ? pkg.substring('package:'.length)
                    : pkg.startsWith('dart:')
                    ? 'Dart SDK (dart:*)'
                    : 'Dart runtime and shared';
                dart[key] = (dart[key] ?? 0) + _size(p);
              }
            } else {
              parts.add(
                SizePart(
                  lib.replaceAll(' (Flutter Engine)', ''),
                  lib.contains('Flutter Engine')
                      ? 'Flutter engine'
                      : 'Native library',
                  _size(so),
                ),
              );
            }
          }
        }
      case 'assets':
        for (final Map<String, Object?> fa in _kids(top)) {
          if (_name(fa) != 'flutter_assets') continue;
          for (final Map<String, Object?> a in _kids(fa)) {
            final String an = _name(a);
            if (an == 'packages') {
              for (final Map<String, Object?> p in _kids(a)) {
                parts.add(
                  SizePart(_name(p), 'Assets from a package', _size(p)),
                );
              }
            } else if (an == 'assets') {
              for (final Map<String, Object?> d in _kids(a)) {
                parts.add(
                  SizePart('assets/${_name(d)}', 'Your assets', _size(d)),
                );
              }
            } else {
              parts.add(SizePart(an, 'Flutter files', _size(a)));
            }
          }
        }
      case 'classes.dex':
        parts.add(SizePart(n, 'Java/Kotlin code', _size(top)));
      case 'res':
      case 'resources.arsc':
        parts.add(SizePart(n, 'Android resources', _size(top)));
      default:
        parts.add(SizePart(n, 'Other', _size(top)));
    }
  }
  dart.forEach((String k, int v) => parts.add(SizePart(k, 'Dart code', v)));
  parts.sort((SizePart a, SizePart b) => b.bytes.compareTo(a.bytes));
  return parts;
}

List<Map<String, Object?>> _kids(Map<String, Object?> n) =>
    <Map<String, Object?>>[
      if (n['children'] case final List<Object?> c)
        for (final Object? k in c)
          if (k is Map<String, Object?>) k,
    ];

String _name(Map<String, Object?> n) => '${n['n'] ?? n['name'] ?? ''}';

// Inner nodes of the Dart AOT tree leave value empty; their size is the sum of their children.
int _size(Map<String, Object?> n) => switch (n['value']) {
  final num v when v > 0 => v.toInt(),
  _ => _kids(n).fold<int>(0, (int s, Map<String, Object?> k) => s + _size(k)),
};
