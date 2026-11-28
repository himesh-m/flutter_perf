import 'dart:convert';
import 'dart:io';

/// The report page for [report] (a scorecard json) and the earlier [runs] on this machine.
String renderHtml(
  Map<String, Object?> report,
  List<Map<String, Object?>> runs,
) => _page(report, _map(report['view']), runs);

/// The saved runs in [dir], oldest first.
List<Map<String, Object?>> readHistory(String dir) => _history(dir);

String _page(
  Map<String, Object?> report,
  Map<String, Object?> view,
  List<Map<String, Object?>> runs,
) {
  final Object? now = view['now'];
  final Object? before = view['before'];
  final String change = now is int && before is int
      ? (now == before
            ? 'same as baseline'
            : '${now > before ? '▲' : '▼'} ${(now - before).abs()} vs baseline')
      : 'no baseline';
  final String tone = now is int && before is int && now < before
      ? 'bad'
      : (now is int && now < 100 ? 'warn' : 'good');
  final StringBuffer b = StringBuffer()
    ..write(_head)
    ..write(
      '<main class="wrap"><header><p class="eyebrow">Performance scorecard'
      ' · ${_e(report['branch'])} · ${_e(report['commit'])}</p>'
      '<div class="hero"><b class="score $tone">${now ?? '-'}</b><span>/100</span>'
      '<p><strong class="$tone">${_e(change)}</strong><br>${_e(report['label'])} · '
      '${_e(_date(report['generated']))}'
      '${view['baseline'] == null ? '' : '<br>Baseline ${_e(view['baseline'])}'}</p></div></header>',
    )
    ..write(
      '<section><h2>Scores</h2><div class="scroll"><table><thead><tr>'
      '<th>Aspect</th><th>Baseline</th><th>Now</th><th>Change</th><th>Score</th><th>Budget</th>'
      '</tr></thead><tbody>',
    );
  for (final Map<String, Object?> r in _list(view['rows'])) {
    final int? value = int.tryParse('${r['value']}');
    final String cls = value == null
        ? 'muted'
        : (value == 100 ? 'good' : (value >= 50 ? 'warn' : 'bad'));
    b.write(
      '<tr><td>${_e(r['label'])}</td><td class="n">${_e(r['baseline'])}</td>'
      '<td class="n"><b>${_e(r['now'])}</b></td><td class="n">${_e(r['change'])}</td>'
      '<td class="n"><span class="bar"><i class="$cls" style="width:${value ?? 0}%"></i></span>'
      '<span class="$cls">${_e(r['score'])}</span></td><td class="n">${_e(r['budget'])}</td></tr>',
    );
  }
  b.write('</tbody></table></div></section><section><h2>Can improve</h2>');
  final List<Object?> improve = view['improve'] is List<Object?>
      ? view['improve'] as List<Object?>
      : <Object?>[];
  b.write(
    improve.isEmpty
        ? '<p class="good">Nothing over budget.</p>'
        : '<ul>${improve.map((Object? i) => '<li>${_md(i)}</li>').join()}</ul>',
  );
  final Object? missing = view['missing'];
  if (missing is List<Object?> && missing.isNotEmpty) {
    b.write(
      '<p class="muted">Not measured in this run: ${_e(missing.join(', '))}.</p>',
    );
  }
  b.write('</section>');

  final List<Map<String, Object?>> bench = _list(view['benchmark']);
  if (bench.isNotEmpty) {
    b.write(
      '<section><h2>What the fixes are worth</h2><div class="scroll"><table><thead><tr>'
      '<th>Pattern</th><th>Without fix</th><th>With fix</th><th>Change</th></tr></thead><tbody>',
    );
    for (final Map<String, Object?> r in bench) {
      b.write(
        '<tr><td>${_e(r['label'])}</td><td class="n">${_e(r['without'])}</td>'
        '<td class="n"><b>${_e(r['with'])}</b></td><td class="n good">${_e(r['change'])}</td></tr>',
      );
    }
    b.write('</tbody></table></div></section>');
  }

  for (final Map<String, Object?> sec in _list(view['sections'])) {
    final List<Object?> cols = sec['columns'] is List<Object?>
        ? sec['columns'] as List<Object?>
        : <Object?>[];
    final List<Object?> rows = sec['rows'] is List<Object?>
        ? sec['rows'] as List<Object?>
        : <Object?>[];
    b.write(
      '<section><h2>${_e(sec['title'])}</h2>'
      '${'${sec['note'] ?? ''}'.isEmpty ? '' : '<p class="muted">${_md(sec['note'])}</p>'}'
      '<div class="scroll"><table><thead><tr>'
      '${cols.map((Object? c) => '<th>${_e(c)}</th>').join()}</tr></thead><tbody>',
    );
    for (final Object? row in rows) {
      final List<Object?> cells = row is List<Object?> ? row : <Object?>[];
      b.write(
        '<tr>${cells.indexed.map(((int, Object?) c) => c.$1 == 0 ? '<td>${_md(c.$2)}</td>' : '<td class="n">${_e(c.$2)}</td>').join()}</tr>',
      );
    }
    b.write('</tbody></table></div></section>');
  }

  if (runs.isNotEmpty) {
    b.write(
      '<section><h2>History on this machine</h2>${_trend(runs)}'
      '<div class="scroll"><table><thead><tr><th>When</th><th>Branch</th><th>Commit</th>'
      '<th>Where</th><th>Overall</th></tr></thead><tbody>',
    );
    for (final Map<String, Object?> r in runs.reversed.take(15)) {
      b.write(
        '<tr><td class="n">${_e(_date(r['generated']))}</td><td>${_e(r['branch'] ?? '-')}</td>'
        '<td class="n">${_e(r['commit'])}</td><td>${_e(r['label'])}</td>'
        '<td class="n"><b>${_e(r['overall'])}</b></td></tr>',
      );
    }
    b.write('</tbody></table></div></section>');
  }
  b.write(
    '<footer class="muted">Generated by flutter_perf · budgets in perf.yaml</footer></main>',
  );
  return b.toString();
}

