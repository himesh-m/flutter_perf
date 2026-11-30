import 'package:flutter_perf/src/report/format.dart';

/// One scored aspect of app performance.
class Aspect {
  const Aspect(
    this.id,
    this.label,
    this.unit,
    this.budgetKey,
    this.hint, {
    this.budgetUnitKb = false,
    this.perItem = 25,
  });

  final String id;
  final String label;
  final String unit;
  final String budgetKey;
  final String hint;

  /// Budget given in MB in perf.yaml, value measured in KB.
  final bool budgetUnitKb;

  /// Points each item costs when the budget is 0.
  final int perItem;

  num? budget(Map<String, num> budgets) {
    final num? b = budgets[budgetKey];
    return b == null ? null : (budgetUnitKb ? b * 1024 : b);
  }
}

const List<Aspect> aspects = <Aspect>[
  Aspect(
    'apk_kb',
    'App size: Android APK (arm64)',
    'kb',
    'apk_mb',
    'Check new packages, assets and fonts; flutter build apk --analyze-size shows what is big.',
    budgetUnitKb: true,
  ),
  Aspect(
    'ios_app_kb',
    'App size: iOS app',
    'kb',
    'ios_app_mb',
    'Check new packages, assets and fonts; flutter build ios --analyze-size shows what is big.',
    budgetUnitKb: true,
  ),
  Aspect(
    'startup_ms',
    'Startup to first frame',
    'ms',
    'startup_ms',
    'Move work out of main() and the first screen until after the first frame.',
  ),
  Aspect(
    'first_screen_ms',
    'Startup: main() to the first list on screen',
    'ms',
    'first_screen_ms',
    'What users wait for: shorten splash delays, load the first screen\'s data in parallel, show cached data first.',
  ),
  Aspect(
    'scroll_p90_build_ms',
    'Scroll: p90 build time',
    'ms',
    'scroll_p90_build_ms',
    'Rebuild less per frame: const widgets, smaller rebuild scopes, no work in build().',
  ),
  Aspect(
    'scroll_p90_raster_ms',
    'Scroll: p90 raster time',
    'ms',
    'scroll_p90_raster_ms',
    'Draw less per frame: avoid Opacity, clips and shadows on scrolling rows; size images.',
  ),
  Aspect(
    'jank_pct',
    'Scroll: janky frames',
    'pct',
    'jank_pct',
    'Profile the screen in DevTools and fix the red frames.',
  ),
  Aspect(
    'memory_peak_mb',
    'Memory: peak while scrolling',
    'mb',
    'memory_peak_mb',
    'Size images to their drawn size, dispose controllers, and avoid keeping whole lists of models in memory.',
  ),
  Aspect(
    'leaks',
    'Memory: classes left alive after a screen closes',
    'count',
    'leaks',
    'Each one is kept by something after its screen closed: dispose controllers, cancel subscriptions and timers, close cubits.',
  ),
  Aspect(
    'eager_lists',
    'Code: lists that build every row',
    'count',
    'eager_lists',
    'Use ListView.builder / SliverList; flutter_perf fix rewrites the common shapes.',
  ),
  Aspect(
    'full_size_images',
    'Code: images decoded at full size',
    'count',
    'full_size_images',
    'Decode at the drawn size (cacheWidth / memCacheWidth / ResizeImage); flutter_perf fix adds it where it can.',
  ),
  Aspect(
    'missing_const',
    'Code: widgets that could be const',
    'count',
    'missing_const',
    'A const widget is built once and skipped on rebuilds; flutter_perf fix adds const everywhere it is allowed.',
    perItem: 2,
  ),
];

/// 100 at or under budget, falling in a straight line to 0 at twice the budget; a zero budget
/// costs [perItem] points per item.
int score(num value, num budget, {int perItem = 25}) {
  if (budget <= 0) return (100 - perItem * value).clamp(0, 100).round();
  if (value <= budget) return 100;
  return (100 * (2 - value / budget)).clamp(0, 100).round();
}

int? overall(Map<String, int> scores, Iterable<String> ids) {
  final List<int> picked = <int>[
    for (final String id in ids)
      if (scores[id] case final int s) s,
  ];
  if (picked.isEmpty) return null;
  return (picked.reduce((int a, int b) => a + b) / picked.length).round();
}

/// A scored run: [json] is saved as report.json (and works as a baseline), [markdown] is printed.
class Scorecard {
  Scorecard._(this.json, this.markdown, this.drops);

