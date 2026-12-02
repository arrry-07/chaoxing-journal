import 'package:flutter/material.dart';

import '../../app/journal.dart';
import '../../services/deadline_urgency_policy.dart';

/// Left bar color for a home timeline card.
///
/// Urgency tiers still come only from [DeadlineUrgencyPolicy]; this maps the
/// remaining cases so every open card carries a bar: overdue uses the graphite
/// overdue tone, everything else that is still open uses a neutral rule tone.
/// Finished (or otherwise inactive) cards return null and draw no bar.
Color? homeCardBarColor(
  JournalPalette journal, {
  required DeadlineUrgencyTier tier,
  required bool active,
  required bool overdue,
}) {
  switch (tier) {
    case DeadlineUrgencyTier.withinThreeDays:
      return journal.urgencySoonBar;
    case DeadlineUrgencyTier.withinTwoWeeks:
      return journal.urgencyUpcomingBar;
    case DeadlineUrgencyTier.none:
      if (!active) return null;
      return overdue ? journal.overdueSky : journal.ruleStrong;
  }
}
