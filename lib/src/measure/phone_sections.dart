import 'package:flutter_perf/src/report/format.dart';
import 'package:flutter_perf/src/report/scorecard.dart';

/// Turns the DevTools-style data a phone run reported (CPU samples, transitions, idle
/// rebuilds, leaks, network) into report sections and metrics.
class PhoneSections {
  PhoneSections(this.data, this.package, this.yours);

  final Map<String, Object?> data;
  final String package;

  /// Widget classes declared in lib/, with their files.
  final Map<String, String> yours;

  List<String> get _screens => <String>[
    for (final Object? n in _list(data['screens'])) '$n',
  ];

  List<String> get _leakNames => <String>[
    for (final Object? n in _list(data['leaks'])) '$n',
  ];

  List<ReportSection> build(Map<String, num> metrics) {
    if (asNum(data['first_screen_ms']) case final num ms) {
      metrics['first_screen_ms'] = ms;
    }
    return <ReportSection>[
      ?_cpu('Where CPU time goes: app start', data['cpu_start']),
      for (final (int i, String name) in _screens.indexed)
        ?_cpu('Where CPU time goes: scrolling $name', data['cpu_$i']),
      ?_transitions(),
      ?_idle(),
      ?_leaks(metrics),
      ?_network(),
    ];
  }

  /// lib/ path for a script of this app, or null for anyone else's.
  String? _libPath(String url) {
    if (url.startsWith('package:$package/')) {
      return 'lib/${url.substring('package:$package/'.length)}';
    }
    final int i = url.indexOf('/$package/lib/');
    return i < 0 ? null : url.substring(i + '/$package/'.length);
  }

  ReportSection? _cpu(String title, Object? raw) {
    final Map<String, Object?> cpu = asMap(raw);
    if (cpu.isEmpty) return null;
    if (cpu['error'] case final Object e) {
      return ReportSection(
        title,
        const <String>['Problem'],
        <List<String>>[
          <String>['No CPU samples: $e'],
        ],
      );
    }
    final List<List<Object?>> app = _rows(cpu['app']);
    final List<List<Object?>> top = _rows(cpu['top']);
    if (app.isEmpty && top.isEmpty) return null;
    final Set<String> shown = <String>{};
    final List<List<String>> rows = <List<String>>[];
    void add(List<Object?> r, bool mine) {
      final String key = '${r[0]}|${r[1]}';
      if (!shown.add(key)) return;
      rows.add(<String>[
        '`${r[0]}`',
        mine ? '`${_libPath('${r[1]}')}`' : _short('${r[1]}'),
        (asNum(r[2]) ?? 0) == 0 ? '-' : fmt((asNum(r[2]) ?? 0) / 1000, 'ms'),
        fmt((asNum(r[3]) ?? 0) / 1000, 'ms'),
      ]);
    }

    for (final List<Object?> r in app.take(10)) {
      add(r, true);
    }
    for (final List<Object?> r in top.take(6)) {
      add(r, _libPath('${r[1]}') != null);
    }
    return ReportSection(
      title,
      const <String>['Function', 'Where', 'Self', 'Total (with calls)'],
      rows,
      note:
          'From the CPU samples the VM keeps in profile mode, as DevTools\' CPU profiler (bottom up). '
          'Your code first (a `lib/` path), by total time; then the busiest functions overall. Engine and VM-internal frames are hidden, as in DevTools. '
          '${asNum(cpu['samples']) ?? 0} samples over ${fmt((asNum(cpu['window_us']) ?? 0) / 1000, 'ms')}.',
    );
  }

