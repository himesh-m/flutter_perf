import 'dart:io';

import 'package:yaml/yaml.dart';

/// A project's perf.yaml, with defaults for anything left out.
class PerfConfig {
  PerfConfig({
    required this.root,
    required this.package,
    this.flavor,
    this.entry = 'lib/main.dart',
    this.phoneFlavor,
    this.phoneEntry,
    this.scrollSteps = const <ScrollStep>[],
    this.scrollScreens = const <ScrollScreen>[],
    this.leakChecks = const <ScrollScreen>[],
    this.budgets = const <String, num>{},
    this.imageWidget,
    this.exclude = const <String>[],
    this.only = const <String>[],
    this.typesRequired = true,
    this.neverTap = defaultNeverTap,
    this.exploreDepth = 2,
    this.exploreMax = 25,
    this.exploreMinutes = 10,
  });

  /// Reads `<root>/perf.yaml`; a project without one gets the defaults.
  factory PerfConfig.load(String root) {
    final File pubspec = File('$root/pubspec.yaml');
    if (!pubspec.existsSync()) {
      throw PerfConfigException(
        'no pubspec.yaml in $root - run flutter_perf from a Flutter project',
      );
    }
    final Object? spec = loadYaml(pubspec.readAsStringSync());
    final String package = spec is YamlMap ? '${spec['name']}' : 'app';
    final File file = File('$root/$fileName');
    final Object? raw = file.existsSync()
        ? loadYaml(file.readAsStringSync())
        : null;
    final YamlMap yaml = raw is YamlMap ? raw : YamlMap();
    final YamlMap app = _map(yaml['app']);
    final YamlMap scroll = _map(yaml['scroll']);
    final YamlMap image = _map(yaml['image_widget']);
    return PerfConfig(
      root: root,
      package: package,
      flavor: _string(app['flavor']),
      entry: _string(app['entry']) ?? 'lib/main.dart',
      phoneFlavor: _string(app['phone_flavor']),
      phoneEntry: _string(app['phone_entry']),
      scrollSteps: <ScrollStep>[
        for (final String t in _strings(scroll['tap'])) ScrollStep.tap(t),
        ..._steps(scroll['steps']),
      ],
      scrollScreens: _screens(scroll['screens']),
      leakChecks: _screens(yaml['leaks']),
      budgets: <String, num>{
        ...defaultBudgets,
        for (final MapEntry<Object?, Object?> e in _map(
          yaml['budgets'],
        ).entries)
          if (e.value is num) '${e.key}': e.value as num,
      },
      imageWidget: image['class'] == null
          ? null
          : ImageWidget(
              className: '${image['class']}',
              import: '${image['import'] ?? ''}',
              urlParam: _string(image['url_param']) ?? 'url',
              params: _strings(image['params']).isEmpty
                  ? const <String>[
                      'key',
                      'width',
                      'height',
                      'fit',
                      'semanticLabel',
                    ]
                  : _strings(image['params']),
            ),
      exclude: <String>['lib/generated/', ..._strings(yaml['exclude'])],
      only: _strings(yaml['only']),
      typesRequired: _specifiesTypes(root),
      neverTap: <String>{
        ...defaultNeverTap,
        for (final String w in _strings(_map(yaml['explore'])['never_tap']))
          w.toLowerCase().trim(),
      }.toList(),
      exploreDepth: switch (_map(yaml['explore'])['depth']) {
        final int d when d > 0 && d <= 4 => d,
        _ => 2,
      },
      exploreMax: switch (_map(yaml['explore'])['max_screens']) {
        final int m when m > 0 => m,
        _ => 25,
      },
      exploreMinutes: switch (_map(yaml['explore'])['minutes']) {
        final int m when m > 0 && m <= 20 => m,
        _ => 10,
      },
    );
  }

  /// Words that keep `flutter_perf screens` from tapping a button: anything that buys, changes
  /// data, posts, signs out, leaves the app or answers a prompt. perf.yaml's
  /// `explore.never_tap` adds to these.
  static const List<String> defaultNeverTap = <String>[
    'pay',
    'buy',
    'purchase',
    'checkout',
    'check out',
    'place order',
    'order now',
    'subscribe',
    'upgrade',
    'pro',
    'premium',
    'trial',
    'donate',
    'tip',
    'transfer',
    'withdraw',
    'deposit',
    'redeem',
    'delete',
    'remove',
    'clear',
    'reset',
    'erase',
    'deactivate',
    'close account',
    'sign out',
    'sign up',
    'signup',
    'register',
    'create account',
    'continue with',
    'sign in with',
    'log in with',
    'forgot',
    'signout',
    'log out',
    'logout',
    'send',
    'post',
    'submit',
    'publish',
    'share',
    'report',
    'block',
    'unblock',
    'follow',
    'unfollow',
    'like',
    'unlike',
    'favorite',
    'favourite',
    'bookmark',
    'save',
    'add',
    'call',
    'dial',
    'email',
    'sms',
    'invite',
    'rate',
    'review',
    'vote',
    'confirm',
    'accept',
    'decline',
    'approve',
    'reject',
    'apply',
    'book',
    'reserve',
    'upload',
    'download',
    'install',
    'update',
    'allow',
    'deny',
    'camera',
    'photo',
    'gallery',
    'record',
    'location',
    'terms',
    'privacy',
    'policy',
    'website',
    'help',
    'support',
    'contact',
    'feedback',
    'faq',
    'learn more',
    'open',
    'app store',
    'play store',
    'whatsapp',
    'telegram',
    'twitter',
    'facebook',
    'instagram',
    'youtube',
    'linkedin',
    'back',
    'close',
    'cancel',
    'skip',
    'dismiss',
    'done',
    'ok',
    'yes',
    'no',
    'retry',
  ];

