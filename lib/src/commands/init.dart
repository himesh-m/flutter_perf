import 'dart:convert';
import 'dart:io';

import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/measure/shell.dart';
import 'package:flutter_perf/src/templates/claude_skill.dart';

/// Sets a project up: perf.yaml from what it finds, .gitignore, integration_test, the push check, /perf.
Future<int> runInit(
  String root, {
  bool hook = true,
  bool integrationTest = true,
  bool overwrite = false,
  bool claude = true,
}) async {
  if (!File('$root/pubspec.yaml').existsSync()) {
    stderr.writeln(
      'flutter_perf: no pubspec.yaml here - run init from a Flutter project',
    );
    return 2;
  }
  final Shell shell = Shell(root, '$root/build/flutter_perf-init');
  final File yaml = File('$root/${PerfConfig.fileName}');
  if (yaml.existsSync() && !overwrite) {
    stdout.writeln(
      'flutter_perf: ${PerfConfig.fileName} already exists - kept (pass --overwrite to redo it)',
    );
  } else {
    final List<String> flavors = _flavors(root);
    final String? flavor = flavors.isEmpty
        ? null
        : flavors.firstWhere(
            (String f) => RegExp(r'^prod').hasMatch(f),
            orElse: () => flavors.first,
          );
    final String entry = _entry(root, flavor);
    // Phone runs need a build the test phone can install; release flavors often can't be signed for it.
    final String? phoneFlavor = flavors
        .where((String f) => RegExp(r'^dev').hasMatch(f))
        .firstOrNull;
    final String? phoneEntry = phoneFlavor == null
        ? null
        : _entry(root, phoneFlavor);
    final (String, String)? widget = _imageWidget(root);
    yaml.writeAsStringSync(
      _template(
        flavor,
        flavors,
        entry,
        widget,
        PerfConfig.load(root).package,
        phoneFlavor,
        phoneEntry,
      ),
    );
    stdout.writeln(
      'flutter_perf: wrote ${PerfConfig.fileName} (flavor: ${flavor ?? 'none'}, entry: $entry'
      '${widget == null ? '' : ', image widget: ${widget.$1}'})',
    );
  }

  final File ignore = File('$root/.gitignore');
  final String ignored = ignore.existsSync() ? ignore.readAsStringSync() : '';
  if (!ignored.contains('.flutter_perf/')) {
    ignore.writeAsStringSync(
      '$ignored${ignored.endsWith('\n') || ignored.isEmpty ? '' : '\n'}'
      '\n# flutter_perf run history (this machine only)\n.flutter_perf/\n',
    );
    stdout.writeln('flutter_perf: added .flutter_perf/ to .gitignore');
  }

  if (integrationTest &&
      !File(
        '$root/pubspec.yaml',
      ).readAsStringSync().contains('integration_test:')) {
    final ProcessResult r = await shell.run('flutter', <String>[
      'pub',
      'add',
      'dev:integration_test:{"sdk":"flutter"}',
    ], log: 'pub-add');
    stdout.writeln(
      r.exitCode == 0
          ? 'flutter_perf: added integration_test to dev_dependencies (the scroll test needs it)'
          : 'flutter_perf: could not add integration_test - add it to dev_dependencies by hand',
    );
  }

  if (hook) await _installHook(root, shell);
  if (claude) {
    _installSkill(root, overwrite);
    _installMcp(root);
  }
  stdout.writeln(
    '''

Next (plug a phone in by USB):
  flutter_perf screens         find the app's screens, choose which to test
  flutter_perf report          measure everything
  flutter_perf budgets         set size and startup budgets from that run
  flutter_perf baseline        save that run as perf_baseline.json and commit it
  flutter_perf fix             fix what can be fixed automatically
  flutter_perf ci              score every pull request on GitHub Actions
  /perf                        in Claude Code: measure, fix everything, show before → after''',
  );
  return 0;
}

List<String> _flavors(String root) {
  final Set<String> found = <String>{};
  for (final String name in <String>['build.gradle', 'build.gradle.kts']) {
    final File f = File('$root/android/app/$name');
    if (!f.existsSync()) continue;
    final String text = f.readAsStringSync();
    final int at = text.indexOf('productFlavors');
    if (at < 0) continue;
    final String block = _braces(text, at);
    found.addAll(
      RegExp(
        r'create\("(\w+)"\)',
      ).allMatches(block).map((RegExpMatch m) => m.group(1) ?? ''),
    );
    found.addAll(
      RegExp(
        r'^\s{8}(\w+)\s*\{',
        multiLine: true,
      ).allMatches(block).map((RegExpMatch m) => m.group(1) ?? ''),
    );
  }
  final Directory schemes = Directory(
    '$root/ios/Runner.xcodeproj/xcshareddata/xcschemes',
  );
  if (found.isEmpty && schemes.existsSync()) {
    found.addAll(
      schemes
          .listSync()
          .map(
            (FileSystemEntity e) =>
                e.uri.pathSegments.last.replaceAll('.xcscheme', ''),
          )
          .where((String s) => s != 'Runner'),
    );
  }
  found.removeWhere(
    (String f) =>
        f.isEmpty ||
        const <String>{'dimension', 'flavorDimensions'}.contains(f),
  );
  return found.toList()..sort();
}