  ReportSection? _transitions() {
    final List<List<String>> rows = <List<String>>[
      for (final (int i, String name) in _screens.indexed)
        ?_frames('Opening $name', data['open_$i']),
      for (final (int i, String name) in _leakNames.indexed)
        ?_frames('Opening and closing $name', data['cycle_$i']),
    ];
    if (rows.isEmpty) return null;
    return ReportSection(
      'Page transitions',
      const <String>[
        'Steps',
        'Frames',
        'p90 build',
        'p90 raster',
        'Worst frame',
        'Janky',
      ],
      rows,
      note:
          'Frames while perf.yaml\'s steps tap and go back, page animations included. A worst frame over 16 ms is a visible stutter.',
    );
  }

  List<String>? _frames(String name, Object? raw) {
    final Map<String, Object?> s = asMap(raw);
    final num frames = asNum(s['frame_count']) ?? 0;
    if (frames == 0) return null;
    final num jank =
        ((asNum(s['missed_frame_build_budget_count']) ?? 0) +
            (asNum(s['missed_frame_rasterizer_budget_count']) ?? 0)) /
        frames *
        100;
    final num worst = <num>[
      asNum(s['worst_frame_build_time_millis']) ?? 0,
      asNum(s['worst_frame_rasterizer_time_millis']) ?? 0,
    ].reduce((num a, num b) => a > b ? a : b);
    return <String>[
      name,
      '$frames',
      fmt(asNum(s['90th_percentile_frame_build_time_millis']), 'ms'),
      fmt(asNum(s['90th_percentile_frame_rasterizer_time_millis']), 'ms'),
      fmt(worst, 'ms'),
      fmt(jank, 'pct'),
    ];
  }

  ReportSection? _idle() {
    final List<List<String>> rows = <List<String>>[];
    for (final (int i, String name) in _screens.indexed) {
      final Map<String, Object?> idle = asMap(data['idle_$i']);
      final num? frames = asNum(idle['frames']);
      if (frames == null) continue;
      final List<List<Object?>> widgets = _rows(idle['widgets']);
      rows.add(<String>[
        name,
        '$frames',
        if (frames == 0)
          'none - nothing redrew'
        else
          <String>[
            for (final List<Object?> w in widgets.take(5))
              '`${w[0]}`${yours['${w[0]}'] == null ? '' : ' (${yours['${w[0]}']})'} ×${w[2]}',
          ].join(', '),
      ]);
    }
    if (rows.isEmpty) return null;
    return ReportSection(
      'Rebuilds while nothing was touched',
      const <String>['Screen', 'Frames in 2 s', 'Widgets rebuilt'],
      rows,
      note:
          'An idle screen should draw nothing. A spinner or a running animation explains some frames; '
          'otherwise a timer, stream or setState is rebuilding these widgets for no reason, which costs battery.',
    );
  }

  ReportSection? _leaks(Map<String, num> metrics) {
    final List<List<String>> rows = <List<String>>[];
    bool ran = false;
    for (final (int i, String name) in _leakNames.indexed) {
      final Map<String, Object?> leak = asMap(data['leak_$i']);
      if (leak['error'] case final Object e) {
        rows.add(<String>[name, '-', '-', 'not checked: $e']);
        continue;
      }
      if (leak['grew'] == null) continue;
      ran = true;
      for (final List<Object?> g in _rows(leak['grew'])) {
        final List<String> id = '${g[0]}'.split('|');
        final String cls = id.first;
        final String file = id.length > 1 ? (_libPath(id[1]) ?? id[1]) : '';
        rows.add(<String>[
          name,
          '`$cls`',
          '`$file`',
          '+${g[1]} after 5 closes',
        ]);
      }
    }
    if (!ran && rows.isEmpty) return null;
    if (ran) {
      metrics['leaks'] = rows.where((List<String> r) => r[1] != '-').length;
    }
    return ReportSection(
      'Leaks: what stays alive after a screen closes',
      const <String>['Screen', 'Class', 'File', 'Instances'],
      rows.isEmpty
          ? <List<String>>[
              <String>['all', '-', '-', 'nothing of yours left behind'],
            ]
          : rows,
      note:
          'Each screen is closed and reopened 5 times with perf.yaml\'s `leaks:` steps, then memory is '
          'garbage-collected and counted, as DevTools\' memory diff. A class that gains an instance per close is held by '
          'something that outlives the screen: an undisposed controller, an open subscription, a timer, a global list.',
    );
  }

