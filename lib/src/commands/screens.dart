import 'dart:convert';
import 'dart:io';

import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/measure/device.dart';
import 'package:flutter_perf/src/measure/shell.dart';
import 'package:flutter_perf/src/measure/timings.dart';
import 'package:flutter_perf/src/report/format.dart';
import 'package:yaml_edit/yaml_edit.dart';

/// A screen `flutter_perf screens` found, and what it would be tested for.
class ScreenChoice {
  ScreenChoice({
    required this.name,
    required this.steps,
    required this.scroll,
    required this.leaks,
    required this.pushes,
    this.file,
    this.holds = const <String>[],
  });

  final String name;

  /// From where perf.yaml's setup steps end: [kind, target, value].
  final List<List<String>> steps;
  final bool scroll;
  final bool leaks;

  /// Screens opened on top of others along [steps]; that many backs close it again.
  final int pushes;
  final String? file;

  /// Things in its file that must be disposed - the usual source of a leak.
  final List<String> holds;

  bool get testable => scroll || leaks;

  String get tests =>
      <String>[if (scroll) 'scroll', if (leaks) 'leaks'].join(' + ');

  String get path => steps.isEmpty
      ? 'start'
      : steps
            .map(
              (List<String> s) => switch (s[0]) {
                'tap_row' => 'first row of the list',
                'back' => 'back',
                _ => '${s[0]} "${s[1].replaceAll('\n', ' ')}"',
              },
            )
            .join(' → ');
}

final Map<String, RegExp> _disposables = <String, RegExp>{
  for (final String c in <String>[
    'TextEditingController',
    'ScrollController',
    'AnimationController',
    'TabController',
    'PageController',
    'FocusNode',
    'StreamSubscription',
    'StreamController',
    'Timer',
    'VideoPlayerController',
    'WebViewController',
  ])
    c: RegExp('\\b$c\\b'),
  'a listener': RegExp(r'\.(listen|addListener)\('),
};

/// Turns what the phone found into choices, labelled from each screen's own file.
List<ScreenChoice> screenChoices(
  Map<String, Object?> found,
  Map<String, String> classes,
  String root,
) => <ScreenChoice>[
  for (final Object? raw
      in found['screens'] is List<Object?>
          ? found['screens'] as List<Object?>
          : <Object?>[])
    if (asMap(raw) case final Map<String, Object?> s when s['name'] != null)
      _choice(s, classes, root),
];

ScreenChoice _choice(
  Map<String, Object?> s,
  Map<String, String> classes,
  String root,
) {
  final String name = '${s['name']}';
  final String? file = classes[name]?.replaceAll('`', '');
  final String text = file == null || !File('$root/$file').existsSync()
      ? ''
      : File('$root/$file').readAsStringSync();
  return ScreenChoice(
    name: name,
    steps: <List<String>>[
      for (final Object? step
          in s['steps'] is List<Object?>
              ? s['steps'] as List<Object?>
              : <Object?>[])
        if (step is List<Object?> && step.length == 3)
          <String>[for (final Object? p in step) '$p'],
    ],
    scroll: s['list'] == true,
    leaks: s['route'] == true,
    pushes: asNum(s['pushes'])?.toInt() ?? 0,
    file: file,
    holds: <String>[
      for (final MapEntry<String, RegExp> d in _disposables.entries)
        if (d.value.hasMatch(text)) d.key,
    ],
  );
}

/// Which of [choices] (1-based among the testable ones) to keep, from `--use` or `--skip`.
List<ScreenChoice> pick(
  List<ScreenChoice> choices, {
  String? use,
  String? skip,
}) {
  final List<ScreenChoice> testable = choices
      .where((ScreenChoice c) => c.testable)
      .toList();
  Set<int> numbers(String s) => <int>{
    for (final String n in s.split(RegExp(r'[\s,]+')))
      if (int.tryParse(n) case final int i when i >= 1 && i <= testable.length)
        i,
  };
  if (use != null) {
    final Set<int> keep = numbers(use);
    return <ScreenChoice>[
      for (final (int i, ScreenChoice c) in testable.indexed)
        if (keep.contains(i + 1)) c,
    ];
  }
  final Set<int> drop = skip == null ? <int>{} : numbers(skip);
  return <ScreenChoice>[
    for (final (int i, ScreenChoice c) in testable.indexed)
      if (!drop.contains(i + 1)) c,
  ];
}

Map<String, Object> _yamlStep(List<String> s) => switch (s[0]) {
  'tap_row' => <String, Object>{'tap_row': int.tryParse(s[2]) ?? 1},
  'back' => <String, Object>{'back': int.tryParse(s[2]) ?? 1},
  'wait' => <String, Object>{'wait': num.tryParse(s[2]) ?? 1},
  'restart' => <String, Object>{'restart': true},
  _ => <String, Object>{s[0]: s[1]},
};

