class BackgroundCheckSettings {
  const BackgroundCheckSettings({
    required this.enabled,
    required this.intervalMinutes,
    required this.notificationListenerEnabled,
    required this.newAssignmentReminderEnabled,
    required this.migratedFromLegacy,
  });

  final bool enabled;
  final int intervalMinutes;
  final bool notificationListenerEnabled;
  final bool newAssignmentReminderEnabled;
  final bool migratedFromLegacy;

  BackgroundCheckSettings copyWith({
    bool? enabled,
    int? intervalMinutes,
    bool? notificationListenerEnabled,
    bool? newAssignmentReminderEnabled,
    bool? migratedFromLegacy,
  }) =>
      BackgroundCheckSettings(
        enabled: enabled ?? this.enabled,
        intervalMinutes: intervalMinutes ?? this.intervalMinutes,
        notificationListenerEnabled:
            notificationListenerEnabled ?? this.notificationListenerEnabled,
        newAssignmentReminderEnabled:
            newAssignmentReminderEnabled ?? this.newAssignmentReminderEnabled,
        migratedFromLegacy: migratedFromLegacy ?? this.migratedFromLegacy,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'intervalMinutes': intervalMinutes,
        'notificationListenerEnabled': notificationListenerEnabled,
        'newAssignmentReminderEnabled': newAssignmentReminderEnabled,
      };
}
