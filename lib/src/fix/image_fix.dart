import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/fix/call.dart';
import 'package:flutter_perf/src/fix/edit.dart';

const String fullSizeImageRule = 'full_size_image';

// Decode at 3x the drawn size: sharp on every phone screen, a fraction of a full photo.
const int _scale = 3;

/// A remote image decoded at the file's full size instead of the size it is drawn.
bool isFullSizeImage(PerfCall c) {
  final Map<String, Expression> n = c.named;
  if (c.type == 'Image' && c.ctor == 'network') {
    return !n.containsKey('cacheWidth') && !n.containsKey('cacheHeight');
  }
  if (c.type == 'CachedNetworkImage' && c.ctor == null) {
    return !n.containsKey('memCacheWidth') && !n.containsKey('memCacheHeight');
  }
  if (c.type == 'NetworkImage' && c.ctor == null) {
    final PerfCall? p = parentCall(c);
    return p == null || p.type != 'ResizeImage';
  }
  return false;
}

/// The rewrite for a full-size image, or why there isn't one. With [widget] set, `Image.network`
/// becomes the app's own sized-image widget; otherwise it gets a cache size from its width or height.
(PerfEdit?, String?) imageEdit(PerfCall c, String source, ImageWidget? widget) {
  if (!isFullSizeImage(c)) return (null, null);
  if (c.type == 'NetworkImage') {
    return (
      null,
      'NetworkImage is an image provider; wrap it as ResizeImage(NetworkImage(url), width: <px>)',
    );
  }
  final Map<String, Expression> named = c.named;
  if (widget != null && c.type == 'Image' && c.positional.length == 1) {
    final List<String> other = named.keys
        .where((String k) => !widget.params.contains(k))
        .toList();
    if (other.isEmpty) {
      final String args = <String>[
        '${widget.urlParam}: ${src(source, c.positional.single)}',
        for (final MapEntry<String, Expression> e in named.entries)
          '${e.key}: ${src(source, e.value)}',
      ].join(', ');
      return (
        PerfEdit(
          fullSizeImageRule,
          c.node.offset,
          c.node.end,
          '${widget.className}($args,)',
          'Image.network → ${widget.className}, so it decodes at the drawn size',
        ),
        null,
      );
    }
  }
  final bool cached = c.type == 'CachedNetworkImage';
  for (final String side in <String>['width', 'height']) {
    final num? drawn = _number(named[side]);
    if (drawn == null) continue;
    final String param = cached
        ? 'memCache${_cap(side)}'
        : 'cache${_cap(side)}';
    final int px = (drawn * _scale).ceil();
    // Keep the call's own style: a one-line call stays one line; a call with one
    // argument per line gets the new one on its own line, indented like the last.
    final Argument last = c.args.arguments.last;
    final int afterLast = last.end;
    final int comma = source.indexOf(',', afterLast);
    final bool trailing = comma >= 0 && comma < c.args.rightParenthesis.offset;
    final int at = trailing ? comma + 1 : afterLast;
    final int lineStart = source.lastIndexOf('\n', last.offset) + 1;
    final String indent =
        RegExp(r'^\s*').firstMatch(source.substring(lineStart))?.group(0) ?? '';
    final String insert = trailing ? '\n$indent$param: $px,' : ', $param: $px';
    return (
      PerfEdit(
        fullSizeImageRule,
        c.node.offset,
        c.node.end,
        source.substring(c.node.offset, at) +
            insert +
            source.substring(at, c.node.end),
        '${c.type}${cached ? '' : '.network'} gets $param: $px, so it decodes at ${_scale}x its drawn $side',
        reformat: false,
      ),
      null,
    );
  }
  return (
    null,
    'it has no number for width or height, so the drawn size is unknown - give it one, '
        'or set ${cached ? 'memCacheWidth' : 'cacheWidth'} yourself',
  );
}

/// [text] with `import '<import>';` added in order, if it isn't there yet.
String withImport(String text, String import) {
  final String line = "import '$import';";
  if (import.isEmpty || text.contains(line)) return text;
  final List<RegExpMatch> imports = RegExp(
    r"^import '[^']+';\s*$",
    multiLine: true,
  ).allMatches(text).toList();
  for (final RegExpMatch m in imports) {
    final String existing = m.group(0)?.trim() ?? '';
    if (existing.startsWith("import 'package:") &&
        existing.compareTo(line) > 0) {
      return text.replaceRange(m.start, m.start, '$line\n');
    }
  }
  final int at = imports.isEmpty ? 0 : imports.last.end;
  return text.replaceRange(at, at, imports.isEmpty ? '$line\n' : '\n$line');
}

num? _number(Expression? e) => switch (e) {
  IntegerLiteral(:final int? value) => value,
  DoubleLiteral(:final double value) => value,
  _ => null,
};

String _cap(String s) => '${s[0].toUpperCase()}${s.substring(1)}';