  static const String fileName = 'perf.yaml';

  /// Timing and code budgets that hold for most apps; sizes are set per app by `flutter_perf budgets`.
  static const Map<String, num> defaultBudgets = <String, num>{
    'startup_ms': 1500,
    'scroll_p90_build_ms': 8,
    'scroll_p90_raster_ms': 8,
    'jank_pct': 5,
    'first_screen_ms': 2500,
    'leaks': 0,
    'eager_lists': 0,
    'full_size_images': 0,
    'missing_const': 0,
  };

  final String root;
  final String package;
  final String? flavor;
  final String entry;

  /// Flavor and entry for phone runs: often a dev flavor, since release ones may not sign for a test phone.
  final String? phoneFlavor;
  final String? phoneEntry;

  /// What to do, in order, before the first screen is scrolled (a login, say).
  final List<ScrollStep> scrollSteps;

  /// The screens to scroll, each reached by its own steps from where the last one left off.
  final List<ScrollScreen> scrollScreens;

  /// [scrollScreens], or the screen the setup steps end on when none are listed.
  List<ScrollScreen> get screens => scrollScreens.isEmpty
      ? const <ScrollScreen>[ScrollScreen('Main list', <ScrollStep>[])]
      : scrollScreens;

  /// perf.yaml's `leaks:`: steps that close and reopen a screen, repeated to find what stays alive.
  final List<ScrollScreen> leakChecks;

  /// [leakChecks], or every screen whose steps start with `back` (going back and reopening it is a cycle).
  List<ScrollScreen> get leaks => leakChecks.isNotEmpty
      ? leakChecks
      : <ScrollScreen>[
          for (final ScrollScreen s in scrollScreens)
            if (s.steps.isNotEmpty && s.steps.first.kind == 'back') s,
        ];
  final Map<String, num> budgets;
  final ImageWidget? imageWidget;
  final List<String> exclude;

  /// When set, code checks and fix look only under these paths (say, one feature for a demo).
  final List<String> only;

  /// Labels `flutter_perf screens` never taps (whole words, any case).
  final List<String> neverTap;

  /// How many taps deep `flutter_perf screens` goes, and how many screens it stops at.
  final int exploreDepth;
  final int exploreMax;

  /// How long `flutter_perf screens` keeps exploring (1-20 minutes).
  final int exploreMinutes;

  /// analysis_options.yaml turns on always_specify_types.
  final bool typesRequired;

  /// `--flavor x -t entry`, as flutter build / run / drive take them.
  List<String> get targetArgs => <String>[
    if (flavor case final String f) ...<String>['--flavor', f],
    '-t',
    entry,
  ];

  /// `--flavor x -t entry` for phone runs.
  List<String> get phoneTargetArgs => <String>[
    if (phoneFlavorOrDefault case final String f) ...<String>['--flavor', f],
    '-t',
    phoneEntry ?? entry,
  ];

  String? get phoneFlavorOrDefault => phoneFlavor ?? flavor;

  /// The import for the phone entry, as the scroll test imports the app.
  String get entryImport =>
      'package:$package/${(phoneEntry ?? entry).replaceFirst('lib/', '')}';

  /// Whether code checks and fix cover this file. Asset scans read every file regardless,
  /// so an asset used outside [only] is never called unused.
  bool inScope(String relativePath) =>
      !excluded(relativePath) &&
      (only.isEmpty ||
          only.any(
            (String o) => relativePath.startsWith(
              o.replaceAll('**', '').replaceAll('*', ''),
            ),
          ));

  bool excluded(String relativePath) =>
      exclude.any(
        (String e) =>
            relativePath.startsWith(e.replaceAll('**', '').replaceAll('*', '')),
      ) ||
      relativePath.endsWith('.g.dart') ||
      relativePath.endsWith('.freezed.dart') ||
      relativePath.endsWith('.gen.dart') ||
      relativePath.endsWith('.mocks.dart');

  static bool _specifiesTypes(String root) {
    final File f = File('$root/analysis_options.yaml');
    return f.existsSync() &&
        RegExp(
          r'always_specify_types(\s*:\s*true)?\s*$',
          multiLine: true,
        ).hasMatch(f.readAsStringSync());
  }

  static YamlMap _map(Object? v) => v is YamlMap ? v : YamlMap();
  static String? _string(Object? v) => v == null || '$v'.isEmpty ? null : '$v';
  static List<String> _strings(Object? v) => v is YamlList
      ? <String>[for (final Object? x in v) '$x']
      : const <String>[];
}