// Overall score per run, oldest to newest, on a fixed 0-100 scale.
String _trend(List<Map<String, Object?>> runs) {
  final List<Map<String, Object?>> last = runs.length > 30
      ? runs.sublist(runs.length - 30)
      : runs;
  if (last.length < 2) return '';
  const double w = 600, h = 120, pad = 28;
  final double step = (w - pad * 2) / (last.length - 1);
  final List<String> points = <String>[];
  for (int i = 0; i < last.length; i++) {
    final Object? o = last[i]['overall'];
    final double v = o is num ? o.toDouble() : 0;
    points.add(
      '${(pad + i * step).toStringAsFixed(1)},'
      '${(h - pad - (h - pad * 2) * v / 100).toStringAsFixed(1)}',
    );
  }
  return '<svg viewBox="0 0 $w $h" class="trend" role="img" aria-label="Overall score per run">'
      '<line x1="$pad" y1="$pad" x2="${w - pad}" y2="$pad" class="grid"/>'
      '<line x1="$pad" y1="${h - pad}" x2="${w - pad}" y2="${h - pad}" class="grid"/>'
      '<text x="${pad - 6}" y="${pad + 4}" text-anchor="end">100</text>'
      '<text x="${pad - 6}" y="${h - pad + 4}" text-anchor="end">0</text>'
      '<polyline points="${points.join(' ')}" class="line"/>'
      '<circle cx="${points.last.split(',').first}" cy="${points.last.split(',').last}" r="4" class="dot"/>'
      '</svg>';
}

List<Map<String, Object?>> _history(String? dir) {
  if (dir == null || !Directory(dir).existsSync()) {
    return <Map<String, Object?>>[];
  }
  final List<File> files =
      Directory(dir)
          .listSync()
          .whereType<File>()
          .where((File f) => f.path.endsWith('.json'))
          .toList()
        ..sort((File a, File b) => a.path.compareTo(b.path));
  return files
      .map((File f) => _read(f.path))
      .where((Map<String, Object?> m) => m.isNotEmpty)
      .toList();
}

