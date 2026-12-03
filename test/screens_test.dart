import 'dart:io';

import 'package:flutter_perf/src/commands/screens.dart';
import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/templates/phone_test.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('flutter_perf_screens_');
    File('${dir.path}/pubspec.yaml').writeAsStringSync('name: shop\n');
    File('${dir.path}/lib/orders/order_page.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        'class OrderPage extends StatefulWidget {}\n'
        'class _S extends State<OrderPage> { final TextEditingController c = TextEditingController(); }\n',
      );
  });

  tearDown(() => dir.deleteSync(recursive: true));

  final Map<String, Object?> found = <String, Object?>{
    'screens': <Object?>[
      <String, Object?>{
        'name': 'HomePage',
        'steps': <Object?>[],
        'route': false,
        'pushes': 0,
        'list': true,
      },
      <String, Object?>{
        'name': 'OrdersTab',
        'steps': <Object?>[
          <Object?>['tap', 'Orders', ''],
        ],
        'route': false,
        'pushes': 0,
        'list': true,
      },
      <String, Object?>{
        'name': 'OrderPage',
        'steps': <Object?>[
          <Object?>['tap', 'Orders', ''],
          <Object?>['tap_row', '', '1'],
        ],
        'route': true,
        'pushes': 1,
        'list': false,
      },
      <String, Object?>{
        'name': 'AboutTab',
        'steps': <Object?>[
          <Object?>['tap', 'About', ''],
        ],
        'route': false,
        'pushes': 0,
        'list': false,
      },
    ],
  };

  List<ScreenChoice> choices() => screenChoices(found, <String, String>{
    'OrderPage': '`lib/orders/order_page.dart`',
  }, dir.path);

  test(
    'lists are scrolled, pushed screens are leak-checked, the rest is not testable',
    () {
      final List<ScreenChoice> all = choices();
      expect(all.map((ScreenChoice c) => c.tests), <String>[
        'scroll',
        'scroll',
        'leaks',
        '',
      ]);
      expect(all[2].holds, <String>['TextEditingController']);
      expect(all[2].path, 'tap "Orders" → first row of the list');
      expect(all[3].testable, isFalse);
    },
  );

  test('--skip and --use count only the testable screens', () {
    expect(pick(choices(), skip: '2').map((ScreenChoice c) => c.name), <String>[
      'HomePage',
      'OrderPage',
    ]);
    expect(
      pick(choices(), use: '3, 9').map((ScreenChoice c) => c.name),
      <String>['OrderPage'],
    );
    expect(pick(choices(), skip: '').length, 3);
  });

  test(
    'perf.yaml gets screens and leaks; comments and other settings stay',
    () {
      const String before = '''
# my settings
scroll:
  steps:
    - tap_if: Skip   # welcome page
budgets:
  startup_ms: 900
''';
      final String after = writeScreens(before, pick(choices()));
      expect(after, contains('# my settings'));
      expect(after, contains('# welcome page'));
      final YamlMap yaml = loadYaml(after) as YamlMap;
      expect((yaml['budgets'] as YamlMap)['startup_ms'], 900);
      final YamlList screens =
          (yaml['scroll'] as YamlMap)['screens'] as YamlList;
      expect((screens[0] as YamlMap)['name'], 'HomePage');
      expect((screens[0] as YamlMap).containsKey('steps'), isFalse);
      expect(
        ((screens[1] as YamlMap)['steps'] as YamlList).first,
        <String, Object>{'restart': true},
      );
      final YamlMap leak = (yaml['leaks'] as YamlList).single as YamlMap;
      expect(leak['name'], 'OrderPage');
      expect((leak['steps'] as YamlList).toList(), <Object>[
        <String, Object>{'restart': true},
        <String, Object>{'tap': 'Orders'},
        <String, Object>{'tap_row': 1},
        <String, Object>{'back': 1},
      ]);

      // Written back, it loads as the config the phone test runs.
      File('${dir.path}/perf.yaml').writeAsStringSync(after);
      final PerfConfig config = PerfConfig.load(dir.path);
      expect(config.screens.map((ScrollScreen s) => s.name), <String>[
        'HomePage',
        'OrdersTab',
      ]);
      expect(config.leaks.single.steps, <ScrollStep>[
        const ScrollStep.restart(),
        const ScrollStep.tap('Orders'),
        ScrollStep.tapRow(1),
        ScrollStep.back(1),
      ]);
    },
  );

  test(
    'hand-written screens and leak checks the search did not find are kept',
    () {
      const String before = '''
scroll:
  screens:
    - name: OrdersTab
      steps: [{tap: Old}]
    - name: Charts
      steps: [{tap: Charts}]
leaks:
  - name: Settings
    steps: [{tap: Settings}, {back: 1}]
''';
      final String after = writeScreens(
        before,
        pick(choices(), use: '1'),
        found: choices().map((ScreenChoice c) => c.name).toSet(),
      );
      File('${dir.path}/perf.yaml').writeAsStringSync(after);
      final PerfConfig config = PerfConfig.load(dir.path);
      // OrdersTab was found and left out, so it goes; Charts was never found, so it stays.
      expect(config.screens.map((ScrollScreen s) => s.name), <String>[
        'HomePage',
        'Charts',
      ]);
      expect(config.screens[1].steps, <ScrollStep>[
        const ScrollStep.restart(),
        const ScrollStep.tap('Charts'),
      ]);
      expect(config.leaks.map((ScrollScreen s) => s.name), <String>[
        'Settings',
      ]);
    },
  );

  test(
    'explore.never_tap adds to the built-in words; depth and max are read',
    () {
      File('${dir.path}/perf.yaml').writeAsStringSync('''
explore:
  never_tap: [Launch Rocket]
  depth: 3
  max_screens: 10
''');
      final PerfConfig config = PerfConfig.load(dir.path);
      expect(
        config.neverTap,
        containsAll(<String>['launch rocket', 'pay', 'sign out']),
      );
      expect(config.exploreDepth, 3);
      expect(config.exploreMax, 10);
    },
  );

  test('the explore test has every placeholder filled in', () {
    final String test = phoneTestFor(
      'package:shop/main.dart',
      const <ScrollStep>[ScrollStep.tapIf('Skip')],
      const <ScrollScreen>[],
      benchmark: false,
      explore: true,
      neverTap: const <String>['pay'],
      appWidgets: const <String>['HomePage'],
    );
    expect(RegExp(r'__[A-Z_]+__').hasMatch(test), isFalse);
    expect(test, contains('const bool _exploreMode = true;'));
    expect(
      test,
      contains("const Set<String> _appWidgets = <String>{'HomePage'};"),
    );
    expect(test, contains('Future<Map<String, Object>> _exploreApp('));
  });
}
