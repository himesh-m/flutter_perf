// Written into the app for a phone run and deleted after; see Timings.
// __ENTRY__ and __TAPS__ are filled in from perf.yaml.
const String scrollTest = r'''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '__ENTRY__' as app;

// flutter_perf: opens the app, taps through perf.yaml's scroll.tap list, then flings the
// biggest vertical list on screen up and down while recording frame times.
void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('flutter_perf scroll', (WidgetTester tester) async {
    app.main();
    await _settle(tester);
    for (final String text in <String>[__TAPS__]) {
      final Finder target = find.text(text);
      if (target.evaluate().isEmpty) {
        binding.reportData = <String, Object?>{'error': 'nothing on screen says "$text" to tap'};
        return;
      }
      await tester.tap(target.first);
      await _settle(tester);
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
      binding.reportData = <String, Object?>{'error': 'no vertical list on the screen the app opens to - set scroll.tap in perf.yaml'};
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