/// [perfYaml] with `scroll.screens` and `leaks` replaced by [chosen]. Entries the search didn't
/// find (named in neither [found] nor [chosen]) were written by hand and are kept. Comments and
/// every other setting stay as they were.
// A YAML value as plain maps and lists, so yaml_edit can write it back.
Object _plain(Object? v) => switch (v) {
  final Map<Object?, Object?> m => <String, Object>{
    for (final MapEntry<Object?, Object?> e in m.entries)
      '${e.key}': _plain(e.value),
  },
  final List<Object?> l => <Object>[for (final Object? e in l) _plain(e)],
  _ => v ?? '',
};

String writeScreens(
  String perfYaml,
  List<ScreenChoice> chosen, {
  Set<String> found = const <String>{},
}) {
  final YamlEditor editor = YamlEditor(
    perfYaml.trim().isEmpty ? '{}' : perfYaml,
  );
  final List<ScreenChoice> scroll = chosen
      .where((ScreenChoice c) => c.scroll)
      .toList();
  final List<ScreenChoice> leaks = chosen
      .where((ScreenChoice c) => c.leaks)
      .toList();
  final List<Map<String, Object>> screens = <Map<String, Object>>[
    for (final (int i, ScreenChoice c) in scroll.indexed)
      <String, Object>{
        'name': c.name,
        // The first starts where the setup ends; the rest start the app over to get there.
        if (i > 0 || c.steps.isNotEmpty)
          'steps': <Map<String, Object>>[
            if (i > 0) _yamlStep(const <String>['restart', '', '']),
            ...c.steps.map(_yamlStep),
          ],
      },
  ];
  final List<Map<String, Object>> leakList = <Map<String, Object>>[
    for (final ScreenChoice c in leaks)
      <String, Object>{
        'name': c.name,
        'steps': <Map<String, Object>>[
          _yamlStep(const <String>['restart', '', '']),
          ...c.steps.map(_yamlStep),
          _yamlStep(<String>['back', '', '${c.pushes < 1 ? 1 : c.pushes}']),
        ],
      },
  ];
  final Object? doc = editor.parseAt(<Object>[]).value;
  final Set<String> known = <String>{
    ...found,
    for (final ScreenChoice c in chosen) c.name,
  };
  List<Object?> handWritten(Object? list) => <Object?>[
    if (list is List)
      for (final Object? e in list)
        if (e is! Map || !known.contains(e['name'])) e,
  ];
  if (doc is Map) {
    final Object? sc = doc['scroll'];
    for (final Object? e in handWritten(sc is Map ? sc['screens'] : null)) {
      final Map<String, Object> m = _plain(e) as Map<String, Object>;
      final Object? steps = m['steps'];
      final bool restarts =
          steps is List &&
          steps.isNotEmpty &&
          '${steps.first}'.contains('restart');
      // Now after the found screens, it has to start the app over to begin where it used to.
      if (screens.isNotEmpty && !restarts) {
        m['steps'] = <Object>[
          <String, Object>{'restart': true},
          if (steps is List) ...steps.cast<Object>(),
        ];
      }
      screens.add(m);
    }
    leakList.addAll(
      handWritten(doc['leaks']).map(_plain).cast<Map<String, Object>>(),
    );
  }
  final bool hasScroll = doc is Map && doc['scroll'] is Map<Object?, Object?>;
  if (screens.isNotEmpty) {
    if (hasScroll) {
      editor.update(<Object>['scroll', 'screens'], screens);
    } else {
      editor.update(<Object>['scroll'], <String, Object>{'screens': screens});
    }
  } else if (hasScroll &&
      (doc['scroll'] as Map<Object?, Object?>).containsKey('screens')) {
    editor.remove(<Object>['scroll', 'screens']);
  }
  if (leakList.isNotEmpty) {
    editor.update(<Object>['leaks'], leakList);
  } else if (doc is Map && doc.containsKey('leaks')) {
    editor.remove(<Object>['leaks']);
  }
  return editor.toString();
}

