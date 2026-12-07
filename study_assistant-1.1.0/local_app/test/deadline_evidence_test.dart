import 'package:flutter_test/flutter_test.dart';
import 'package:chaoxing_client/chaoxing_client.dart';

void main() {
  test(
    'same-work absolute start anchors year only when displayed start matches',
    () {
      final historical = DateTime.utc(2024, 10, 27, 0, 0);
      final e = ChaoxingAssignmentParser.readDetailDeadline(
        '作答时间：10-27 08:00 至 11-05 23:59',
        startedAt: historical,
      );
      expect(e.deadlineAt!.toUtc(), DateTime.utc(2024, 11, 5, 15, 59));
      final mismatch = ChaoxingAssignmentParser.readDetailDeadline(
        '作答时间：10-28 08:00 至 11-05 23:59',
        startedAt: historical,
      );
      expect(mismatch.missingYear, isTrue);
      expect(mismatch.deadlineAt, isNull);
      final cross = ChaoxingAssignmentParser.readDetailDeadline(
        '作答时间：12-31 08:00 至 01-01 23:59',
        startedAt: DateTime.utc(2025, 12, 31),
      );
      expect(cross.deadlineAt!.toUtc(), DateTime.utc(2026, 1, 1, 15, 59));
      final alone = ChaoxingAssignmentParser.readDetailDeadline(
        '截止时间：11-05 23:59',
        startedAt: historical,
      );
      expect(alone.deadlineAt, isNull);
    },
  );
  test(
    'details distinguish exact dates, no-limit, ambiguous years and invalid dates',
    () {
      for (final body in [
        '截止时间：不限',
        '作答时间：2026-11-04 08:00 至 无截止时间',
        '<b>截止时间</b><span>长期有效</span>',
      ]) {
        final e = ChaoxingAssignmentParser.readDetailDeadline(body);
        expect(e.noLimit, isTrue);
        expect(e.deadlineAt, isNull);
      }
      final cross = ChaoxingAssignmentParser.readDetailDeadline(
        '作答时间：2026年12月30日 08:00 至 01月02日 23:59',
      );
      expect(cross.deadlineAt!.toUtc(), DateTime.utc(2027, 1, 2, 15, 59));
      final noYear = ChaoxingAssignmentParser.readDetailDeadline(
        '作答时间：11-04 08:00 至 11-09 23:59',
      );
      expect(noYear.missingYear, isTrue);
      expect(noYear.rawText, '11-09 23:59');
      expect(noYear.deadlineAt, isNull);
      for (final body in [
        '截止时间：2026-02-30 23:59',
        '<script>var text="截止时间：不限";</script>',
        '作业说明：剩余2天',
        '发布时间：2026-11-09 23:59',
      ]) {
        final e = ChaoxingAssignmentParser.readDetailDeadline(body);
        expect(e.deadlineAt, isNull);
        expect(e.noLimit, isFalse);
      }
    },
  );
  test('yearless full-width start matches the same-work anchor', () {
    final startedAt = DateTime.utc(2024, 10, 27);
    final evidence = ChaoxingAssignmentParser.readDetailDeadline(
      '作答时间：10-27 08：00 至 11-05 23：59',
      startedAt: startedAt,
      now: DateTime.utc(2026, 11, 22),
    );
    expect(evidence.deadlineAt?.toUtc(), DateTime.utc(2024, 11, 5, 15, 59));
    expect(evidence.availableFromAt?.toUtc(), startedAt);
    expect(evidence.startEvidenceConflict, isFalse);
    expect(evidence.missingYear, isFalse);
  });

  test('late non-leap-year start can anchor the following leap day', () {
    final evidence = ChaoxingAssignmentParser.readDetailDeadline(
      '作答时间：2027-12-20 08:00 至 02-29 23:59',
      now: DateTime.utc(2027, 12, 21),
    );
    expect(evidence.deadlineAt?.toUtc(), DateTime.utc(2028, 2, 29, 15, 59));
    expect(evidence.missingYear, isFalse);
  });

  test('early non-leap-year start does not roll over to the next leap day', () {
    final evidence = ChaoxingAssignmentParser.readDetailDeadline(
      '作答时间：2027-01-10 08:00 至 02-29 23:59',
      now: DateTime.utc(2027, 1, 11),
    );
    expect(evidence.availableFromAt?.toUtc(), DateTime.utc(2027, 1, 10));
    expect(evidence.deadlineAt, isNull);
  });

  test('work list reads full-width deadline separators through seconds', () {
    final items = ChaoxingAssignmentParser.parseWorkHtml(
      '''
<div class="work-item" data-id="work-1">
  <a href="/work/123">需求分析报告</a>
  <span>截止时间：2026-11-05 23：59：12</span>
</div>
''',
      fallbackCourseName: '课程',
      sourcePrefix: 'course-1',
      baseUri: Uri.parse('https://mooc1-api.chaoxing.com'),
      now: DateTime.utc(2026, 11, 1),
    );
    expect(
      items.single.deadlineAt?.toUtc(),
      DateTime.utc(2026, 11, 5, 15, 59, 12),
    );
  });

  test('details keep a trustworthy start independently from the deadline', () {
    final startOnly = ChaoxingAssignmentParser.readDetailDeadline(
      '开始时间：2026-11-17 00:00',
    );
    expect(startOnly.availableFromAt!.toUtc(), DateTime.utc(2026, 11, 16, 16));
    expect(startOnly.availableFromText, '2026-11-17 00:00');
    expect(startOnly.deadlineAt, isNull);
    expect(startOnly.noLimit, isFalse);
    expect(startOnly.startOnly, isTrue);

    final unlimited = ChaoxingAssignmentParser.readDetailDeadline(
      '开始时间：2026-11-17 00:00\n作答时间：不限',
    );
    expect(unlimited.availableFromAt!.toUtc(), DateTime.utc(2026, 11, 16, 16));
    expect(unlimited.noLimit, isTrue);
    expect(unlimited.startOnly, isFalse);

    final yearless = ChaoxingAssignmentParser.readDetailDeadline(
      '作业尚未开放\n开始时间：11月17日 00:00',
    );
    expect(yearless.availableFromAt, isNull);
    expect(yearless.availableFromText, '11月17日 00:00');
    expect(yearless.notOpen, isTrue);
    expect(yearless.startOnly, isFalse);

    final explicitDeadline = ChaoxingAssignmentParser.readDetailDeadline(
      '开始时间：2026-11-17 00:00\n截止时间：',
    );
    expect(explicitDeadline.startOnly, isFalse);

    final anchoredOnly = ChaoxingAssignmentParser.readDetailDeadline(
      '',
      startedAt: DateTime.utc(2026, 11, 16, 16),
    );
    expect(anchoredOnly.availableFromAt, isNotNull);
    expect(anchoredOnly.startOnly, isFalse);
  });
  test('a start that contradicts the same work anchor is not trusted', () {
    final evidence = ChaoxingAssignmentParser.readDetailDeadline(
      '开始时间：10-28 08:00',
      startedAt: DateTime.utc(2024, 10, 27),
    );
    expect(evidence.availableFromAt, isNull);
    expect(evidence.availableFromText, '10-28 08:00');
    expect(evidence.startEvidenceConflict, isTrue);
  });
  test('a conflicting absolute start cannot anchor a yearless deadline', () {
    final evidence = ChaoxingAssignmentParser.readDetailDeadline(
      '开始时间：2024-10-28 08:00\n截止时间：11-05 23:59',
      startedAt: DateTime.utc(2024, 10, 27),
    );
    expect(evidence.startEvidenceConflict, isTrue);
    expect(evidence.missingYear, isTrue);
    expect(evidence.deadlineAt, isNull);
  });
}
