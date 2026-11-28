import 'dart:convert';
import 'dart:io';

/// [v] in its unit: kb and bytes as MB/KB, mb as MB, ms as ms or s, pct as %.
String fmt(num? v, String unit) {
  if (v == null) return '-';
  return switch (unit) {
    'kb' => '${(v / 1024).toStringAsFixed(1)} MB',
    'bytes' =>
      v >= 1000000
          ? '${(v / 1000000).toStringAsFixed(1)} MB'
          : '${(v / 1000).toStringAsFixed(0)} KB',
    'ms' =>
      v >= 1000
          ? '${(v / 1000).toStringAsFixed(2)} s'
          : '${v.toStringAsFixed(v < 1 ? 2 : 1)} ms',
    'pct' => '${v.toStringAsFixed(1)}%',
    'mb' => '${v.toStringAsFixed(0)} MB',
    _ => v.round().toString(),
  };
}

/// The change from [was] to [now], with its percentage; under 0.5% is noise, shown as "same".
String delta(num? was, num? now, String unit) {
  if (was == null || now == null) return '-';
  final num d = now - was;
  if (d == 0 || (was != 0 && unit != 'pct' && (d / was).abs() < 0.005))
    return 'same';
  final String sign = d > 0 ? '+' : '−';
  final String abs = unit == 'pct'
      ? '${d.abs().toStringAsFixed(1)} pts'
      : fmt(d.abs(), unit);
  final String pct = was == 0 || unit == 'pct'
      ? ''
      : ' ($sign${(d.abs() / was * 100).toStringAsFixed(0)}%)';
  return '$sign$abs$pct';
}

String signed(int d) => d > 0 ? '▲ $d' : (d < 0 ? '▼ ${-d}' : '± 0');

Map<String, Object?> readJson(String? path) {
  if (path == null || !File(path).existsSync()) return <String, Object?>{};
  try {
    return asMap(jsonDecode(File(path).readAsStringSync()));
  } on FormatException {
    return <String, Object?>{};
  }
}

void writeJson(String path, Object? value) => File(
  path,
).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(value));

Map<String, Object?> asMap(Object? v) =>
    v is Map<String, Object?> ? v : <String, Object?>{};

num? asNum(Object? v) => v is num ? v : null;