/// The `{ ... }` block that starts after [from].
String _braces(String text, int from) {
  final int open = text.indexOf('{', from);
  if (open < 0) return '';
  int depth = 0;
  for (int i = open; i < text.length; i++) {
    if (text[i] == '{') depth++;
    if (text[i] == '}' && --depth == 0) return text.substring(open, i + 1);
  }
  return text.substring(open);
}

String _entry(String root, String? flavor) {
  if (flavor != null) {
    final Directory lib = Directory('$root/lib');
    final List<String> hits = lib.existsSync()
        ? lib
              .listSync(recursive: true)
              .whereType<File>()
              .map((File f) => f.path.substring(root.length + 1))
              .where(
                (String p) =>
                    p.endsWith('/main_$flavor.dart') ||
                    p == 'lib/main_$flavor.dart',
              )
              .toList()
        : <String>[];
    if (hits.isNotEmpty) return hits.first;
  }
  return 'lib/main.dart';
}

/// A widget in lib/ that already decodes network images at their drawn size: (class, import).
(String, String)? _imageWidget(String root) {
  final Directory lib = Directory('$root/lib');
  if (!lib.existsSync()) return null;
  final String package = PerfConfig.load(root).package;
  for (final File f
      in lib
          .listSync(recursive: true)
          .whereType<File>()
          .where((File f) => f.path.endsWith('.dart'))) {
    final String text = f.readAsStringSync();
    if (!text.contains('Image.network(') ||
        !text.contains('cacheWidth') ||
        !text.contains('required this.url'))
      continue;
    final String? name = RegExp(
      r'class (\w+) extends State(less|ful)Widget',
    ).firstMatch(text)?.group(1);
    if (name != null)
      return (name, 'package:$package/${f.path.substring(root.length + 5)}');
  }
  return null;
}

String _template(
  String? flavor,
  List<String> flavors,
  String entry,
  (String, String)? widget,
  String package,
  String? phoneFlavor,
  String? phoneEntry,
) =>
    '''
# flutter_perf settings - https://github.com/himesh-m/flutter_perf#perfyaml
app:
${flavor == null ? '  # flavor: production' : '  flavor: $flavor   # found: ${flavors.join(', ')}'}
  entry: $entry
${phoneFlavor == null || phoneFlavor == flavor ? '' : '  # Phone runs (startup, scroll) use a build your test phone can install.\n  phone_flavor: $phoneFlavor\n  phone_entry: $phoneEntry\n'}
scroll:
  # Steps, in order, to get past the start (a login, say) before scrolling. Use test
  # credentials only - this file is committed.
  steps: []
  # steps:
  #   - type: {Email: perf@example.com, Password: perf1234}   # fields found by label or hint
  #   - tap: Login                                          # any text on screen
  #   - tap_if: Not now                                     # only if it shows (a popup)
  #   - wait: 2                                             # seconds, e.g. for data to load
  # Lists to scroll: your 2-4 longest, most-used ones (feed, search, chat). Each is reached
  # by its steps from where the last one ended; the worst one sets the score. Without this,
  # the screen the steps above end on is scrolled. Or ask Claude: "also test the Orders list".
  # screens:
  #   - name: Home
  #   - name: Orders
  #     steps: [{tap: Orders}, {wait: 2}]

# Screens opened and closed often (details pages, chat, settings): each is closed and reopened
# 5 times to find what stays alive. A tap matches text or a tooltip; tap_if taps only if shown.
# leaks:
#   - name: Order details
#     steps: [{tap: Order #1}, {back: 1}]

budgets:
  # Sizes in MB - flutter_perf budgets sets them from your first full run.
  # apk_mb:
  # ios_app_mb:
  startup_ms: 1500
  scroll_p90_build_ms: 8
  scroll_p90_raster_ms: 8
  jank_pct: 5
  eager_lists: 0
  full_size_images: 0
  missing_const: 0
  # memory_peak_mb:              # set by flutter_perf budgets

# Your own widget for remote images that decodes at the drawn size; flutter_perf fix swaps
# Image.network for it. Without one, fix adds cacheWidth/cacheHeight instead.
${widget == null ? '''# image_widget:
#   class: AppNetworkImage
#   import: package:$package/widgets/app_network_image.dart
#   url_param: url''' : '''image_widget:
  class: ${widget.$1}
  import: ${widget.$2}
  url_param: url'''}

# Paths under lib/ to skip.
exclude: []

# Code checks and fix look only here, e.g. one feature for a demo. Size, startup, scroll and
# the asset scan still cover the whole app.
# only: [lib/features/home/]
''';

