import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';
import 'package:study_assistant_mobile/src/services/reminder_health.dart';

import 'core_test_fakes.dart' as f;

Future<void> showTechnicalInfo(WidgetTester tester) async {
  if (find.textContaining('原生作业截止事件').evaluate().isNotEmpty) return;
  final title = find.text('技术信息');
  if (title.evaluate().isEmpty) {
    try {
      await tester.scrollUntilVisible(title, 200);
    } on StateError {
      await tester.scrollUntilVisible(title, -200);
    }
  }
  await tester.ensureVisible(title);
  await tester.pumpAndSettle();
  await tester.tap(title);
  await tester.pumpAndSettle();
}

class InspectableNotifications extends f.Notifications {
  @override
  Future<bool> isLegacyAssignmentMigrationComplete() async => true;
}

class ThrowingHealthNotifications extends f.Notifications {
  @override
  Future<ReminderHealth> inspectHealth() async =>
      throw StateError('synthetic health inspection failure');
}

class PendingRecoveryNotifications extends f.Notifications {
  final recoveryStarted = Completer<void>();
  final recoveryFinish = Completer<void>();
  bool failAfterFinish = false;

  @override
  Future<ReminderHealth> inspectHealth() async =>
      const ReminderHealth(scheduleRecoveryPending: true);

  @override
  Future<void> recoverPendingSchedules() async {
    recoveryStarted.complete();
    await recoveryFinish.future;
    if (failAfterFinish) throw StateError('synthetic recovery failure');
  }
}

class CountingHealthNotifications extends InspectableNotifications {
  int inspections = 0;

  @override
  Future<ReminderHealth> inspectHealth() async {
    inspections++;
    return const ReminderHealth(
      notifications: true,
      exact: true,
    );
  }
}

BackgroundReminderHealth nativeHealth({
  bool notificationListenerEnabled = true,
  bool notificationListenerGranted = true,
  int pendingDeadlineCount = 0,
  int pendingNewCount = 0,
  bool baselineCompleted = true,
}) =>
    BackgroundReminderHealth(
      backgroundEnabled: true,
      intervalMinutes: 60,
      newAssignmentReminderEnabled: true,
      notificationListenerEnabled: notificationListenerEnabled,
      notificationListenerGranted: notificationListenerGranted,
      nextCheckAt: null,
      pendingNewCount: pendingNewCount,
      pendingDeadlineCount: pendingDeadlineCount,
      baselineCompleted: baselineCompleted,
      pendingSignalCount: 0,
      migrationPending: false,
      lastFailure: null,
    );

Map<String, Object?> channelRow(String id, String name, int importance) => {
      'id': id,
      'name': name,
      'description': '',
      'groupId': null,
      'showBadge': true,
      'importance': importance,
      'sound': null,
      'playSound': false,
      'enableLights': false,
      'enableVibration': false,
      'vibrationPattern': null,
      'ledColor': 0,
      'audioAttributesUsage': 5,
    };
