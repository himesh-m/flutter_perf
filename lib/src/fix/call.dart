import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

/// A constructor call as the unresolved parser sees it: `Column(...)` and `Image.network(...)`
/// parse as method invocations, `const Column(...)` as an instance creation.
class PerfCall {
  PerfCall(this.node, this.type, this.ctor, this.args);

  final Expression node;
  final String type;
  final String? ctor;
  final ArgumentList args;

  static PerfCall? of(AstNode n) {
    if (n is InstanceCreationExpression) {
      return PerfCall(
        n,
        n.constructorName.type.name.lexeme,
        n.constructorName.name?.name,
        n.argumentList,
      );
    }
    if (n is MethodInvocation) {
      final Expression? t = n.target;
      final String name = n.methodName.name;
      if (t == null && _isType(name))
        return PerfCall(n, name, null, n.argumentList);
      if (t is SimpleIdentifier && _isType(t.name))
        return PerfCall(n, t.name, name, n.argumentList);
    }
    return null;
  }

  static bool _isType(String name) =>
      name.isNotEmpty && name[0] == name[0].toUpperCase() && name[0] != '_';

  List<Expression> get positional => <Expression>[
    for (final Argument a in args.arguments)
      if (a is! NamedArgument) a.argumentExpression,
  ];

  Map<String, Expression> get named => <String, Expression>{
    for (final Argument a in args.arguments)
      if (a is NamedArgument) a.name.lexeme: a.argumentExpression,
  };
}

class _Finder extends RecursiveAstVisitor<void> {
  final List<PerfCall> calls = <PerfCall>[];

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (PerfCall.of(node) case final PerfCall c) calls.add(c);
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (PerfCall.of(node) case final PerfCall c) calls.add(c);
    super.visitInstanceCreationExpression(node);
  }
}

/// Every constructor-like call in [unit], outermost first.
List<PerfCall> findCalls(CompilationUnit unit) {
  final _Finder finder = _Finder();
  unit.accept(finder);
  return finder.calls;
}

/// The nearest constructor-like call around [c], within the same function.
PerfCall? parentCall(PerfCall c) {
  AstNode? n = c.node.parent;
  while (n != null && n is! FunctionBody) {
    final PerfCall? p = PerfCall.of(n);
    if (p != null) return p;
    n = n.parent;
  }
  return null;
}

/// The source text of [node].
String src(String source, AstNode? node) =>
    node == null ? '' : source.substring(node.offset, node.end);
