import 'package:flutter/foundation.dart';

/// Immutable read-only projection of reminder health, subsystem warning
/// buckets, history readiness, and privacy cleanup status owned by
/// `ReminderController`.
@immutable
class ReminderHealthView {
  ReminderHealthView({
    this.backgroundWarning,
    List<String> serviceWarnings = const <String>[],
    List<String> manualSaveWarnings = const <String>[],
    bool? hasAnyWarningBuckets,
    this.reminderHistoryReady = false,
    this.reminderHistoryGeneration = 0,
    this.notificationPrivacyPending = false,
  }) : serviceWarnings = List<String>.unmodifiable(serviceWarnings),
       manualSaveWarnings = List<String>.unmodifiable(manualSaveWarnings),
       hasAnyWarningBuckets =
           hasAnyWarningBuckets ?? serviceWarnings.isNotEmpty;

  const ReminderHealthView._()
    : backgroundWarning = null,
      serviceWarnings = const <String>[],
      manualSaveWarnings = const <String>[],
      hasAnyWarningBuckets = false,
      reminderHistoryReady = false,
      reminderHistoryGeneration = 0,
      notificationPrivacyPending = false;

  static const ReminderHealthView empty = ReminderHealthView._();

  final String? backgroundWarning;
  final List<String> serviceWarnings;
  final List<String> manualSaveWarnings;
  final bool hasAnyWarningBuckets;
  final bool reminderHistoryReady;
  final int reminderHistoryGeneration;
  final bool notificationPrivacyPending;

  @override
  bool operator ==(Object other) =>
      other is ReminderHealthView &&
      other.backgroundWarning == backgroundWarning &&
      listEquals(other.serviceWarnings, serviceWarnings) &&
      listEquals(other.manualSaveWarnings, manualSaveWarnings) &&
      other.hasAnyWarningBuckets == hasAnyWarningBuckets &&
      other.reminderHistoryReady == reminderHistoryReady &&
      other.reminderHistoryGeneration == reminderHistoryGeneration &&
      other.notificationPrivacyPending == notificationPrivacyPending;

  @override
  int get hashCode => Object.hash(
    backgroundWarning,
    Object.hashAll(serviceWarnings),
    Object.hashAll(manualSaveWarnings),
    hasAnyWarningBuckets,
    reminderHistoryReady,
    reminderHistoryGeneration,
    notificationPrivacyPending,
  );
}
