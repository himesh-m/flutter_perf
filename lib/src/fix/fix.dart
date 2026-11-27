/// One code finding, with the automatic fix for it or the reason there is none.
class PerfItem {
  const PerfItem({
    required this.rule,
    required this.line,
    required this.problem,
    this.fix,
    this.reason,
    this.before = '',
    this.after = '',
  });

  final String rule;
  final int line;
  final String problem;

  /// What the automatic fix does; null when it has to be fixed by hand.
  final String? fix;

  /// Why it can't be fixed automatically.
  final String? reason;
  final String before;
  final String after;

  bool get auto => fix != null;

  Map<String, Object?> toJson(String file) => <String, Object?>{
    'file': file,
    'line': line,
    'rule': rule,
    'problem': problem,
    'auto': auto,
    'fix': fix,
    'reason': reason,
  };
}