Future<void> _installHook(String root, Shell shell) async {
  final String? custom = await shell.output('git', <String>[
    'config',
    'core.hooksPath',
  ]);
  final String? gitHooks = await shell.output('git', <String>[
    'rev-parse',
    '--git-path',
    'hooks',
  ]);
  if (custom == null && gitHooks == null) {
    stdout.writeln(
      'flutter_perf: not a git repository - no push check installed',
    );
    return;
  }
  final String dir = switch ((custom, gitHooks)) {
    (final String c, _) when c.isNotEmpty => '$root/$c',
    (_, final String g) when g.startsWith('/') => g,
    (_, final String g) => '$root/$g',
    _ => '$root/.git/hooks',
  };
  final File hook = File('$dir/pre-push');
  final String existing = hook.existsSync()
      ? hook.readAsStringSync()
      : '#!/usr/bin/env sh\n';
  if (existing.contains('flutter_perf')) {
    stdout.writeln('flutter_perf: push check already in ${hook.path}');
    return;
  }
  final List<String> lines = existing.trimRight().split('\n');
  final bool endsWithExit = lines.isNotEmpty && lines.last.trim() == 'exit 0';
  if (endsWithExit) lines.removeLast();
  lines.addAll(<String>[
    '',
    '# flutter_perf: stop the push when a performance score drops. Skip once: FLUTTER_PERF_SKIP=1 git push',
    'FP="\$(command -v flutter_perf || echo "\$HOME/.pub-cache/bin/flutter_perf")"',
    r'if [ "${FLUTTER_PERF_SKIP:-0}" != "1" ] && [ -x "$FP" ]; then',
    r'  "$FP" report --quick --no-open --no-history --fail-on-drop || {',
    '    echo "pre-push: a performance score dropped - run flutter_perf fix, or open build/flutter_perf/report.html"',
    '    exit 1',
    '  }',
    'fi',
    if (endsWithExit) 'exit 0',
  ]);
  Directory(dir).createSync(recursive: true);
  hook.writeAsStringSync('${lines.join('\n')}\n');
  await shell.run('chmod', <String>['+x', hook.path]);
  // In a git worktree the hooks folder is the main repository's, outside root.
  stdout.writeln(
    hook.path.startsWith('$root/')
        ? 'flutter_perf: push check added to ${hook.path.substring(root.length + 1)}'
        : 'flutter_perf: push check added to ${hook.path} (shared by every checkout of this repo)',
  );
}

void _installSkill(String root, bool overwrite) {
  final File skill = File('$root/.claude/skills/perf/SKILL.md');
  if (skill.existsSync() && !overwrite) {
    stdout.writeln(
      'flutter_perf: .claude/skills/perf/SKILL.md already exists - kept',
    );
    return;
  }
  skill.parent.createSync(recursive: true);
  skill.writeAsStringSync(claudeSkill.trimLeft());
  stdout.writeln(
    'flutter_perf: added /perf for Claude Code (.claude/skills/perf/SKILL.md - commit it to share)',
  );
}

/// Adds Dart's own MCP server to .mcp.json, so Claude Code can see the running app
/// (widget tree, runtime errors, hot reload) while it fixes what the report found.
void _installMcp(String root) {
  final File file = File('$root/.mcp.json');
  Map<String, Object?> json = <String, Object?>{};
  if (file.existsSync()) {
    try {
      final Object? parsed = jsonDecode(file.readAsStringSync());
      if (parsed is! Map<String, Object?>) throw const FormatException();
      json = parsed;
    } on FormatException {
      stdout.writeln(
        'flutter_perf: .mcp.json is not a JSON object - left alone, no Dart MCP server added',
      );
      return;
    }
  }
  final Object? servers = json['mcpServers'];
  final Map<String, Object?> all = servers is Map<String, Object?>
      ? servers
      : <String, Object?>{};
  if (all.containsKey('dart')) {
    stdout.writeln('flutter_perf: .mcp.json already has a dart server - kept');
    return;
  }
  all['dart'] = <String, Object?>{
    'command': 'dart',
    'args': <String>['mcp-server'],
  };
  json['mcpServers'] = all;
  file.writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(json)}\n',
  );
  stdout.writeln(
    'flutter_perf: added Dart\'s MCP server to .mcp.json - Claude Code asks once before using it',
  );
}
