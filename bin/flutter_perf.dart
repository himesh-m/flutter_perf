import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:flutter_perf/src/commands/budgets.dart';
import 'package:flutter_perf/src/commands/ci.dart';
import 'package:flutter_perf/src/commands/clean_assets.dart';
import 'package:flutter_perf/src/commands/compare.dart';
import 'package:flutter_perf/src/commands/devtools.dart';
import 'package:flutter_perf/src/commands/fix.dart';
import 'package:flutter_perf/src/commands/init.dart';
import 'package:flutter_perf/src/commands/report.dart';
import 'package:flutter_perf/src/commands/screens.dart';
import 'package:flutter_perf/src/config.dart';

Future<void> main(List<String> args) async {
  final CommandRunner<int> runner =
      CommandRunner<int>(
          'flutter_perf',
          'Performance scorecard for any Flutter app: size, startup, scrolling and code, scored out of 100.',
        )
        ..addCommand(_Init())
        ..addCommand(_Screens())
        ..addCommand(_Report())
        ..addCommand(_Fix())
        ..addCommand(_Compare())
        ..addCommand(_CleanAssets())
        ..addCommand(_Devtools())
        ..addCommand(_Ci())
        ..addCommand(
          _Simple(
            'budgets',
            'Set size, startup and memory budgets in perf.yaml from the last report.',
            (PerfConfig c) => runBudgets(c, _out),
          ),
        )
        ..addCommand(
          _Simple(
            'baseline',
            'Save the last report as perf_baseline.json, the run later reports compare with.',
            (PerfConfig c) => runBaseline(c, _out),
          ),
        );
  try {
    exitCode = await runner.run(args) ?? 0;
  } on UsageException catch (e) {
    stderr.writeln(e);
    exitCode = 64;
  } on PerfConfigException catch (e) {
    stderr.writeln('flutter_perf: $e');
    exitCode = 2;
  }
}

const String _out = 'build/flutter_perf';

String get _root => Directory.current.path;

void _measureOptions(ArgParser p) {
  p
    ..addFlag(
      'quick',
      negatable: false,
      help: 'Code scan only - no builds, no phone (seconds).',
    )
    ..addOption(
      'device',
      help: 'Device id to use instead of the first plugged-in phone.',
    )
    ..addFlag(
      'phone',
      defaultsTo: true,
      help: 'Measure startup and scroll on a plugged-in phone.',
    )
    ..addFlag(
      'apk',
      defaultsTo: true,
      help: 'Build and measure the Android release APK.',
    )
    ..addFlag(
      'ios',
      defaultsTo: true,
      help: 'Build and measure the iOS app (macOS).',
    )
    ..addOption(
      'baseline',
      help:
          'report.json to compare with, "last" for your previous run, or "none".',
    )
    ..addOption(
      'label',
      help: 'Where the numbers came from, shown in the report.',
    )
    ..addFlag('open', defaultsTo: true, help: 'Open the HTML report when done.')
    ..addFlag(
      'history',
      defaultsTo: true,
      help: 'Save the run to .flutter_perf/history for the trend chart.',
    );
}

ReportOptions _options(ArgResults a) => ReportOptions(
  quick: a.flag('quick'),
  deviceId: a.option('device'),
  device: a.flag('phone'),
  apk: a.flag('apk'),
  ios: a.flag('ios'),
  baseline: a.option('baseline'),
  label: a.option('label'),
  open: a.flag('open'),
  history: a.flag('history'),
  out: _out,
);

class _Init extends Command<int> {
  _Init() {
    argParser
      ..addFlag(
        'hook',
        defaultsTo: true,
        help: 'Add the quick check to the git pre-push hook.',
      )
      ..addFlag(
        'integration-test',
        defaultsTo: true,
        help: 'Add integration_test to dev_dependencies.',
      )
      ..addFlag(
        'overwrite',
        negatable: false,
        help: 'Rewrite perf.yaml and the /perf skill even if they exist.',
      )
      ..addFlag(
        'claude',
        defaultsTo: true,
        help: 'Add the /perf skill for Claude Code (.claude/skills/perf).',
      );
  }

