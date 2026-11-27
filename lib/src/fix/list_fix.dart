import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_perf/src/fix/call.dart';
import 'package:flutter_perf/src/fix/edit.dart';

const String eagerListRule = 'eager_list';

const Set<String> _scrollViews = <String>{
  'SingleChildScrollView',
  'Scrollbar',
  'RefreshIndicator',
};

/// A list built from data that builds every row up front: `ListView(children: ...)`,
/// or a `Column`/`Row` of data under a scroll view.
bool isEagerList(PerfCall c) {
  final Expression? children = c.named['children'];
  if (c.ctor != null || children == null || !_builtFromData(children))
    return false;
  if (c.type == 'ListView') return true;
  if (c.type != 'Column' && c.type != 'Row') return false;
  PerfCall? p = parentCall(c);
  for (int up = 0; p != null && up < 4; up++) {
    if (_scrollViews.contains(p.type)) return true;
    p = parentCall(p);
  }
  return false;
}

/// The `ListView.builder` rewrite for an eager list, or why there isn't one.
(PerfEdit?, String?) listEdit(
  PerfCall c,
  String source, {
  bool typesRequired = true,
}) {
  if (!isEagerList(c)) return (null, null);
  final Expression children = c.named['children'] ?? c.node;
  PerfCall target = c;
  final bool flex = c.type != 'ListView';
  if (flex) {
    // A horizontal ListView needs a fixed height, which a scrolling Row never had.
    if (c.type == 'Row') {
      return (
        null,
        'a horizontal ListView needs a fixed height - wrap it in SizedBox(height: ...) and use ListView.builder',
      );
    }
    final PerfCall? scroll = parentCall(c);
    if (scroll == null ||
        scroll.type != 'SingleChildScrollView' ||
        scroll.named['child'] != c.node) {
      return (
        null,
        'the ${c.type} is not the direct child of a SingleChildScrollView',
      );
    }
    final List<String> layout = c.named.keys
        .where(
          (String k) => k != 'children' && k != 'mainAxisSize' && k != 'key',
        )
        .toList();
    if (layout.isNotEmpty) {
      return (
        null,
        '${c.type} sets ${layout.join(', ')}, which ListView.builder has no equivalent for',
      );
    }
    if (_unboundedHeight(scroll) case final String parent) {
      return (
        null,
        'it sits in a $parent without Expanded, where a ListView has no height limit - wrap it in Expanded first',
      );
    }
    target = scroll;
  }
  final ({String count, String builder})? rows = _rows(
    children,
    source,
    typesRequired,
  );
  if (rows == null) {
    return (
      null,
      typesRequired
          ? 'rows are not built with a typed items.map((T item) => ...).toList() or List.generate'
          : 'rows are not built with items.map((item) => ...).toList() or List.generate',
    );
  }
  final String keep = <String>[
    for (final MapEntry<String, Expression> e in target.named.entries)
      if (e.key != 'children' && e.key != 'child')
        '${e.key}: ${src(source, e.value)}, ',
  ].join();
  return (
    PerfEdit(
      eagerListRule,
      target.node.offset,
      target.node.end,
      'ListView.builder(${keep}itemCount: ${rows.count}, itemBuilder: ${rows.builder},)',
      '${flex ? 'scrolling ${c.type}' : 'ListView(children:)'} → ListView.builder, so only visible rows are built',
    ),
    null,
  );
}

/// `items.map((T item) => row).toList()` or `List.generate(n, (int i) => row)`.
({String count, String builder})? _rows(
  Expression children,
  String source,
  bool typesRequired,
) {
  final PerfCall? call = PerfCall.of(children);
  if (call != null &&
      call.type == 'List' &&
      call.ctor == 'generate' &&
      call.positional.length == 2) {
    final Expression fn = call.positional[1];
    if (fn is! FunctionExpression) return null;
    final FormalParameter? p = fn.parameters?.parameters.singleOrNull;
    if (p is! RegularFormalParameter ||
        p.type?.toSource() != 'int' ||
        p.name == null)
      return null;
    final String body = src(
      source,
      fn.body,
    ).replaceFirst(RegExp(r'^=>\s*'), '=> ');
    return (
      count: src(source, call.positional.first),
      builder: '(BuildContext context, int ${p.name?.lexeme}) $body',
    );
  }
  if (children is! MethodInvocation || children.methodName.name != 'toList')
    return null;
  final Expression? mapped = children.target;
  if (mapped is! MethodInvocation ||
      mapped.methodName.name != 'map' ||
      mapped.argumentList.arguments.length != 1) {
    return null;
  }
  final Expression? items = mapped.target;
  final Expression fn = mapped.argumentList.arguments.single.argumentExpression;
  if (items == null || fn is! FunctionExpression) return null;
  final String list = src(source, items);
  if (!RegExp(r'^[A-Za-z_][\w.]*$').hasMatch(list)) return null;
  final FormalParameter? p = fn.parameters?.parameters.singleOrNull;
  // An untyped row is fine where the project lets locals go untyped (no always_specify_types).
  if (p is! RegularFormalParameter ||
      p.name == null ||
      (p.type == null && typesRequired)) {
    return null;
  }
  final String type = p.type == null ? '' : '${src(source, p.type)} ';
  final String name = p.name?.lexeme ?? '';
  final String index = name == 'index' ? 'i' : 'index';
  final FunctionBody body = fn.body;
  final String statements = body is ExpressionFunctionBody
      ? 'return ${src(source, body.expression)};'
      : src(source, body)
            .trim()
            .replaceFirst(RegExp(r'^\{'), '')
            .replaceFirst(RegExp(r'\}$'), '');
  return (
    count: '$list.length',
    builder:
        '(BuildContext context, int $index) { final $type$name = $list[$index]; $statements }',
  );
}

bool _builtFromData(Expression e) {
  if (e is MethodInvocation) {
    final String m = e.methodName.name;
    if (m == 'map' || m == 'generate' || m == 'expand') return true;
    final Expression? t = e.target;
    return t != null && _builtFromData(t);
  }
  if (e is InstanceCreationExpression)
    return e.constructorName.name?.name == 'generate';
  return e is ListLiteral &&
      e.elements.any(
        (CollectionElement x) =>
            x is ForElement ||
            (x is SpreadElement && _builtFromData(x.expression)),
      );
}

const Set<String> _unbounded = <String>{
  'Column',
  'Flex',
  'Wrap',
  'ListView',
  'SingleChildScrollView',
  'CustomScrollView',
};
const Set<String> _bounded = <String>{
  'Expanded',
  'Flexible',
  'SizedBox',
  'ConstrainedBox',
  'LimitedBox',
  'Container',
};

/// The parent that would give a ListView unlimited height, if the nearest sizing parent is one.
String? _unboundedHeight(PerfCall scroll) {
  PerfCall? p = parentCall(scroll);
  for (int up = 0; p != null && up < 4; up++) {
    if (_bounded.contains(p.type)) return null;
    if (_unbounded.contains(p.type)) return p.type;
    p = parentCall(p);
  }
  return null;
}
