import 'package:flutter_perf/src/report/scorecard.dart';
import 'package:test/test.dart';

void main() {
  test('score is 100 within budget and falls to 0 at twice the budget', () {
    expect(score(25, 30), 100);
    expect(score(33, 30), 90);
    expect(score(60, 30), 0);
    expect(score(0, 0), 100);
    expect(score(1, 0), 75);
    expect(score(5, 0), 0);
    expect(score(10, 0, perItem: 2), 80, reason: 'missing const costs 2 each');
  });

  test(
    'missing const and memory are scored, and sections reach the markdown',
    () {
      final Scorecard card = Scorecard.build(
        metrics: <String, num>{'missing_const': 10, 'memory_peak_mb': 230},
        budgets: <String, num>{'missing_const': 0, 'memory_peak_mb': 200},
        findings: <String>[],
        benchmark: <Map<String, String>>[],
        sections: const <ReportSection>[
          ReportSection(
            'Scroll by screen',
            <String>['Screen', 'p90 build'],
            <List<String>>[
              <String>['Patients', '4.0 ms'],
            ],
          ),
        ],
        baseline: <String, Object?>{},
        label: 'here',
        commit: 'abc',
        branch: 'main',
      );
      expect(card.json['scores'], <String, int>{
        'memory_peak_mb': 85,
        'missing_const': 80,
      });
      expect(
        card.markdown,
        contains('| Memory: peak while scrolling | - | 230 MB |'),
      );
      expect(card.markdown, contains('### Scroll by screen'));
      expect(card.markdown, contains('| Patients | 4.0 ms |'));
    },
  );

  test('overall averages only the aspects both runs measured', () {
    final Scorecard card = Scorecard.build(
      metrics: <String, num>{
        'apk_kb': 15360,
        'eager_lists': 1,
        'startup_ms': 400,
      },
      budgets: <String, num>{
        'apk_mb': 10,
        'eager_lists': 0,
        'startup_ms': 1500,
      },
      findings: <String>['lib/a.dart:3: [eager_list] builds every row'],
      benchmark: <Map<String, String>>[],
      baseline: <String, Object?>{
        'commit': 'abc',
        'label': 'main',
        'metrics': <String, Object?>{'apk_kb': 10240, 'eager_lists': 0},
        'scores': <String, Object?>{'apk_kb': 100, 'eager_lists': 100},
      },
      label: 'test',
      commit: 'def',
      branch: 'feat/x',
    );
    // APK 15 MB on a 10 MB budget scores 50, one eager list 75: overall 63, down 37.
    expect(
      card.markdown,
      contains('Performance scorecard: 63/100 (▼ 37 vs baseline)'),
    );
    expect(
      card.markdown,
      contains(
        '| App size: Android APK (arm64) | 10.0 MB | 15.0 MB | +5.0 MB (+50%) | 100 → 50 ⚠️ | ≤ 10.0 MB |',
      ),
    );
    expect(
      card.markdown,
      contains('`lib/a.dart:3: [eager_list] builds every row`'),
    );
    expect(card.drops, unorderedEquals(<String>['apk_kb', 'eager_lists']));
    expect(card.json['overall'], 75);
  });

  test('a run with nothing over budget lists nothing to improve', () {
    final Scorecard card = Scorecard.build(
      metrics: <String, num>{'eager_lists': 0, 'full_size_images': 0},
      budgets: <String, num>{'eager_lists': 0, 'full_size_images': 0},
      findings: <String>[],
      benchmark: <Map<String, String>>[],
      baseline: <String, Object?>{},
      label: 'test',
      commit: 'def',
      branch: 'main',
    );
    expect(card.markdown, contains('Performance scorecard: 100/100\n'));
    expect(card.markdown, contains('Nothing over budget.'));
    expect(card.drops, isEmpty);
  });
}
