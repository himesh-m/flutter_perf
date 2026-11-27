// Written into the app for a phone run and deleted after; see Timings.
const String benchmarkTest = r'''
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

// flutter_perf: the same list and photo measured without and with each fix.
const int _rows = 1000;

void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();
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

  testWidgets('list: eager Column vs ListView.builder', (
    WidgetTester tester,
  ) async {
    // Warm-up so the first variant doesn't pay for shader/font loading.
    await measureList(tester, 'warmup', const _LazyList());
    await measureList(tester, 'eager', const _EagerList());
    await measureList(tester, 'lazy', const _LazyList());
  });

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
