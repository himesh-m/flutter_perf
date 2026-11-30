import 'dart:convert';
import 'dart:io';

/// Writes a GitHub Actions workflow that scores every pull request and posts the scorecard
/// on it. CI runners have no phone, so it covers code and APK size. Returns an exit code.
int runCi(String root, {bool overwrite = false}) {
  final File workflow = File('$root/.github/workflows/flutter_perf.yml');
  if (workflow.existsSync() && !overwrite) {
    stdout.writeln(
      'flutter_perf: ${workflow.path.substring(root.length + 1)} already exists - kept (pass --overwrite to redo it)',
    );
    return 0;
  }
  workflow.parent.createSync(recursive: true);
  workflow.writeAsStringSync(ciWorkflow(_flutterVersion(root)));
  stdout.writeln(
    '''flutter_perf: wrote .github/workflows/flutter_perf.yml

Before it runs:
  1. Add a repository secret FLUTTER_PERF_TOKEN: a GitHub token that can read the flutter_perf repo.
  2. If the build needs gitignored files (.env, key.properties), create them from secrets in the
     "Files the build needs" step.
  3. Commit perf_baseline.json (flutter_perf baseline) so each PR is compared with it.''',
  );
  return 0;
}

/// The Flutter version fvm pins, so CI builds with the same one.
String? _flutterVersion(String root) {
  for (final String name in <String>['.fvmrc', '.fvm/fvm_config.json']) {
    final File f = File('$root/$name');
    if (!f.existsSync()) continue;
    try {
      final Object? json = jsonDecode(f.readAsStringSync());
      if (json is Map<String, Object?>) {
        final Object? v = json['flutter'] ?? json['flutterSdkVersion'];
        if (v is String && RegExp(r'^\d+\.\d+\.\d+').hasMatch(v)) return v;
      }
    } on FormatException {
      // Not JSON; fall back to the stable channel.
    }
  }
  return null;
}

String ciWorkflow(String? flutterVersion) =>
    '''
# flutter_perf: scores every pull request and posts the scorecard on it.
# CI runners have no phone, so this covers code checks and APK size; run
# flutter_perf report with a phone plugged in for startup, scroll and memory.
name: flutter_perf

on:
  pull_request:

permissions:
  contents: read
  pull-requests: write

jobs:
  perf:
    runs-on: ubuntu-latest
    timeout-minutes: 40
    steps:
      - uses: actions/checkout@v4

      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: "17"

      - uses: subosito/flutter-action@v2
        with:
${flutterVersion == null ? '          channel: stable' : '          flutter-version: "$flutterVersion"'}
          cache: true

      - name: Install flutter_perf
        env:
          TOKEN: \${{ secrets.FLUTTER_PERF_TOKEN }}
        run: |
          dart pub global activate --source git "https://x-access-token:\$TOKEN@github.com/himesh-m/flutter_perf.git"
          echo "\$HOME/.pub-cache/bin" >> "\$GITHUB_PATH"

      - name: Files the build needs
        run: |
          # Create gitignored files the build needs from secrets, for example:
          # echo "\${{ secrets.ENV_PRODUCTION }}" > .env.production
          true

      - run: flutter pub get

      - name: Score
        id: score
        continue-on-error: true
        run: |
          B=perf_baseline.json
          [ -f "\$B" ] || B=none
          flutter_perf report --no-phone --no-ios --no-open --no-history \\
            --baseline "\$B" --label "PR #\${{ github.event.pull_request.number }}" --fail-on-drop

      - name: Post the scorecard
        if: always() && hashFiles('build/flutter_perf/report.md') != ''
        env:
          GH_TOKEN: \${{ github.token }}
          PR: \${{ github.event.pull_request.number }}
        run: |
          gh pr comment "\$PR" --edit-last --body-file build/flutter_perf/report.md \\
            || gh pr comment "\$PR" --body-file build/flutter_perf/report.md

      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: flutter_perf-report
          path: build/flutter_perf

      - name: Fail when a score dropped
        if: steps.score.outcome == 'failure'
        run: exit 1
''';
