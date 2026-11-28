import 'package:flutter_perf/src/config.dart';

/// The one test a phone run installs: perf.yaml's setup steps, then every screen
/// (scroll and memory), then, if [benchmark], the fix benchmark.
String phoneTestFor(
  String entryImport,
  List<ScrollStep> setup,
  List<ScrollScreen> screens, {
  required bool benchmark,
  bool asyncMain = false,
}) => phoneTest
    .replaceAll(
      '__CALL_MAIN__',
      asyncMain ? 'await app.main();' : 'app.main();',
    )
    .replaceAll('__ENTRY__', entryImport)
    .replaceAll('__SETUP__', _steps(setup))
    .replaceAll(
      '__SCREENS__',
      screens.map((ScrollScreen s) => dartString(s.name)).join(', '),
    )
    .replaceAll(
      '__SCREEN_STEPS__',
      screens
          .map((ScrollScreen s) => '<List<String>>[${_steps(s.steps)}]')
          .join(', '),
    )
    .replaceAll('__BENCHMARK__', '$benchmark');

String _steps(List<ScrollStep> steps) => steps
    .map(
      (ScrollStep s) =>
          '<String>[${dartString(s.kind)}, ${dartString(s.target)}, ${dartString(s.value)}]',
    )
    .join(', ');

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
// __ENTRY__, __SETUP__, __SCREENS__, __SCREEN_STEPS__ and __BENCHMARK__ come from perf.yaml.
const String phoneTest = r'''
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '__ENTRY__' as app;

// flutter_perf: opens the app, follows perf.yaml's steps to each screen and flings its biggest
// vertical list while recording frame times and memory; then the fix benchmark.
const List<String> _screens = <String>[__SCREENS__];
const List<List<List<String>>> _screenSteps = <List<List<String>>>[__SCREEN_STEPS__];
const bool _benchmark = __BENCHMARK__;
const int _rows = 1000;

void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  void report(String key, Object? value) {
    binding.reportData = <String, Object?>{...?binding.reportData, key: value};
  }

  testWidgets('flutter_perf scroll', (WidgetTester tester) async {
    // An async main() (loading .env, say) has to finish before the first screen exists.
    __CALL_MAIN__
    await _settle(tester);
    for (final List<String> step in <List<String>>[__SETUP__]) {
      final String? error = await _step(tester, step[0], step[1], step[2]);
      if (error != null) {
        report('scroll_error', error);
        return;
      }
    }
    report('screens', _screens);
    for (int s = 0; s < _screens.length; s++) {
      String? error;
      for (final List<String> step in _screenSteps[s]) {
        error = await _step(tester, step[0], step[1], step[2]);
        if (error != null) break;
      }
      final Finder? list = error == null ? _biggestList(tester) : null;
      if (list == null) {
        report('screen_${s}_error', error ?? 'no vertical list on screen - check its steps in perf.yaml');
        // Later screens start from where this one left off, so stop here.
        break;
      }
      await binding.watchPerformance(() async {
        for (int i = 0; i < 5; i++) {
          await tester.fling(list, const Offset(0, -500), 2500);
          await _settle(tester);
        }
        for (int i = 0; i < 5; i++) {
          await tester.fling(list, const Offset(0, 500), 2500);
          await _settle(tester);
        }
      }, reportKey: 'scroll_$s');
      report('screen_${s}_rss_bytes', ProcessInfo.currentRss);
    }
    // Peak before the benchmark, which decodes a huge photo on purpose.
    report('memory_peak_bytes', ProcessInfo.maxRss);
  });

  final Map<String, Object?> results = <String, Object?>{};

  Future<void> measureList(
    WidgetTester tester,
    String key,
    Widget list,
  ) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    final Stopwatch sw = Stopwatch()..start();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: list)));
    sw.stop();
    await tester.pumpAndSettle();
    final int built = find.byType(ListTile).evaluate().length;

    final Finder scrollable = find.byType(Scrollable).first;
    await binding.watchPerformance(() async {
      for (int i = 0; i < 4; i++) {
        await tester.fling(scrollable, const Offset(0, -600), 3000);
        await tester.pumpAndSettle();
      }
      for (int i = 0; i < 4; i++) {
        await tester.fling(scrollable, const Offset(0, 600), 3000);
        await tester.pumpAndSettle();
      }
    }, reportKey: '${key}_scroll');

    results['${key}_open_ms'] = sw.elapsedMicroseconds / 1000;
    results['${key}_rows_built'] = built;
  }

  if (_benchmark) {
    testWidgets('list: eager Column vs ListView.builder', (
    WidgetTester tester,
  ) async {
    // Warm-up so the first variant doesn't pay for shader/font loading.
    await measureList(tester, 'warmup', const _LazyList());
    await measureList(tester, 'eager', const _EagerList());
    await measureList(tester, 'lazy', const _LazyList());
  });
  }

  if (_benchmark) {
    testWidgets('image: full decode vs decode at drawn size', (
    WidgetTester tester,
  ) async {
    final Uint8List photo = await tester.runAsync(_photoPng) ?? Uint8List(0);

    Future<Map<String, num>> decode(int? targetWidth) async {
      final List<double> times = <double>[];
      int bytes = 0;
      for (int i = 0; i < 6; i++) {
        final Stopwatch sw = Stopwatch()..start();
        final ui.Codec codec =
            await ui.instantiateImageCodec(photo, targetWidth: targetWidth);
        final ui.FrameInfo frame = await codec.getNextFrame();
        sw.stop();
        bytes = frame.image.width * frame.image.height * 4;
        frame.image.dispose();
        codec.dispose();
        if (i > 0) times.add(sw.elapsedMicroseconds / 1000);
      }
      times.sort();
      return <String, num>{
        'decode_ms_median': times[times.length ~/ 2],
        'memory_bytes': bytes,
      };
    }

    // 80 px avatar on a 3x screen = 240 px, which is what AppNetworkImage asks for.
    final Map<String, num>? full = await tester.runAsync(() => decode(null));
    final Map<String, num>? sized = await tester.runAsync(() => decode(240));
    results['image_full'] = full;
    results['image_sized'] = sized;
    results['image_file_bytes'] = photo.length;

    results['build_mode'] = kProfileMode
        ? 'profile'
        : kReleaseMode
            ? 'release'
            : 'debug';
    binding.reportData = <String, Object?>{
      ...?binding.reportData,
      'results': results,
    };
  });
  }
}

Finder? _biggestList(WidgetTester tester) {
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
  return biggest;
}

// One perf.yaml step; returns what went wrong, or null.
Future<String?> _step(WidgetTester tester, String kind, String target, String value) async {
  switch (kind) {
    case 'back':
      for (int i = 0; i < int.parse(value); i++) {
        await tester.binding.handlePopRoute();
        await _settle(tester);
      }
      return null;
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
// A 4000x3000 noisy image, like a phone photo (noise keeps PNG from compressing it away).
Future<Uint8List> _photoPng() async {
  const int w = 4000;
  const int h = 3000;
  final Uint8List pixels = Uint8List(w * h * 4);
  int seed = 7;
  for (int i = 0; i < pixels.length; i += 4) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    pixels[i] = seed & 0xff;
    pixels[i + 1] = (seed >> 8) & 0xff;
    pixels[i + 2] = (seed >> 16) & 0xff;
    pixels[i + 3] = 0xff;
  }
  final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
    pixels,
  );
  final ui.ImageDescriptor descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: w,
    height: h,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  final ui.Codec codec = await descriptor.instantiateCodec();
  final ui.Image image = (await codec.getNextFrame()).image;
  final ByteData? png = await image.toByteData(format: ui.ImageByteFormat.png);
  return png?.buffer.asUint8List() ?? Uint8List(0);
}

class _Row extends StatelessWidget {
  const _Row(this.i);
  final int i;

  @override
  Widget build(BuildContext context) => ListTile(
        leading: CircleAvatar(child: Text('${i % 100}')),
        title: Text('Patient $i'),
        subtitle: Text(i.isEven ? 'female · 1980-01-01' : 'male · 1975-06-15'),
        trailing: const Icon(Icons.chevron_right),
      );
}

class _EagerList extends StatelessWidget {
  const _EagerList();

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        child: Column(
          children: List<Widget>.generate(_rows, (int i) => _Row(i)),
        ),
      );
}

class _LazyList extends StatelessWidget {
  const _LazyList();

  @override
  Widget build(BuildContext context) => ListView.builder(
        itemCount: _rows,
        itemBuilder: (BuildContext context, int i) => _Row(i),
      );
}
''';

const String driver = r'''
import 'dart:convert';
import 'dart:io';

// It comes with integration_test, so the app doesn't need to list it.
// ignore: depend_on_referenced_packages
import 'package:flutter_driver/flutter_driver.dart';
import 'package:integration_test/common.dart';

// flutter_perf: saves what the test reported to build/__NAME__.json even when a test failed
// (integrationDriver drops it then), with the failures, so one app error doesn't lose the run.
Future<void> main() async {
  final FlutterDriver driver = await FlutterDriver.connect();
  final String json = await driver.requestData(null, timeout: const Duration(minutes: 20));
  final Response response = Response.fromJson(json);
  await driver.close();
  final Map<String, Object?> out = <String, Object?>{
    ...?response.data,
    'failures': <String>[
      for (final Failure f in response.failureDetails ?? <Failure>[])
        '${f.methodName}: ${f.details}',
    ],
  };
  final File file = File('build/__NAME__.json');
  await file.create(recursive: true);
  await file.writeAsString(const JsonEncoder.withIndent('  ').convert(out));
  exit(response.allTestsPassed ? 0 : 1);
}
''';