/// The app's own widget for remote images that decode at the drawn size.
class ImageWidget {
  const ImageWidget({
    required this.className,
    required this.import,
    required this.urlParam,
    required this.params,
  });

  final String className;
  final String import;
  final String urlParam;
  final List<String> params;
}

class PerfConfigException implements Exception {
  PerfConfigException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// One step on the way to the list: tap a text, type into a field found by its label, or wait.
class ScrollStep {
  const ScrollStep.tap(this.target) : kind = 'tap', value = '';

  /// Taps only when the text is on screen: a welcome page or popup that shows sometimes.
  const ScrollStep.tapIf(this.target) : kind = 'tap_if', value = '';

  /// Taps row [n] of the biggest list, so a detail page is reached whatever the rows say.
  ScrollStep.tapRow(int n) : kind = 'tap_row', target = '', value = '$n';

  /// Rebuilds the app from its first screen and runs the setup steps again.
  const ScrollStep.restart() : kind = 'restart', target = '', value = '';
  const ScrollStep.type(this.target, this.value) : kind = 'type';

  /// Types only when the field is on screen: a login a signed-in app skips.
  const ScrollStep.typeIf(this.target, this.value) : kind = 'type_if';
  ScrollStep.wait(num seconds) : kind = 'wait', target = '', value = '$seconds';
  ScrollStep.back(int times) : kind = 'back', target = '', value = '$times';

  final String kind;
  final String target;
  final String value;

  @override
  bool operator ==(Object other) =>
      other is ScrollStep &&
      other.kind == kind &&
      other.target == target &&
      other.value == value;

  @override
  int get hashCode => Object.hash(kind, target, value);

  @override
  String toString() => '$kind($target, $value)';
}

List<ScrollStep> _steps(Object? raw) {
  if (raw == null) return const <ScrollStep>[];
  if (raw is! YamlList) {
    throw PerfConfigException('scroll.steps must be a list');
  }
  final List<ScrollStep> steps = <ScrollStep>[];
  for (final Object? item in raw) {
    final Object? tap = item is YamlMap ? item['tap'] : null;
    final Object? tapIf = item is YamlMap ? item['tap_if'] : null;
    final Object? tapRow = item is YamlMap ? item['tap_row'] : null;
    final Object? restart = item is YamlMap ? item['restart'] : null;
    final Object? type = item is YamlMap ? item['type'] : null;
    final Object? typeIf = item is YamlMap ? item['type_if'] : null;
    final Object? wait = item is YamlMap ? item['wait'] : null;
    final Object? back = item is YamlMap ? item['back'] : null;
    if (item is YamlMap && item.length == 1 && tap != null) {
      steps.add(ScrollStep.tap('$tap'));
    } else if (item is YamlMap && item.length == 1 && tapIf != null) {
      steps.add(ScrollStep.tapIf('$tapIf'));
    } else if (item is YamlMap && item.length == 1 && tapRow is int) {
      steps.add(ScrollStep.tapRow(tapRow));
    } else if (item is YamlMap && item.length == 1 && restart == true) {
      steps.add(const ScrollStep.restart());
    } else if (item is YamlMap && item.length == 1 && type is YamlMap) {
      for (final MapEntry<Object?, Object?> e in type.entries) {
        steps.add(ScrollStep.type('${e.key}', '${e.value ?? ''}'));
      }
    } else if (item is YamlMap && item.length == 1 && typeIf is YamlMap) {
      for (final MapEntry<Object?, Object?> e in typeIf.entries) {
        steps.add(ScrollStep.typeIf('${e.key}', '${e.value ?? ''}'));
      }
    } else if (item is YamlMap && item.length == 1 && wait is num) {
      steps.add(ScrollStep.wait(wait));
    } else if (item is YamlMap && item.length == 1 && back != null) {
      steps.add(ScrollStep.back(back is int ? back : 1));
    } else {
      throw PerfConfigException(
        'scroll steps: "$item" should be {tap: <text>}, {tap_if: <text>}, {type_if: {<field>: <text>}}, {tap_row: <n>}, {restart: true}, {type: {<field label>: <text>}}, '
        '{wait: <seconds>} or {back: <times>}',
      );
    }
  }
  return steps;
}

/// A screen to scroll: its name in the report and the steps that reach it.
class ScrollScreen {
  const ScrollScreen(this.name, this.steps);

  final String name;
  final List<ScrollStep> steps;
}

List<ScrollScreen> _screens(Object? raw) {
  if (raw == null) return const <ScrollScreen>[];
  if (raw is! YamlList)
    throw PerfConfigException('scroll.screens and leaks must be lists');
  return <ScrollScreen>[
    for (final (int i, Object? s) in raw.indexed)
      ScrollScreen(
        s is YamlMap && s['name'] != null ? '${s['name']}' : 'Screen ${i + 1}',
        _steps(s is YamlMap ? s['steps'] : null),
      ),
  ];
}
