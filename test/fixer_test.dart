import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/fix/fix.dart';
import 'package:flutter_perf/src/fix/fixer.dart';
import 'package:test/test.dart';

void main() {
  String squash(String s) => s.replaceAll(RegExp(r'\s+'), ' ');
  const ImageWidget widget = ImageWidget(
    className: 'AppNetworkImage',
    import: 'package:app/widgets/app_network_image.dart',
    urlParam: 'url',
    params: <String>['key', 'width', 'height', 'fit', 'semanticLabel'],
  );

  group('lists', () {
    final PerfFixer fixer = PerfFixer();

    test('a scrolling Column built with map becomes ListView.builder', () {
      const String source = '''
Widget list(List<Patient> patients) => SingleChildScrollView(
      padding: EdgeInsets.zero,
      child: Column(
        children: patients.map((Patient p) => Text(p.name)).toList(),
      ),
    );
''';
      final PerfItem item = fixer.plan(source).single;
      expect(item.rule, 'eager_list');
      expect(item.auto, isTrue);
      expect(
        squash(fixer.apply(source)),
        contains(
          'ListView.builder( padding: EdgeInsets.zero, itemCount: patients.length, '
          'itemBuilder: (BuildContext context, int index) { final Patient p = patients[index]; '
          'return Text(p.name); }, )',
        ),
      );
    });

    test('ListView of List.generate becomes ListView.builder', () {
      const String source = r'''
Widget list(int n) => ListView(children: List.generate(n, (int i) => Text('$i')));
''';
      expect(
        squash(fixer.apply(source)),
        contains(
          r"ListView.builder( itemCount: n, itemBuilder: (BuildContext context, int i) => Text('$i'), )",
        ),
      );
    });

    test('an untyped row parameter is found but left for a person', () {
      const String source = '''
Widget list(List<Patient> ps) => SingleChildScrollView(
      child: Column(children: ps.map((p) => Text(p.name)).toList()),
    );
''';
      final PerfItem item = fixer.plan(source).single;
      expect(item.auto, isFalse);
      expect(item.reason, contains('typed'));
      expect(fixer.apply(source), source);
    });

    test(
      'an untyped row is rewritten where the project allows untyped locals',
      () {
        const String source = '''
Widget list(List<Patient> ps) => ListView(children: ps.map((p) => Text(p.name)).toList());
''';
        expect(
          squash(PerfFixer(null, false).apply(source)),
          contains('final p = ps[index]; return Text(p.name);'),
        );
      },
    );

    test(
      'a scrolling Row and a scroll view inside a Column are left for a person',
      () {
        const String source = '''
Widget a(List<String> s) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: s.map((String t) => Text(t)).toList()),
    );
Widget b(List<String> s) => Column(children: <Widget>[
      SingleChildScrollView(child: Column(children: s.map((String t) => Text(t)).toList())),
    ]);
''';
        final List<PerfItem> items = PerfFixer().plan(source);
        expect(items.map((PerfItem i) => i.auto), <bool>[false, false]);
        expect(items.first.reason, contains('fixed height'));
        expect(items.last.reason, contains('Expanded'));
      },
    );

    test('a Column with layout arguments is found but not rewritten', () {
      const String source = '''
Widget list(List<Patient> ps) => SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: ps.map((Patient p) => Text(p.name)).toList(),
      ),
    );
''';
      expect(fixer.plan(source).single.reason, contains('crossAxisAlignment'));
    });

    test('a fixed Column of widgets and a lazy list are fine', () {
      const String source = '''
Widget a() => SingleChildScrollView(child: Column(children: <Widget>[Text('a'), Text('b')]));
Widget b(List<String> s) => ListView.builder(itemCount: s.length, itemBuilder: (BuildContext c, int i) => Text(s[i]));
''';
      expect(fixer.plan(source), isEmpty);
    });
  });

  group('images', () {
    test(
      'without an image widget, Image.network gets a cacheWidth from its width',
      () {
        const String source =
            "Widget a(String u) => Image.network(u, width: 40, fit: BoxFit.cover);\n";
        final String out = PerfFixer().apply(source);
        expect(
          squash(out),
          contains(
            'Image.network(u, width: 40, fit: BoxFit.cover, cacheWidth: 120)',
          ),
        );
        expect(PerfFixer().plan(out), isEmpty);
      },
    );

    test(
      'with an image widget, Image.network becomes it and gains the import',
      () {
        const String source = '''
import 'package:flutter/material.dart';

Widget a(String u) => Image.network(u, width: 40);
''';
        final String out = PerfFixer(widget).apply(source);
        expect(
          out,
          contains("import 'package:app/widgets/app_network_image.dart';"),
        );
        expect(squash(out), contains('AppNetworkImage(url: u, width: 40)'));
      },
    );

    test('CachedNetworkImage gets memCacheHeight from its height', () {
      const String source =
          'Widget a(String u) => CachedNetworkImage(imageUrl: u, height: 64.5);\n';
      expect(
        squash(PerfFixer().apply(source)),
        contains('memCacheHeight: 194'),
      );
    });

    test('an image with no drawn size is found but left for a person', () {
      const String source = 'Widget a(String u) => Image.network(u);\n';
      final PerfItem item = PerfFixer().plan(source).single;
      expect(item.rule, 'full_size_image');
      expect(item.reason, contains('width or height'));
    });

    test('NetworkImage gets a hint, and is fine inside ResizeImage', () {
      expect(
        PerfFixer()
            .plan(
              'Widget a(String u) => CircleAvatar(backgroundImage: NetworkImage(u));\n',
            )
            .single
            .reason,
        contains('ResizeImage'),
      );
      expect(
        PerfFixer().plan(
          'Object a(String u) => ResizeImage(NetworkImage(u), width: 120);\n',
        ),
        isEmpty,
      );
    });

    test('images that already have a cache size are fine', () {
      expect(
        PerfFixer().plan(
          'Widget a(String u) => Image.network(u, cacheWidth: 120);\n',
        ),
        isEmpty,
      );
    });
  });
}
