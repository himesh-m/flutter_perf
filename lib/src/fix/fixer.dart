import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:dart_style/dart_style.dart';
import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/fix/call.dart';
import 'package:flutter_perf/src/fix/edit.dart';
import 'package:flutter_perf/src/fix/fix.dart';
import 'package:flutter_perf/src/fix/image_fix.dart';
import 'package:flutter_perf/src/fix/list_fix.dart';

/// Finds lists that build every row and images decoded at full size in one Dart file,
/// plans a fix for each, and applies the ones it can make safely.
class PerfFixer {
  PerfFixer([this.imageWidget, this.typesRequired = true]);

  final ImageWidget? imageWidget;

  /// The project enables always_specify_types, so a rewritten row must keep its type.
  final bool typesRequired;

  static const Map<String, String> problems = <String, String>{
    eagerListRule:
        'This list builds every row up front, including the ones off screen.',
    fullSizeImageRule:
        'This remote image is decoded at the full file size, not the size it is drawn.',
  };

  /// Every finding in [source], each with its fix or the reason it has none.
  List<PerfItem> plan(String source) {
    final CompilationUnit unit = _parse(source);
    return <PerfItem>[
      for (final PerfCall c in findCalls(unit))
        if (_item(c, source, unit) case final PerfItem item) item,
    ];
  }

  /// [source] with every automatic fix applied, one at a time so nested fixes see each other.
  String apply(String source) {
    String text = source;
    for (int guard = 0; guard < 100; guard++) {
      final List<PerfEdit> edits =
          <PerfEdit>[
            for (final PerfCall c in findCalls(_parse(text)))
              if (_edit(c, text).$1 case final PerfEdit e) e,
          ]..sort(
            (PerfEdit a, PerfEdit b) =>
                (a.end - a.offset).compareTo(b.end - b.offset),
          );
      if (edits.isEmpty) break;
      final PerfEdit e = edits.first;
      text = text.replaceRange(
        e.offset,
        e.end,
        e.reformat
            ? _formatted(e.replacement, _indent(text, e.offset))
            : e.replacement,
      );
      if (e.rule == fullSizeImageRule &&
          imageWidget != null &&
          e.replacement.startsWith(imageWidget?.className ?? '')) {
        text = withImport(text, imageWidget?.import ?? '');
      }
    }
    return text;
  }

  PerfItem? _item(PerfCall c, String source, CompilationUnit unit) {
    final String rule;
    if (isEagerList(c)) {
      rule = eagerListRule;
    } else if (isFullSizeImage(c)) {
      rule = fullSizeImageRule;
    } else {
      return null;
    }
    final (PerfEdit? edit, String? reason) = _edit(c, source);
    return PerfItem(
      rule: rule,
      line: unit.lineInfo.getLocation(c.node.offset).lineNumber,
      problem: problems[rule] ?? rule,
      fix: edit?.description,
      reason: edit == null ? (reason ?? 'not a shape the fixer knows') : null,
      before: src(source, c.node),
      after: edit?.replacement ?? '',
    );
  }

  (PerfEdit?, String?) _edit(PerfCall c, String source) {
    if (isEagerList(c))
      return listEdit(c, source, typesRequired: typesRequired);
    if (isFullSizeImage(c)) return imageEdit(c, source, imageWidget);
    return (null, null);
  }

  CompilationUnit _parse(String source) =>
      parseString(content: source, throwIfDiagnostics: false).unit;

  /// [code] laid out by dart format as if it started at [indent], so only the changed code is reformatted.
  String _formatted(String code, String indent) {
    try {
      final String out = DartFormatter(
        languageVersion: DartFormatter.latestLanguageVersion,
        pageWidth: (80 - indent.length).clamp(40, 80),
      ).formatStatement('x = $code;').trim();
      final String body = out.substring(4, out.length - 1);
      return body.split('\n').join('\n$indent');
    } on FormatterException {
      return code;
    }
  }

  String _indent(String text, int offset) {
    final int lineStart = text.lastIndexOf('\n', offset) + 1;
    return RegExp(r'^\s*').firstMatch(text.substring(lineStart))?.group(0) ??
        '';
  }
}