String _md(Object? text) => _e(text)
    .replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (Match m) => '<b>${m[1]}</b>')
    .replaceAllMapped(RegExp('`(.+?)`'), (Match m) => '<code>${m[1]}</code>');

String _date(Object? iso) {
  final DateTime? d = iso is String ? DateTime.tryParse(iso)?.toLocal() : null;
  if (d == null) return '-';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

String _e(Object? v) => const HtmlEscape().convert('${v ?? '-'}');

Map<String, Object?> _read(String path) {
  final File f = File(path);
  if (!f.existsSync()) return <String, Object?>{};
  try {
    return _map(jsonDecode(f.readAsStringSync()));
  } on FormatException {
    return <String, Object?>{};
  }
}

Map<String, Object?> _map(Object? v) =>
    v is Map<String, Object?> ? v : <String, Object?>{};

List<Map<String, Object?>> _list(Object? v) => v is List<Object?>
    ? v.whereType<Map<String, Object?>>().toList()
    : <Map<String, Object?>>[];

const String _head =
    '''<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>Performance scorecard</title>
<style>
:root { --bg:#f5f6f8; --surface:#fff; --fg:#151a21; --muted:#5d6674; --line:#dde2e8; --accent:#2f5bd3;
  --good:#1f8a4c; --warn:#b7791f; --bad:#c2412d; --code:#eef1f5; color-scheme: light; }
@media (prefers-color-scheme: dark) { :root { --bg:#0f1217; --surface:#171b22; --fg:#e7eaee; --muted:#99a3b1;
  --line:#2a313b; --accent:#7c9cff; --good:#4cc483; --warn:#e0a84a; --bad:#f07a65; --code:#1e242d; color-scheme: dark; } }
body { margin:0; background:var(--bg); color:var(--fg); font:15px/1.55 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }
.wrap { max-width:900px; margin:0 auto; padding:32px 16px 56px; display:grid; gap:32px; }
h2 { font-size:1.15rem; margin:0 0 10px; }
.eyebrow { margin:0 0 8px; font:600 12px/1 ui-monospace, Menlo, monospace; letter-spacing:.06em; text-transform:uppercase; color:var(--accent); }
.hero { display:flex; flex-wrap:wrap; align-items:baseline; gap:6px 14px; }
.hero .score { font-size:4rem; line-height:1; font-variant-numeric:tabular-nums; }
.hero > span { font-size:1.4rem; color:var(--muted); }
.hero p { margin:0 0 0 12px; color:var(--muted); }
.good { color:var(--good); } .warn { color:var(--warn); } .bad { color:var(--bad); } .muted { color:var(--muted); }
.scroll { overflow-x:auto; background:var(--surface); border:1px solid var(--line); border-radius:10px; }
table { border-collapse:collapse; width:100%; font-variant-numeric:tabular-nums; }
th, td { text-align:left; padding:8px 12px; border-bottom:1px solid var(--line); vertical-align:middle; }
tr:last-child td { border-bottom:0; }
th { font-size:12px; font-weight:600; color:var(--muted); text-transform:uppercase; letter-spacing:.04em; }
td.n { white-space:nowrap; }
.bar { display:inline-block; width:56px; height:6px; border-radius:3px; background:var(--line); margin-right:8px; vertical-align:middle; overflow:hidden; }
.bar i { display:block; height:100%; background:currentColor; }
.bar i.good { background:var(--good); } .bar i.warn { background:var(--warn); } .bar i.bad { background:var(--bad); }
ul { margin:0; padding-left:20px; } li { margin-bottom:6px; }
code { font:13px ui-monospace, Menlo, monospace; background:var(--code); padding:1px 5px; border-radius:4px; }
.trend { width:100%; max-width:600px; display:block; margin-bottom:12px; }
.trend .grid { stroke:var(--line); } .trend .line { fill:none; stroke:var(--accent); stroke-width:2.5; }
.trend .dot { fill:var(--accent); } .trend text { fill:var(--muted); font:11px ui-monospace, Menlo, monospace; }
footer { font-size:13px; }
</style></head><body>''';
