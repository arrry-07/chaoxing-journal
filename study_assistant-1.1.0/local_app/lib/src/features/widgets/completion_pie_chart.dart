import 'package:flutter/material.dart';

import '../../app/journal.dart';

/// Shared palette and labels for the four statistics status buckets
/// (completed, pending, overdue, unknown) (`UI-016`, `UI-101`).
class CompletionPieChart {
  const CompletionPieChart._();

  static List<Color> colorsFor(JournalPalette journal) => [
        journal.todoGreen,
        journal.accent,
        journal.overdueSky,
        journal.ochre,
      ];

  static const labels = ['已完成', '待完成', '已逾期', '状态待确认'];
}

typedef CourseworkStatsPalette = CompletionPieChart;
