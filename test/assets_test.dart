import 'dart:io';

import 'package:flutter_perf/src/commands/clean_assets.dart';
import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/measure/asset_scan.dart';
import 'package:flutter_perf/src/measure/size_breakdown.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;

  void write(String path, String text) => File('${dir.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  List<String> unused() => AssetScan.run(
    PerfConfig.load(dir.path),
  ).unused.map((UnusedAsset a) => a.path).toList();

  setUp(() {
    dir = Directory.systemTemp.createTempSync('flutter_perf_assets_');
    write('pubspec.yaml', '''
name: shop
flutter_launcher_icons:
  image_path: assets/icons/app_icon.png
flutter:
  assets:
    - assets/images/
    - assets/icons/app_icon.png
    - assets/icons/old_logo.png
    - .env.production
''');
    for (final String f in <String>[
      'assets/images/used_path.png',
      'assets/images/used_gen.png',
      'assets/images/native_only.png',
      'assets/images/orphan.png',
      'assets/icons/app_icon.png',
      'assets/icons/old_logo.png',
    ]) {
      write(f, 'x' * 10);
    }
    write('.env.production', 'KEY=1');
    write('lib/main.dart', '''
final String a = 'assets/images/used_path.png';
final Object b = Assets.images.usedGen;
final String env = '.env.production';
''');
    write(
      'lib/gen/assets.gen.dart',
      "const String orphan = 'assets/images/orphan.png';",
    );
    write('android/app/src/main/res/values/x.xml', '<x>native_only.png</x>');
  });

  tearDown(() => dir.deleteSync(recursive: true));

  test('only assets with no reference anywhere are unused', () {
    expect(
      unused(),
      unorderedEquals(<String>[
        'assets/images/orphan.png',
        'assets/icons/old_logo.png',
      ]),
      reason:
          'generated files, the pubspec asset list itself and nothing else count as no reference',
    );
  });

  test('a folder used with a runtime path is kept whole', () {
    write('lib/pick.dart', r"String pick(String n) => 'assets/images/$n.png';");
    final AssetScan scan = AssetScan.run(PerfConfig.load(dir.path));
    expect(scan.keptFolders, <String>['assets/images/']);
    expect(scan.unused.map((UnusedAsset a) => a.path), <String>[
      'assets/icons/old_logo.png',
    ]);
  });

  test('an app that reads AssetManifest gets no suggestions', () {
    write('lib/manifest.dart', 'final Object m = AssetManifest;');
    final AssetScan scan = AssetScan.run(PerfConfig.load(dir.path));
    expect(scan.manifestRead, isTrue);
    expect(scan.unused, isEmpty);
  });

  test('pubspec loses the deleted file and only folders left empty', () {
    final String spec = File('${dir.path}/pubspec.yaml').readAsStringSync();
    File('${dir.path}/assets/icons/old_logo.png').deleteSync();
    final List<String> emptied = <String>[];
    final String out = unlistAssets(dir.path, spec, const <UnusedAsset>[
      UnusedAsset('assets/icons/old_logo.png', 10, listedAlone: true),
    ], emptied);
    expect(out, isNot(contains('old_logo')));
    expect(out, contains('- assets/images/'));
    expect(out, contains('- assets/icons/app_icon.png'));
    expect(emptied, isEmpty);
  });

  test('the APK breakdown sums Dart code per package', () {
    final List<SizePart> parts = breakdownFrom(<String, Object?>{
      'n': 'Root',
      'children': <Object?>[
        <String, Object?>{
          'n': 'lib',
          'children': <Object?>[
            <String, Object?>{
              'n': 'arm64-v8a',
              'children': <Object?>[
                <String, Object?>{
                  'n': 'libflutter.so (Flutter Engine)',
                  'value': 900,
                },
                <String, Object?>{
                  'n': 'libapp.so (Dart AOT)',
                  'children': <Object?>[
                    <String, Object?>{
                      'n': 'package:dio',
                      'children': <Object?>[
                        <String, Object?>{'n': 'a', 'value': 30},
                        <String, Object?>{'n': 'b', 'value': 20},
                      ],
                    },
                    <String, Object?>{'n': 'dart:core', 'value': 40},
                  ],
                },
              ],
            },
            <String, Object?>{
              'n': 'x86_64',
              'children': <Object?>[
                <String, Object?>{'n': 'libother.so', 'value': 5000},
              ],
            },
          ],
        },
        <String, Object?>{'n': 'classes.dex', 'value': 70},
      ],
    });
    expect(
      parts.map((SizePart p) => '${p.name}=${p.bytes}'),
      <String>[
        'libflutter.so=900',
        'classes.dex=70',
        'dio=50',
        'Dart SDK (dart:*)=40',
      ],
      reason: 'other ABIs are not part of an arm64 download',
    );
  });
}