  factory Scorecard.build({
    required Map<String, num> metrics,
    required Map<String, num> budgets,
    required List<String> findings,
    required List<Map<String, String>> benchmark,
    List<ReportSection> sections = const <ReportSection>[],
    required Map<String, Object?> baseline,
    required String label,
    required String commit,
    required String branch,
  }) {
    final Map<String, Object?> baseMetrics = asMap(baseline['metrics']);
    final Map<String, int> scores = <String, int>{
      for (final Aspect a in aspects)
        if (metrics[a.id] case final num v)
          if (a.budget(budgets) case final num b)
            a.id: score(v, b, perItem: a.perItem),
    };
    final Map<String, int> baseScores = <String, int>{
      for (final MapEntry<String, Object?> e in asMap(
        baseline['scores'],
      ).entries)
        if (e.value case final num v) e.key: v.toInt(),
    };
    final List<String> common = scores.keys
        .where(baseScores.containsKey)
        .toList();
    final int? now = overall(scores, common.isEmpty ? scores.keys : common);
    final int? before = common.isEmpty ? null : overall(baseScores, common);

    final List<Map<String, String>> rows = <Map<String, String>>[
      for (final Aspect a in aspects)
        if (metrics[a.id] case final num v)
          <String, String>{
            'id': a.id,
            'label': a.label,
            'baseline': fmt(asNum(baseMetrics[a.id]), a.unit),
            'now': fmt(v, a.unit),
            'change': delta(asNum(baseMetrics[a.id]), v, a.unit),
            'score': switch ((baseScores[a.id], scores[a.id])) {
              (final int x, final int y) => '$x → $y${y < x ? ' ⚠️' : ''}',
              (null, final int y) => '$y',
              _ => 'no budget',
            },
            'value': '${scores[a.id] ?? ''}',
            'budget': switch (a.budget(budgets)) {
              final num b => '≤ ${fmt(b, a.unit)}',
              null => '-',
            },
          },
    ];
    final List<String> improve = <String>[
      for (final Aspect a in aspects)
        if ((scores[a.id] ?? 100) < 100)
          '**${a.label}** is ${fmt(metrics[a.id], a.unit)}, budget ${fmt(a.budget(budgets), a.unit)}. ${a.hint}',
      for (final String f in findings) '`$f`',
    ];
    final List<String> missing = <String>[
      for (final Aspect a in aspects)
        if (!metrics.containsKey(a.id)) a.label,
    ];
    final Map<String, Object?> json = <String, Object?>{
      'label': label,
      'generated': DateTime.now().toUtc().toIso8601String(),
      'commit': commit,
      'branch': branch,
      'metrics': metrics,
      'scores': scores,
      'overall': overall(scores, scores.keys),
      'view': <String, Object?>{
        'now': now,
        'before': before,
        'baseline': baseline.isEmpty
            ? null
            : '${baseline['commit']} (${baseline['label']})',
        'rows': rows,
        'improve': improve,
        'missing': missing,
        'benchmark': benchmark,
        'sections': <Map<String, Object?>>[
          for (final ReportSection r in sections) r.json,
        ],
      },
    };
    final List<String> drops = common
        .where((String id) => (scores[id] ?? 0) < (baseScores[id] ?? 0))
        .toList();
    return Scorecard._(
      json,
      _markdown(
        json,
        rows,
        improve,
        missing,
        benchmark,
        sections,
        now,
        before,
        baseline,
      ),
      drops,
    );
  }

  final Map<String, Object?> json;
  final String markdown;

  /// Aspects whose score is lower than the baseline's.
  final List<String> drops;

  static String _markdown(
    Map<String, Object?> json,
    List<Map<String, String>> rows,
    List<String> improve,
    List<String> missing,
    List<Map<String, String>> bench,
    List<ReportSection> sections,
    int? now,
    int? before,
    Map<String, Object?> baseline,
  ) {
    final String change = switch ((before, now)) {
      (final int b, final int n) => ' (${signed(n - b)} vs baseline)',
      _ => '',
    };
    final StringBuffer md = StringBuffer()
      ..writeln('## Performance scorecard: ${now ?? '-'}/100$change')
      ..writeln()
      ..writeln(
        '${json['label']} · `${json['commit']}` · ${'${json['generated']}'.substring(0, 16)} UTC'
        '${baseline.isEmpty ? '' : ' · baseline `${baseline['commit']}` (${baseline['label']})'}',
      )
      ..writeln()
      ..writeln('| Aspect | Baseline | Now | Change | Score | Budget |')
      ..writeln('|---|---|---|---|---|---|');
    for (final Map<String, String> r in rows) {
      md.writeln(
        '| ${r['label']} | ${r['baseline']} | ${r['now']} | ${r['change']} | ${r['score']} | ${r['budget']} |',
      );
    }
    md
      ..writeln()
      ..writeln('### Can improve')
      ..writeln(
        improve.isEmpty ? 'Nothing over budget.' : '- ${improve.join('\n- ')}',
      );
    if (missing.isNotEmpty) {
      md
        ..writeln()
        ..writeln('_Not measured in this run: ${missing.join(', ')}._');
    }
    if (bench.isNotEmpty) {
      md
        ..writeln()
        ..writeln('### What the fixes are worth')
        ..writeln()
        ..writeln('| Pattern | Without fix | With fix | Change |')
        ..writeln('|---|---|---|---|');
      for (final Map<String, String> b in bench) {
        md.writeln(
          '| ${b['label']} | ${b['without']} | ${b['with']} | ${b['change']} |',
        );
      }
    }
    for (final ReportSection r in sections) {
      md
        ..writeln()
        ..writeln('### ${r.title}')
        ..writeln()
        ..writeln(r.note.isEmpty ? '' : '${r.note}\n')
        ..writeln('| ${r.columns.join(' | ')} |')
        ..writeln('|${r.columns.map((String _) => '---').join('|')}|');
      for (final List<String> row in r.rows) {
        md.writeln('| ${row.join(' | ')} |');
      }
    }
    return md.toString();
  }
}

/// An extra table in the report: per-screen scroll, the APK breakdown, unused assets.
class ReportSection {
  const ReportSection(this.title, this.columns, this.rows, {this.note = ''});

  final String title;
  final List<String> columns;
  final List<List<String>> rows;
  final String note;

  Map<String, Object?> get json => <String, Object?>{
    'title': title,
    'note': note,
    'columns': columns,
    'rows': rows,
  };
}
