import 'dart:io';

import 'package:flutter_perf/src/config.dart';
import 'package:yaml/yaml.dart';

/// An asset nothing refers to.
class UnusedAsset {
  const UnusedAsset(this.path, this.bytes, {required this.listedAlone});

  /// Relative to the project, as pubspec.yaml names it.
  final String path;
  final int bytes;

  /// pubspec.yaml lists this file by itself (not through its folder).
  final bool listedAlone;
}

/// Assets in pubspec.yaml that no code, config or native file refers to. Errs on the side of
/// "used": an asset is only listed when every check below finds nothing.
///
/// Checked: Dart code in lib/, test/ and integration_test/ (not generated files) for the path,
/// the file name, the name without extension and flutter_gen's `Assets.x.y` name; the rest of
/// pubspec.yaml and other root config (launcher icons, splash screens); every Android, iOS, web
/// and desktop source file; and paths built at runtime ('assets/images/$name'), which keep
/// their whole folder.
class AssetScan {
  AssetScan(this.unused, this.keptFolders, {this.manifestRead = false});

  final List<UnusedAsset> unused;

  /// Folders kept whole because code builds paths into them at runtime.
  final List<String> keptFolders;

  /// The app reads AssetManifest, so it may load any asset by listing them - nothing is offered.
  final bool manifestRead;

  int get bytes => unused.fold<int>(0, (int s, UnusedAsset a) => s + a.bytes);

