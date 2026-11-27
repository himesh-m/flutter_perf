/// A text replacement the fixer will make, with the rule it fixes.
class PerfEdit {
  const PerfEdit(
    this.rule,
    this.offset,
    this.end,
    this.replacement,
    this.description, {
    this.reformat = true,
  });

  final String rule;
  final int offset;
  final int end;
  final String replacement;
  final String description;

  /// Lay the replacement out with dart format; false for a plain insertion into existing code.
  final bool reformat;
}
