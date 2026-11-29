import 'dart:io';

import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/templates/phone_test.dart';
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
    expect(c.scrollSteps, <ScrollStep>[
      const ScrollStep.tap('Shop'),
      const ScrollStep.tap('All items'),
    ]);
    expect(c.budgets['apk_mb'], 22.5);
    expect(c.budgets['startup_ms'], 900);
    expect(c.budgets['jank_pct'], 5);
    expect(c.imageWidget?.className, 'ShopImage');
    expect(c.imageWidget?.urlParam, 'url');
    expect(c.excluded('lib/legacy/old.dart'), isTrue);
    expect(c.excluded('lib/models/user.g.dart'), isTrue);
    expect(c.excluded('lib/home.dart'), isFalse);
  });

  test('scroll.steps taps, types into fields in order, and waits', () {
    File('${dir.path}/perf.yaml').writeAsStringSync('''
scroll:
  steps:
    - type: {Email: perf@example.com, Password: perf1234}
    - tap: Login
    - wait: 2
''');
    expect(PerfConfig.load(dir.path).scrollSteps, <ScrollStep>[
      const ScrollStep.type('Email', 'perf@example.com'),
      const ScrollStep.type('Password', 'perf1234'),
      const ScrollStep.tap('Login'),
      ScrollStep.wait(2),
    ]);
  });

  test('a scroll step that is not tap, type or wait is refused', () {
    File('${dir.path}/perf.yaml').writeAsStringSync('''
scroll:
  steps:
    - swipe: left
''');
    expect(
      () => PerfConfig.load(dir.path),
      throwsA(isA<PerfConfigException>()),
    );
  });

  test('the scroll test gets the steps as safe Dart strings', () {
    final String code = phoneTestFor(
      'package:shop/main.dart',
      <ScrollStep>[
        const ScrollStep.type('Email', r"o'neil$x\y"),
        const ScrollStep.tap('Login'),
      ],
      const <ScrollScreen>[ScrollScreen('Main list', <ScrollStep>[])],
      benchmark: false,
    );
    expect(code, contains("import 'package:shop/main.dart' as app;"));
    expect(
      code,
      contains(
        r"<String>['type', 'Email', 'o\'neil\$x\\y'], <String>['tap', 'Login', '']",
      ),
    );
    expect(code, contains("const bool _benchmark = false;"));
    expect(
      code,
      contains('const bool _trace = true;'),
      reason: 'widget tracking is on by default',
    );
    expect(code, isNot(contains('__')));
  });

  test('scroll.screens are scrolled in order, each after its own steps', () {
    File('${dir.path}/perf.yaml').writeAsStringSync('''
scroll:
  steps:
    - tap: Login
  screens:
    - name: Patients
    - name: Chat
      steps:
        - back: 1
        - tap: Chat
''');
    final PerfConfig c = PerfConfig.load(dir.path);
    expect(c.scrollSteps, <ScrollStep>[const ScrollStep.tap('Login')]);
    expect(c.screens.map((ScrollScreen s) => s.name), <String>[
      'Patients',
      'Chat',
    ]);
    expect(c.screens.last.steps, <ScrollStep>[
      ScrollStep.back(1),
      const ScrollStep.tap('Chat'),
    ]);
    final String code = phoneTestFor(
      'package:shop/main.dart',
      c.scrollSteps,
      c.screens,
      benchmark: true,
    );
    expect(code, contains("<String>['Patients', 'Chat']"));
    expect(
      code,
      contains(
        "<List<String>>[<String>['back', '', '1'], <String>['tap', 'Chat', '']]",
      ),
    );
    expect(code, contains('const bool _benchmark = true;'));
  });

  test('without scroll.screens there is one screen: where the steps end', () {
    expect(PerfConfig.load(dir.path).screens.single.name, 'Main list');
  });

  test('a folder without pubspec.yaml is refused', () {
    File('${dir.path}/pubspec.yaml').deleteSync();
    expect(
      () => PerfConfig.load(dir.path),
      throwsA(isA<PerfConfigException>()),
    );
  });
}
