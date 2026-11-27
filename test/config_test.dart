import 'dart:io';

import 'package:flutter_perf/src/config.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('flutter_perf_test_');
    File('${dir.path}/pubspec.yaml').writeAsStringSync('name: shop\n');
  });

  tearDown(() => dir.deleteSync(recursive: true));

  test('a project without perf.yaml gets the defaults', () {
    final PerfConfig c = PerfConfig.load(dir.path);
    expect(c.package, 'shop');
    expect(c.entry, 'lib/main.dart');
    expect(c.targetArgs, <String>['-t', 'lib/main.dart']);
    expect(c.budgets['startup_ms'], 1500);
    expect(c.entryImport, 'package:shop/main.dart');
  });

  test('perf.yaml sets the flavor, entry, budgets and image widget', () {
    File('${dir.path}/perf.yaml').writeAsStringSync('''
app:
  flavor: prod
  entry: lib/main_prod.dart
scroll:
  tap: [Shop, All items]
budgets:
  apk_mb: 22.5
  startup_ms: 900
image_widget:
  class: ShopImage
  import: package:shop/widgets/shop_image.dart
exclude: [lib/legacy/]
''');
    final PerfConfig c = PerfConfig.load(dir.path);
    expect(c.targetArgs, <String>[
      '--flavor',
      'prod',
      '-t',
      'lib/main_prod.dart',
    ]);
    expect(c.scrollTaps, <String>['Shop', 'All items']);
    expect(c.budgets['apk_mb'], 22.5);
    expect(c.budgets['startup_ms'], 900);
    expect(c.budgets['jank_pct'], 5);
    expect(c.imageWidget?.className, 'ShopImage');
    expect(c.imageWidget?.urlParam, 'url');
    expect(c.excluded('lib/legacy/old.dart'), isTrue);
    expect(c.excluded('lib/models/user.g.dart'), isTrue);
    expect(c.excluded('lib/home.dart'), isFalse);
  });

  test('a folder without pubspec.yaml is refused', () {
    File('${dir.path}/pubspec.yaml').deleteSync();
    expect(
      () => PerfConfig.load(dir.path),
      throwsA(isA<PerfConfigException>()),
    );
  });
}