  @override
  String get name => 'init';
  @override
  String get description =>
      'Set this project up: perf.yaml, .gitignore, integration_test, the push check and /perf for Claude Code.';

  @override
  Future<int> run() => runInit(
    _root,
    hook: argResults?.flag('hook') ?? true,
    integrationTest: argResults?.flag('integration-test') ?? true,
    overwrite: argResults?.flag('overwrite') ?? false,
    claude: argResults?.flag('claude') ?? true,
  );
}

class _Report extends Command<int> {
  _Report() {
    _measureOptions(argParser);
    argParser
      ..addFlag(
        'benchmark',
        defaultsTo: true,
        help: 'Run the fix benchmark on the phone.',
      )
      ..addFlag(
        'breakdown',
        defaultsTo: true,
        help: 'Break the APK down by package (one extra build).',
      )
      ..addFlag(
        'trace',
        defaultsTo: true,
        help:
            'DevTools-level detail on a phone run: widget costs, timelines, CPU, idle rebuilds, leaks and network (about 1 min per screen).',
      )
      ..addFlag(
        'fail-on-drop',
        negatable: false,
        help: 'Exit 1 when any score is below the baseline.',
      );
  }

  @override
  String get name => 'report';
  @override
  String get description =>
      'Measure, score out of 100, compare with the baseline and open the HTML report.';

  @override
  Future<int> run() async {
    final ArgResults a =
        argResults ?? (throw UsageException('no arguments', usage));
    final ReportOptions o = _options(a);
    final ReportResult r = await runReport(
      PerfConfig.load(_root),
      ReportOptions(
        quick: o.quick,
        deviceId: o.deviceId,
        device: o.device,
        apk: o.apk,
        ios: o.ios,
        benchmark: a.flag('benchmark'),
        breakdown: a.flag('breakdown'),
        trace: a.flag('trace'),
        baseline: o.baseline,
        label: o.label,
        open: o.open,
        history: o.history,
        out: o.out,
      ),
    );
    if (a.flag('fail-on-drop') && r.card.drops.isNotEmpty) {
      stderr.writeln(
        'flutter_perf: score dropped for ${r.card.drops.join(', ')}',
      );
      return 1;
    }
    return 0;
  }
}

class _Fix extends Command<int> {
  _Fix() {
    _measureOptions(argParser);
    argParser
      ..addFlag(
        'full',
        negatable: false,
        help: 'Measure with the full scorecard instead of --quick.',
      )
      ..addFlag(
        'yes',
        abbr: 'y',
        negatable: false,
        help: 'Apply without asking.',
      )
      ..addFlag(
        'force',
        negatable: false,
        help: 'Allow files with uncommitted changes.',
      )
      ..addFlag(
        'tests',
        defaultsTo: true,
        help: 'Run flutter test as a check after fixing.',
      );
  }

  @override
  String get name => 'fix';
  @override
  String get description =>
      'Plan fixes, apply the automatic ones after a yes, check analyze and tests, show before -> after.';

  @override
  Future<int> run() {
    final ArgResults a =
        argResults ?? (throw UsageException('no arguments', usage));
    final ReportOptions o = _options(a);
    return runFix(
      PerfConfig.load(_root),
      ReportOptions(
        quick: !a.flag('full'),
        deviceId: o.deviceId,
        device: o.device,
        apk: o.apk,
        ios: o.ios,
        baseline: o.baseline,
        open: o.open,
        out: o.out,
      ),
      yes: a.flag('yes'),
      force: a.flag('force'),
      tests: a.flag('tests'),
    );
  }
}

class _Compare extends Command<int> {
  _Compare() {
    _measureOptions(argParser);
  }