/// Finds the app's screens on the phone (or reuses the last search with --use/--skip), lets the
/// developer leave some out, and writes the rest into perf.yaml. Returns an exit code.
Future<int> runScreens(
  PerfConfig config, {
  String? deviceId,
  bool yes = false,
  String? use,
  String? skip,
  bool again = false,
}) async {
  // Not build/flutter_perf: report clears that, and --skip/--use and the backup must outlive it.
  final String out = '${config.root}/build/flutter_perf_screens';
  final File saved = File('$out/screens.json');
  final Shell shell = Shell(config.root, '$out/logs');
  Map<String, Object?> found;
  if ((use != null || skip != null || yes) && saved.existsSync() && !again) {
    found = asMap(jsonDecode(saved.readAsStringSync()));
    stdout.writeln(
      'flutter_perf: using the screens found last time (--again to look again)',
    );
  } else {
    final Timings? timings = await _timings(config, shell, deviceId);
    if (timings == null) return 1;
    found = await timings.explore();
    if (found['error'] case final Object e) {
      stderr.writeln('flutter_perf: $e');
      return 1;
    }
    saved
      ..createSync(recursive: true)
      ..writeAsStringSync(const JsonEncoder.withIndent('  ').convert(found));
  }
  final List<ScreenChoice> choices = screenChoices(
    found,
    appWidgetClasses(config),
    config.root,
  );
  _show(choices, found);
  final List<ScreenChoice> testable = choices
      .where((ScreenChoice c) => c.testable)
      .toList();
  if (testable.isEmpty) {
    stdout.writeln(
      'flutter_perf: nothing to measure - no lists and no screens opened on top. Check scroll.steps reaches the app\'s main screen.',
    );
    return 1;
  }
  List<ScreenChoice> chosen;
  if (yes || use != null || skip != null) {
    chosen = pick(choices, use: use, skip: skip);
  } else if (stdin.hasTerminal) {
    stdout.write(
      '\nTest all ${testable.length}? Press Enter, or type the numbers to leave out (e.g. 3 5): ',
    );
    final String? answer = stdin.readLineSync();
    // No answer at all (input closed) is not a yes.
    if (answer == null) {
      stdout.writeln('\nNothing written.');
      return 0;
    }
    chosen = pick(choices, skip: answer);
  } else {
    stdout.writeln(
      '\nNothing written. Choose with: flutter_perf screens --yes (all), --skip 3,5 or --use 1,2,4',
    );
    return 0;
  }
  if (chosen.isEmpty) {
    stdout.writeln('flutter_perf: nothing chosen - perf.yaml unchanged');
    return 0;
  }
  final File yaml = File('${config.root}/${PerfConfig.fileName}');
  final String before = yaml.existsSync() ? yaml.readAsStringSync() : '';
  final File backup = File('$out/perf.yaml.before-screens');
  backup
    ..createSync(recursive: true)
    ..writeAsStringSync(before);
  yaml.writeAsStringSync(
    writeScreens(
      before,
      chosen,
      found: <String>{for (final ScreenChoice c in choices) c.name},
    ),
  );
  stdout.writeln(
    '\nflutter_perf: perf.yaml now scrolls ${chosen.where((ScreenChoice c) => c.scroll).length} screen(s) '
    'and checks ${chosen.where((ScreenChoice c) => c.leaks).length} for leaks. '
    'The old one is in build/flutter_perf_screens/perf.yaml.before-screens.\n'
    'Next: flutter_perf report (phone on USB).',
  );
  return 0;
}

Future<Timings?> _timings(
  PerfConfig config,
  Shell shell,
  String? deviceId,
) async {
  final Device? device = await Device.find(shell, id: deviceId);
  if (device == null) {
    stderr.writeln(
      'flutter_perf: no phone plugged in - plug one in by USB to find the app\'s screens',
    );
    return null;
  }
  if (device.ios && device.wireless && deviceId == null) {
    stderr.writeln(
      'flutter_perf: ${device.name.trim()} is on Wi-Fi - plug it in by USB, or pass --device ${device.id}',
    );
    return null;
  }
  return Timings(
    config,
    shell,
    device,
    out: '${config.root}/build/flutter_perf',
  );
}

void _show(List<ScreenChoice> choices, Map<String, Object?> found) {
  stdout.writeln(
    '\nflutter_perf found ${choices.length} screen(s) in ${asNum(found['seconds']) ?? 0} s:\n',
  );
  int n = 0;
  for (final ScreenChoice c in choices) {
    final String why = <String>[
      if (c.scroll) 'has a list',
      if (c.leaks) 'opens and closes',
      if (c.holds.isNotEmpty) 'holds ${c.holds.join(', ')}',
    ].join('; ');
    stdout.writeln(
      c.testable
          ? '  ${'${++n}'.padLeft(2)}  ${c.name.padRight(28)} ${c.tests.padRight(14)} ${c.path}${why.isEmpty ? '' : '   ($why)'}'
          : '      ${c.name.padRight(28)} ${'-'.padRight(14)} ${c.path}   (no list, not opened on top: nothing to measure)',
    );
  }
  final List<Object?> skipped = found['skipped'] is List<Object?>
      ? found['skipped'] as List<Object?>
      : <Object?>[];
  if (skipped.isNotEmpty) {
    stdout.writeln(
      '\nLeft alone, never tapped (explore.never_tap in perf.yaml):',
    );
    for (final Object? s in skipped.take(20)) {
      if (s is List<Object?> && s.length == 3) {
        stdout.writeln(
          '  "${'${s[0]}'.replaceAll('\n', ' ')}" on ${s[1]} - ${s[2]}',
        );
      }
    }
    if (skipped.length > 20)
      stdout.writeln('  ...and ${skipped.length - 20} more');
  }
  if ((asNum(found['unlabeled']) ?? 0) > 0) {
    stdout.writeln(
      '\n${found['unlabeled']} tappable thing(s) had no text or tooltip, so they were not tried. '
      'Giving icon buttons a tooltip lets flutter_perf (and screen readers) reach them.',
    );
  }
  if (found['stopped'] case final Object why) {
    stdout.writeln('\nStopped early: $why.');
  }
}