  static AssetScan run(PerfConfig config) {
    final String root = config.root;
    final File pubspec = File('$root/pubspec.yaml');
    final String spec = pubspec.readAsStringSync();
    final Object? yaml = loadYaml(spec);
    final Object? flutter = yaml is YamlMap ? yaml['flutter'] : null;
    final Object? listed = flutter is YamlMap ? flutter['assets'] : null;
    if (listed is! YamlList) return AssetScan(<UnusedAsset>[], <String>[]);

    final List<String> entries = <String>[
      for (final Object? e in listed)
        if (e is String)
          e
        else if (e is YamlMap && e['path'] is String)
          e['path'] as String,
    ];
    // (file, listed alone) for every asset file pubspec.yaml brings in.
    final Map<String, bool> files = <String, bool>{};
    for (final String e in entries) {
      final String path = e.replaceAll(r'\', '/');
      if (FileSystemEntity.isDirectorySync('$root/$path')) {
        for (final FileSystemEntity f in Directory('$root/$path').listSync()) {
          final String name = f.uri.pathSegments.last;
          if (f is File && !name.startsWith('.')) {
            files.putIfAbsent(
              '${path.endsWith('/') ? path : '$path/'}$name',
              () => false,
            );
          }
        }
      } else if (File('$root/$path').existsSync()) {
        files[path] = true;
      }
    }

    // pubspec.yaml without its own asset list, so the list doesn't count as a use.
    final String specRest = spec
        .split('\n')
        .where(
          (String l) => !entries.any(
            (String e) => RegExp(
              '^\\s*-\\s*(path:\\s*)?[\'"]?${RegExp.escape(e)}[\'"]?\\s*\$',
            ).hasMatch(l),
          ),
        )
        .join('\n');
    final String dart = _read(root, <String>[
      'lib',
      'test',
      'integration_test',
      'test_driver',
    ], (String rel) => rel.endsWith('.dart') && !config.excluded(rel));
    final String native = _read(root, <String>[
      'android',
      'ios',
      'macos',
      'web',
      'linux',
      'windows',
    ], (String rel) => _nativeExt.any(rel.endsWith));
    final String rootConfig = Directory(root)
        .listSync()
        .whereType<File>()
        .where(
          (File f) =>
              (f.path.endsWith('.yaml') ||
                  f.path.endsWith('.yml') ||
                  f.path.endsWith('.json')) &&
              !f.path.endsWith('/pubspec.yaml') &&
              !f.path.endsWith('/pubspec.lock'),
        )
        .map((File f) => f.readAsStringSync())
        .join('\n');
    final String everything = '$dart\n$native\n$rootConfig\n$specRest';

    if (dart.contains('AssetManifest')) {
      return AssetScan(<UnusedAsset>[], <String>[], manifestRead: true);
    }
    final Set<String> folders = <String>{
      for (final String f in files.keys) f.substring(0, f.lastIndexOf('/') + 1),
    };
    final List<String> kept = <String>[
      for (final String folder in folders)
        // Root-level assets (.env files, say) have no folder to build paths into.
        if (folder.isNotEmpty &&
            RegExp(
              "${RegExp.escape(folder)}(\\\$|['\"])|${RegExp.escape(folder.substring(0, folder.length - 1))}['\"]",
            ).hasMatch(dart))
          folder,
    ];

    final List<UnusedAsset> unused = <UnusedAsset>[];
    for (final MapEntry<String, bool> f in files.entries) {
      final String path = f.key;
      if (kept.any(path.startsWith)) continue;
      final String name = path.substring(path.lastIndexOf('/') + 1);
      final String stem = name.contains('.')
          ? name.substring(0, name.lastIndexOf('.'))
          : name;
      final bool used =
          everything.contains(path) ||
          everything.contains(name) ||
          RegExp('\\b${RegExp.escape(stem)}\\b').hasMatch(everything) ||
          RegExp('\\b${RegExp.escape(_camel(stem))}\\b').hasMatch(dart);
      if (!used) {
        unused.add(
          UnusedAsset(
            path,
            File('$root/$path').lengthSync(),
            listedAlone: f.value,
          ),
        );
      }
    }
    unused.sort((UnusedAsset a, UnusedAsset b) => b.bytes.compareTo(a.bytes));
    return AssetScan(unused, kept);
  }
}

const List<String> _nativeExt = <String>[
  '.xml',
  '.gradle',
  '.kts',
  '.kt',
  '.java',
  '.properties',
  '.plist',
  '.swift',
  '.m',
  '.mm',
  '.h',
  '.xcconfig',
  '.pbxproj',
  '.storyboard',
  '.xib',
  '.json',
  '.html',
  '.js',
  '.css',
  '.yaml',
  '.txt',
  '.cc',
  '.cpp',
  '.cmake',
  '.rc',
  '.manifest',
];

const Set<String> _skipDirs = <String>{
  'build',
  'Pods',
  '.gradle',
  '.symlinks',
  'ephemeral',
  '.dart_tool',
  'DerivedData',
  '.git',
};

String _read(String root, List<String> dirs, bool Function(String rel) take) {
  final StringBuffer b = StringBuffer();
  void walk(Directory d) {
    for (final FileSystemEntity e in d.listSync(followLinks: false)) {
      final String name = e.uri.pathSegments
          .where((String s) => s.isNotEmpty)
          .last;
      if (e is Directory) {
        if (!_skipDirs.contains(name)) walk(e);
      } else if (e is File) {
        final String rel = e.path
            .substring(root.length + 1)
            .replaceAll(r'\', '/');
        if (!take(rel)) continue;
        try {
          b.writeln(e.readAsStringSync());
        } on FileSystemException {
          // Not text (or unreadable): it can't name an asset.
        }
      }
    }
  }

  for (final String d in dirs) {
    if (Directory('$root/$d').existsSync()) walk(Directory('$root/$d'));
  }
  return b.toString();
}

/// flutter_gen's name for a file: `image_dog` → `imageDog`, `icon-astronomy` → `iconAstronomy`.
String _camel(String stem) {
  final List<String> parts = stem
      .split(RegExp(r'[^A-Za-z0-9]+'))
      .where((String p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return stem;
  return parts.first[0].toLowerCase() +
      parts.first.substring(1) +
      parts
          .skip(1)
          .map((String p) => p[0].toUpperCase() + p.substring(1))
          .join();
}