  @override
  String get name => 'compare';
  @override
  String get description =>
      'Measure <ref> (a branch, tag or commit) and this checkout the same way, then show before -> after.';
  @override
  String get invocation => 'flutter_perf compare <ref> [options]';

  @override
  Future<int> run() {
    final ArgResults a =
        argResults ?? (throw UsageException('no arguments', usage));
    if (a.rest.length != 1)
      throw UsageException(
        'compare takes one ref, e.g. flutter_perf compare main',
        usage,
      );
    return runCompare(PerfConfig.load(_root), a.rest.single, _options(a));
  }
}

class _Simple extends Command<int> {
  _Simple(this.name, this.description, this.action);

  @override
  final String name;
  @override
  final String description;
  final int Function(PerfConfig) action;

  @override
  Future<int> run() async => action(PerfConfig.load(_root));
}

class _CleanAssets extends Command<int> {
  _CleanAssets() {
    argParser
      ..addFlag(
        'yes',
        abbr: 'y',
        negatable: false,
        help: 'Delete the assets named in --only without asking.',
      )
      ..addMultiOption(
        'only',
        help:
            'With --yes: the asset paths to delete (each must be in the unused list).',
      )
      ..addFlag(
        'force',
        negatable: false,
        help: 'Allow uncommitted changes in pubspec.yaml or the assets.',
      )
      ..addFlag(
        'tests',
        defaultsTo: true,
        help: 'Run flutter test as a check after deleting.',
      );
  }

  @override
  String get name => 'clean-assets';
  @override
  String get description =>
      'List assets nothing refers to, delete the ones you say yes to, and undo it all if the app breaks.';

  @override
  Future<int> run() {
    final ArgResults a =
        argResults ?? (throw UsageException('no arguments', usage));
    return runCleanAssets(
      PerfConfig.load(_root),
      yes: a.flag('yes'),
      only: a.multiOption('only'),
      force: a.flag('force'),
      tests: a.flag('tests'),
    );
  }
}

class _Screens extends Command<int> {
  _Screens() {
    argParser
      ..addOption(
        'device',
        help: 'Device id to use instead of the first plugged-in phone.',
      )
      ..addFlag(
        'yes',
        negatable: false,
        help: 'Test every screen found, without asking.',
      )
      ..addOption(
        'skip',
        help: 'Numbers from the list to leave out, e.g. "3,5".',
      )
      ..addOption(
        'use',
        help: 'Only these numbers from the list, e.g. "1,2,4".',
      )
      ..addFlag(
        'again',
        negatable: false,
        help:
            'Look for screens on the phone again instead of using the last search.',
      );
  }

  @override
  String get name => 'screens';
  @override
  String get description =>
      'Find the app\'s screens on the phone, choose which to test, and write them into perf.yaml.';

  @override
  Future<int> run() => runScreens(
    PerfConfig.load(_root),
    deviceId: argResults?.option('device'),
    yes: argResults?.flag('yes') ?? false,
    skip: argResults?.option('skip'),
    use: argResults?.option('use'),
    again: argResults?.flag('again') ?? false,
  );
}

class _Devtools extends Command<int> {
  _Devtools() {
    argParser.addOption(
      'device',
      help: 'Device id to use instead of the first plugged-in phone.',
    );
  }

  @override
  String get name => 'devtools';
  @override
  String get description =>
      'Run the app in profile mode on the phone, with the report\'s flavor, ready for DevTools.';

  @override
  Future<int> run() => runDevtools(
    PerfConfig.load(_root),
    deviceId: argResults?.option('device'),
  );
}

class _Ci extends Command<int> {
  _Ci() {
    argParser.addFlag(
      'overwrite',
      negatable: false,
      help: 'Rewrite the workflow even if it exists.',
    );
  }

  @override
  String get name => 'ci';
  @override
  String get description =>
      'Add a GitHub Actions workflow that scores each pull request and posts the scorecard on it.';

  @override
  Future<int> run() async =>
      runCi(_root, overwrite: argResults?.flag('overwrite') ?? false);
}
