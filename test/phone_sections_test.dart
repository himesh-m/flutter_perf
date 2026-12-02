import 'dart:io';

import 'package:flutter_perf/src/commands/ci.dart';
import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/measure/phone_sections.dart';
import 'package:flutter_perf/src/report/scorecard.dart';
import 'package:flutter_perf/src/templates/phone_test.dart';
import 'package:test/test.dart';

void main() {
  ReportSection? section(List<ReportSection> all, String start) {
    for (final ReportSection s in all) {
      if (s.title.startsWith(start)) return s;
    }
    return null;
  }

  test(
    'CPU samples list the app\'s own functions first, with their lib path',
    () {
      final List<ReportSection> all = PhoneSections(
        <String, Object?>{
          'screens': <Object?>['Patients'],
          'cpu_0': <String, Object?>{
            'samples': 120,
            'window_us': 4000000,
            'app': <Object?>[
              <Object?>[
                'PatientTile.build',
                'package:shop/patient/tile.dart',
                900,
                6000,
              ],
            ],
            'top': <Object?>[
              <Object?>[
                'RenderParagraph.performLayout',
                'package:flutter/src/rendering/paragraph.dart',
                5000,
                5000,
              ],
            ],
          },
        },
        'shop',
        <String, String>{},
      ).build(<String, num>{});
      final ReportSection? cpu = section(
        all,
        'Where CPU time goes: scrolling Patients',
      );
      expect(cpu?.rows.first, <String>[
        '`PatientTile.build`',
        '`lib/patient/tile.dart`',
        '0.90 ms',
        '6.0 ms',
      ]);
      expect(cpu?.rows[1][1], 'flutter');
    },
  );

  test('a class that grew on every close is a leak and is scored', () {
    final Map<String, num> metrics = <String, num>{};
    final List<ReportSection> all = PhoneSections(
      <String, Object?>{
        'leaks': <Object?>['Config'],
        'leak_0': <String, Object?>{
          'grew': <Object?>[
            <Object?>['_ConfigState|package:shop/config/config_screen.dart', 5],
          ],
        },
      },
      'shop',
      <String, String>{},
    ).build(metrics);
    expect(metrics['leaks'], 1);
    expect(section(all, 'Leaks')?.rows.single, <String>[
      'Config',
      '`_ConfigState`',
      '`lib/config/config_screen.dart`',
      '+5 after 5 closes',
    ]);
  });

  test('no leaks scores zero; a check that failed is not scored', () {
    final Map<String, num> clean = <String, num>{};
    PhoneSections(
      <String, Object?>{
        'leaks': <Object?>['Config'],
        'leak_0': <String, Object?>{'grew': <Object?>[]},
      },
      'shop',
      <String, String>{},
    ).build(clean);
    expect(clean['leaks'], 0);

    final Map<String, num> failed = <String, num>{};
    PhoneSections(
      <String, Object?>{
        'leaks': <Object?>['Config'],
        'leak_0': <String, Object?>{
          'error': 'nothing on screen says "Config" to tap',
        },
      },
      'shop',
      <String, String>{},
    ).build(failed);
    expect(failed.containsKey('leaks'), isFalse);
  });

  test('network calls group by address with ids folded, and count repeats', () {
    final List<ReportSection> all = PhoneSections(
      <String, Object?>{
        'http': <Object?>[
          <Object?>['GET', 'https://api.x.com/patients', 200, 300, 2048, 1, 11],
          <Object?>['GET', 'https://api.x.com/patients', 200, 500, 2048, 2, 11],
          <Object?>['GET', 'https://api.x.com/patients', 200, 400, 2048, 3, 22],
          <Object?>['GET', 'https://api.x.com/patients/42', 500, 100, 0, 4, 0],
        ],
      },
      'shop',
      <String, String>{},
    ).build(<String, num>{});
    final ReportSection? net = section(all, 'Network');
    expect(net?.rows.first, <String>[
      '`GET https://api.x.com/patients`',
      '3',
      '1',
      '',
      '400.0 ms',
      '500.0 ms',
      '6 KB',
    ]);
    expect(net?.rows[1][0], '`GET https://api.x.com/patients/:id`');

    final List<ReportSection> icons = PhoneSections(
      <String, Object?>{
        'http': <Object?>[
          <Object?>['GET', 'https://cdn.x.com/icons/A.png', 200, 0, 9, 1, 0],
          <Object?>['GET', 'https://cdn.x.com/icons/B.PNG', 200, 0, 9, 2, 0],
        ],
      },
      'shop',
      <String, String>{},
    ).build(<String, num>{});
    expect(section(icons, 'Network')?.rows.single.sublist(0, 6), <String>[
      '`GET https://cdn.x.com/icons/*.png`',
      '2',
      '',
      '',
      '< 1 ms',
      '< 1 ms',
    ]);
    expect(net?.rows[1][3], '1');
  });

  test(
    'widgets rebuilt while idle are listed, with the file when they are the app\'s',
    () {
      final List<ReportSection> all = PhoneSections(
        <String, Object?>{
          'screens': <Object?>['Patients'],
          'idle_0': <String, Object?>{
            'frames': 120,
            'widgets': <Object?>[
              <Object?>['ClockText', 'build', 120, 3000],
            ],
          },
        },
        'shop',
        <String, String>{'ClockText': '`lib/clock.dart`'},
      ).build(<String, num>{});
      expect(section(all, 'Rebuilds')?.rows.single, <String>[
        'Patients',
        '120',
        '`ClockText` (`lib/clock.dart`) ×120',
      ]);
    },
  );

  test('an idle screen that drew nothing still gets a row', () {
    final List<ReportSection> all = PhoneSections(
      <String, Object?>{
        'screens': <Object?>['Patients'],
        'idle_0': <String, Object?>{'frames': 0, 'widgets': <Object?>[]},
      },
      'shop',
      <String, String>{},
    ).build(<String, num>{});
    expect(section(all, 'Rebuilds')?.rows.single, <String>[
      'Patients',
      '0',
      'none - nothing redrew',
    ]);
  });

  test('first screen time becomes a metric', () {
    final Map<String, num> metrics = <String, num>{};
    PhoneSections(
      <String, Object?>{'first_screen_ms': 1340},
      'shop',
      <String, String>{},
    ).build(metrics);
    expect(metrics['first_screen_ms'], 1340);
  });

  group('config and template', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('flutter_perf_test_');
      File('${dir.path}/pubspec.yaml').writeAsStringSync('name: shop\n');
    });

    tearDown(() => dir.deleteSync(recursive: true));

    test(
      'screens that start by going back are leak checks unless leaks: is set',
      () {
        File('${dir.path}/perf.yaml').writeAsStringSync('''
scroll:
  screens:
    - name: Home
    - name: Orders
      steps: [{back: 1}, {tap: Orders}]
''');
        expect(
          PerfConfig.load(dir.path).leaks.map((ScrollScreen s) => s.name),
          <String>['Orders'],
        );

        File('${dir.path}/perf.yaml').writeAsStringSync('''
leaks:
  - name: Settings
    steps: [{tap_if: Skip}, {tap: Settings}, {back: 1}]
''');
        final ScrollScreen leak = PerfConfig.load(dir.path).leaks.single;
        expect(leak.name, 'Settings');
        expect(leak.steps, <ScrollStep>[
          const ScrollStep.tapIf('Skip'),
          ScrollStep.tap('Settings'),
          ScrollStep.back(1),
        ]);
      },
    );

    test(
      'only: limits code checks to those paths but never generated files',
      () {
        File(
          '${dir.path}/perf.yaml',
        ).writeAsStringSync('only: [lib/features/news/]\n');
        final PerfConfig config = PerfConfig.load(dir.path);
        expect(config.inScope('lib/features/news/list.dart'), isTrue);
        expect(config.inScope('lib/features/home/home.dart'), isFalse);
        expect(config.inScope('lib/features/news/list.g.dart'), isFalse);
        File('${dir.path}/perf.yaml').writeAsStringSync('exclude: []\n');
        expect(
          PerfConfig.load(dir.path).inScope('lib/features/home/home.dart'),
          isTrue,
        );
      },
    );

    test('the phone test has every placeholder filled in', () {
      final String test = phoneTestFor(
        'package:shop/main.dart',
        <ScrollStep>[ScrollStep.wait(2)],
        const <ScrollScreen>[ScrollScreen('Home', <ScrollStep>[])],
        benchmark: false,
        package: 'shop',
        libDir: 'file:///Users/me/shop-app/lib/',
        leaks: <ScrollScreen>[
          ScrollScreen('Settings', <ScrollStep>[
            ScrollStep.tap('Settings'),
            ScrollStep.back(1),
          ]),
        ],
      );
      expect(RegExp(r'__[A-Z_]+__').hasMatch(test), isFalse);
      expect(test, contains("const String _package = 'shop';"));
      expect(
        test,
        contains("const String _libDir = 'file:///Users/me/shop-app/lib/';"),
      );
      expect(test, contains('const bool _firstScreen = true;'));
      expect(test, contains("<String>['Settings']"));
    });

    test('an async main is awaited even when it is declared void', () {
      final String test = phoneTestFor(
        'package:shop/main.dart',
        const <ScrollStep>[],
        const <ScrollScreen>[ScrollScreen('Home', <ScrollStep>[])],
        benchmark: false,
        asyncMain: true,
      );
      expect(test, contains('Function.apply(app.main, <Object?>[])'));
      expect(test, isNot(contains('await app.main()')));
    });

    test(
      'first screen time is skipped when something has to be typed first',
      () {
        final String test = phoneTestFor(
          'package:shop/main.dart',
          <ScrollStep>[ScrollStep.type('Email', 'a@b.c')],
          const <ScrollScreen>[ScrollScreen('Home', <ScrollStep>[])],
          benchmark: false,
        );
        expect(test, contains('const bool _firstScreen = false;'));
      },
    );

    test('ci pins the fvm Flutter version and compares with the baseline', () {
      File('${dir.path}/.fvmrc').writeAsStringSync('{"flutter": "3.44.8"}');
      expect(runCi(dir.path), 0);
      final String yml = File(
        '${dir.path}/.github/workflows/flutter_perf.yml',
      ).readAsStringSync();
      expect(yml, contains('flutter-version: "3.44.8"'));
      expect(yml, contains('--baseline "\$B"'));
      expect(yml, contains('--fail-on-drop'));
      expect(ciWorkflow(null), contains('channel: stable'));
    });
  });
}
