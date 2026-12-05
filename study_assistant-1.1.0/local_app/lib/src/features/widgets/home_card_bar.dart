import 'package:flutter/material.dart';

import '../../app/journal.dart';
import '../../services/deadline_urgency_policy.dart';

/// Left slim edge-hugging bookmark ribbon color (`Override 2`: `2.0 / 3.0 / 1.5`).
///
/// Solid《纸墨·轻陶》semantic accent for urgent/exam/todo/pinned/14d/overdue;
/// returns `null` (renders nothing) for far-future (>14d), unpinned undated,
/// and completed items.
Color? homeCardBarColor(
  JournalPalette journal, {
  required DeadlineUrgencyTier tier,
  required bool active,
  required bool overdue,
  bool isExam = false,
  bool isTodo = false,
  bool isPinned = false,
}) {
  if (!active) return null;
  if (overdue) return journal.overdueBar;
  if (isPinned) {
    if (isExam) return journal.examOrange;
    if (isTodo) return journal.todoGreen;
    return journal.cardEmphasisBar;
  }
  if (tier == DeadlineUrgencyTier.none) return null;
  if (tier == DeadlineUrgencyTier.withinThreeDays) {
    return isExam ? journal.examOrange : journal.urgencySoonBar;
  }
  if (isExam) return journal.examOrange;
  if (isTodo) return journal.todoGreen;
  return journal.urgencyUpcomingBar;
}
