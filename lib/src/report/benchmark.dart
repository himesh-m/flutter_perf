import 'package:flutter_perf/src/report/format.dart';

/// Rows for "What the fixes are worth" from the benchmark test's report.
List<Map<String, String>> benchmarkRows(Map<String, Object?> data) {
  final Map<String, Object?> r = asMap(data['results']);
  if (r.isEmpty) return <Map<String, String>>[];
  final Map<String, Object?> eager = asMap(data['eager_scroll']);
  final Map<String, Object?> lazy = asMap(data['lazy_scroll']);
  const String p90 = '90th_percentile_frame_build_time_millis';
  final List<(String, num?, num?, String)> rows =
      <(String, num?, num?, String)>[
        (
          'Rows built, 1,000-row list',
          asNum(r['eager_rows_built']),
          asNum(r['lazy_rows_built']),
          'count',
        ),
        (
          'Open a 1,000-row list',
          asNum(r['eager_open_ms']),
          asNum(r['lazy_open_ms']),
          'ms',
        ),
        ('Scroll p90 build time', asNum(eager[p90]), asNum(lazy[p90]), 'ms'),
        (
          'Scroll frames over build budget',
          _missedPct(eager),
          _missedPct(lazy),
          'pct',
        ),
        (
          '4000×3000 photo as an avatar',
          asNum(asMap(r['image_full'])['memory_bytes']),
          asNum(asMap(r['image_sized'])['memory_bytes']),
          'bytes',
        ),
      ];
  return <Map<String, String>>[
    for (final (String label, num? a, num? b, String unit) in rows)
      <String, String>{
        'label': label,
        'without': fmt(a, unit),
        'with': fmt(b, unit),
        'change': delta(a, b, unit),
      },
  ];
}

num? _missedPct(Map<String, Object?> s) {
  final num frames = asNum(s['frame_count']) ?? 0;
  final num? missed = asNum(s['missed_frame_build_budget_count']);
  if (frames == 0 || missed == null) return null;
  return missed / frames * 100;
}