  ReportSection? _network() {
    final List<List<Object?>> calls = _rows(data['http']);
    if (calls.isEmpty) return null;
    final Map<String, List<List<Object?>>> byAddress =
        <String, List<List<Object?>>>{};
    for (final List<Object?> c in calls) {
      final String path = '${c[1]}'
          .replaceAllMapped(
            RegExp(r'/(\d+|[0-9a-f-]{16,})(?=/|$)'),
            (Match m) => '/:id',
          )
          // Files from one folder (icons, images) are one row, not one per file.
          .replaceAllMapped(
            RegExp(
              r'/[^/]+\.(png|jpe?g|webp|gif|svg|json|mp4)$',
              caseSensitive: false,
            ),
            (Match m) => '/*.${m[1]?.toLowerCase()}',
          );
      byAddress.putIfAbsent('${c[0]} $path', () => <List<Object?>>[]).add(c);
    }
    final List<List<String>> rows = <List<String>>[];
    for (final MapEntry<String, List<List<Object?>>> e in byAddress.entries) {
      final List<num> ms = <num>[
        for (final List<Object?> c in e.value)
          if ((asNum(c[3]) ?? -1) >= 0) asNum(c[3]) ?? 0,
      ]..sort();
      // The same call (address and query) made again is data the app already had.
      final Map<String, int> same = <String, int>{};
      for (final List<Object?> c in e.value) {
        same.update('${c[1]}|${c[6]}', (int n) => n + 1, ifAbsent: () => 1);
      }
      final int repeats = same.values.fold(0, (int a, int n) => a + n - 1);
      final int failed = e.value
          .where(
            (List<Object?> c) =>
                (asNum(c[2]) ?? 0) >= 400 || (asNum(c[2]) ?? 0) == 0,
          )
          .length;
      final num bytes = e.value.fold<num>(
        0,
        (num a, List<Object?> c) =>
            a + ((asNum(c[4]) ?? 0) > 0 ? asNum(c[4]) ?? 0 : 0),
      );
      rows.add(<String>[
        '`${e.key}`',
        '${e.value.length}',
        repeats == 0 ? '' : '$repeats',
        failed == 0 ? '' : '$failed',
        ms.isEmpty ? '-' : _ms(ms[ms.length ~/ 2]),
        ms.isEmpty ? '-' : _ms(ms.last),
        bytes == 0 ? '-' : fmt(bytes, 'bytes'),
      ]);
    }
    rows.sort(
      (List<String> a, List<String> b) =>
          int.parse(b[1]).compareTo(int.parse(a[1])),
    );
    return ReportSection(
      'Network calls during the run',
      const <String>[
        'Call',
        'Times',
        'Repeats',
        'Failed',
        'Median',
        'Slowest',
        'Received',
      ],
      rows.take(15).toList(),
      note:
          'From dart:io\'s HTTP log, as DevTools\' Network tab (covers Dio and package:http). Repeats are the same '
          'address and query fetched again: cache it or fetch once. Query strings are never saved.',
    );
  }

  // A cached response takes no measurable time.
  static String _ms(num ms) => ms < 1 ? '< 1 ms' : fmt(ms, 'ms');

  static String _short(String url) {
    if (url.startsWith('package:')) {
      return url.substring(8).split('/').first;
    }
    if (url.startsWith('dart:')) return url;
    return url.isEmpty ? 'engine' : url.split('/').last;
  }

  static List<Object?> _list(Object? v) => v is List<Object?> ? v : <Object?>[];

  static List<List<Object?>> _rows(Object? v) => <List<Object?>>[
    for (final Object? r in _list(v))
      if (r is List<Object?>) r,
  ];
}
