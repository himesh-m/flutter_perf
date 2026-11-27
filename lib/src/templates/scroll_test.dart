import 'package:flutter_perf/src/config.dart';

/// The scroll test for an app, with perf.yaml's steps filled in.
String scrollTestFor(String entryImport, List<ScrollStep> steps) => scrollTest
    .replaceAll('__ENTRY__', entryImport)
    .replaceAll(
      '__STEPS__',
      steps
          .map(
            (ScrollStep s) =>
                '<String>[${dartString(s.kind)}, ${dartString(s.target)}, ${dartString(s.value)}]',
          )
          .join(', '),
    );

/// [s] as a single-quoted Dart string literal.
String dartString(String s) {
  final String escaped = s
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll(r'$', r'\$')
      .replaceAll('\n', r'\n');
  return "'$escaped'";
}

// Written into the app for a phone run and deleted after; see Timings.
// __ENTRY__ and __STEPS__ are filled in from perf.yaml.
const String scrollTest = r'''
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '__ENTRY__' as app;

// flutter_perf: opens the app, follows perf.yaml's scroll steps (tap, type, wait), then flings the
// biggest vertical list on screen up and down while recording frame times.
void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('flutter_perf scroll', (WidgetTester tester) async {
    app.main();
    await _settle(tester);
    for (final List<String> step in <List<String>>[__STEPS__]) {
      final String? error = await _step(tester, step[0], step[1], step[2]);
      if (error != null) {
        binding.reportData = <String, Object?>{'error': error};
        return;
      }
    }

    Finder? biggest;
    double biggestHeight = 0;
    final Finder lists = find.byWidgetPredicate(
      (Widget w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    );
    for (int i = 0; i < lists.evaluate().length; i++) {
      final Finder f = lists.at(i);
      final double h = tester.getSize(f).height;
      if (h > biggestHeight) {
        biggestHeight = h;
        biggest = f;
      }
    }
    if (biggest == null) {
      binding.reportData = <String, Object?>{'error': 'no vertical list on the screen the app opens to - set scroll.steps in perf.yaml'};
      return;
    }
    final Finder list = biggest;
    await binding.watchPerformance(() async {
      for (int i = 0; i < 5; i++) {
        await tester.fling(list, const Offset(0, -500), 2500);
        await _settle(tester);
      }
      for (int i = 0; i < 5; i++) {
        await tester.fling(list, const Offset(0, 500), 2500);
        await _settle(tester);
      }
    }, reportKey: 'scroll');
  });
}

// One perf.yaml step; returns what went wrong, or null.
Future<String?> _step(WidgetTester tester, String kind, String target, String value) async {
  switch (kind) {
    case 'wait':
      await tester.pump(Duration(milliseconds: (double.parse(value) * 1000).round()));
      await _settle(tester);
      return null;
    case 'type':
      Finder field = find.byWidgetPredicate(
        (Widget w) =>
            w is TextField &&
            (w.decoration?.labelText == target || w.decoration?.hintText == target),
      );
      if (field.evaluate().isEmpty) {
        field = find.ancestor(of: find.text(target), matching: find.byType(TextField));
      }
      if (field.evaluate().isEmpty) return 'no text field labelled "$target" to type into';
      await tester.enterText(field.first, value);
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await _settle(tester);
      return null;
    default:
      final Finder text = find.text(target);
      if (text.evaluate().isEmpty) return 'nothing on screen says "$target" to tap';
      // The same text can be a title and a button; tap the one inside something tappable.
      Finder hit = text.first;
      for (int i = 0; i < text.evaluate().length; i++) {
        final Finder tappable = find.ancestor(
          of: text.at(i),
          matching: find.byWidgetPredicate(
            (Widget w) => w is InkResponse || w is CupertinoButton,
          ),
        );
        if (tappable.evaluate().isNotEmpty) {
          hit = text.at(i);
          break;
        }
      }
      await tester.ensureVisible(hit);
      await tester.tap(hit);
      await _settle(tester);
      return null;
  }
}

// Screens with endless animations never settle, so give up waiting after 5 seconds.
Future<void> _settle(WidgetTester tester) async {
  try {
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );
  } on FlutterError {
    await tester.pump(const Duration(milliseconds: 500));
  }
}
''';

const String driver = r'''
import 'package:integration_test/integration_test_driver.dart';

// flutter_perf: saves what the test reports to build/__NAME__.json.
Future<void> main() => integrationDriver(
      responseDataCallback: (Map<String, dynamic>? data) async {
        if (data != null) await writeResponseData(data, testOutputFilename: '__NAME__');
      },
    );
''';
