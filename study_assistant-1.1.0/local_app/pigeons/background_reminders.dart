import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'study_assistant_mobile',
    dartOut: 'lib/src/platform/generated/background_reminders.g.dart',
    dartOptions: DartOptions(),
    kotlinOut:
        'android/app/src/main/kotlin/com/example/studyassistant/pigeon/BackgroundRemindersPigeon.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'com.example.studyassistant.pigeon',
      includeErrorClass: false,
      fileSpecificClassNameComponent: 'BackgroundReminders',
    ),
  ),
)
class ReminderSettingsUpdateDto {
  const ReminderSettingsUpdateDto({
    required this.accountHash,
    required this.sessionEpoch,
    required this.enabled,
    required this.intervalMinutes,
    required this.notificationListenerEnabled,
    required this.newAssignmentReminderEnabled,
    required this.showDetails,
    required this.reconcileSchedules,
    this.allowUrgentNightBreakthrough,
    this.deadlineChannelId,
  });

  final String accountHash;
  final int sessionEpoch;
  final bool enabled;
  final int intervalMinutes;
  final bool notificationListenerEnabled;
  final bool newAssignmentReminderEnabled;
  final bool showDetails;
  final bool reconcileSchedules;
  final bool? allowUrgentNightBreakthrough;
  final String? deadlineChannelId;
}

class SyncLeaseAcquisitionDto {
  const SyncLeaseAcquisitionDto({
    required this.acquired,
    required this.waited,
    this.lastAttemptAt,
    this.lastFullSuccessAt,
  });

  final bool acquired;
  final bool waited;
  final String? lastAttemptAt;
  final String? lastFullSuccessAt;
}

class ReminderPlanStateDto {
  const ReminderPlanStateDto({
    required this.baselineCompleted,
    this.baselinedSources,
    required this.knownAssignmentIds,
    required this.sentNewAssignmentIds,
    this.lastAttemptAt,
    this.lastFullSuccessAt,
    required this.pendingUpdate,
    required this.mutationVersion,
  });

  final bool baselineCompleted;
  final List<String>? baselinedSources;
  final List<String> knownAssignmentIds;
  final List<String> sentNewAssignmentIds;
  final String? lastAttemptAt;
  final String? lastFullSuccessAt;
  final bool pendingUpdate;
  final int mutationVersion;
}

class ReminderSnapshotDto {
  const ReminderSnapshotDto({
    required this.assignmentId,
    required this.courseName,
    required this.title,
    required this.eventKind,
    this.deadlineAt,
    required this.deadlineSource,
    required this.deadlineTrusted,
    required this.deadlineReadFailed,
    required this.status,
    required this.completed,
    required this.hidden,
    required this.followed,
    required this.formal,
    required this.inAssignmentScope,
  });

  final String assignmentId;
  final String courseName;
  final String title;
  final String eventKind;
  final String? deadlineAt;
  final String deadlineSource;
  final bool deadlineTrusted;
  final bool deadlineReadFailed;
  final String status;
  final bool completed;
  final bool hidden;
  final bool followed;
  final bool formal;
  final bool inAssignmentScope;
}

class ReminderEventDto {
  const ReminderEventDto({
    required this.eventId,
    required this.type,
    required this.eventKind,
    required this.assignmentId,
    required this.courseName,
    required this.title,
    required this.notifyAt,
    this.deadlineAt,
    required this.deadlineSource,
    required this.offsets,
    required this.slotKind,
    this.batchId,
  });

  final String eventId;
  final String type;
  final String eventKind;
  final String assignmentId;
  final String courseName;
  final String title;
  final String notifyAt;
  final String? deadlineAt;
  final String deadlineSource;
  final List<int> offsets;
  final String slotKind;
  final String? batchId;
}

/// All 11 fields required by BackgroundReminderBridge.applyPlan (Ruling P4-3).
class ApplyReminderPlanRequestDto {
  const ApplyReminderPlanRequestDto({
    required this.accountHash,
    required this.sessionEpoch,
    required this.completedAt,
    this.failure,
    required this.syncCompleted,
    required this.expectedMutationVersion,
    required this.baselineCompleted,
    this.baselinedSources,
    required this.knownAssignmentIds,
    required this.snapshots,
    required this.events,
  });

  final String accountHash;
  final int sessionEpoch;
  final String completedAt;
  final String? failure;
  final bool syncCompleted;
  final int expectedMutationVersion;
  final bool baselineCompleted;
  final List<String>? baselinedSources;
  final List<String> knownAssignmentIds;
  final List<ReminderSnapshotDto> snapshots;
  final List<ReminderEventDto> events;
}

class ReminderPlanApplyResultDto {
  const ReminderPlanApplyResultDto({
    required this.scheduledDeadlineCount,
    required this.pendingNewCount,
    this.warning,
  });

  final int scheduledDeadlineCount;
  final int pendingNewCount;
  final String? warning;
}

class RecordReminderAttemptDto {
  const RecordReminderAttemptDto({
    required this.accountHash,
    required this.sessionEpoch,
    required this.attemptedAt,
    required this.dataSucceeded,
    required this.fullSucceeded,
    this.failure,
  });

  final String accountHash;
  final int sessionEpoch;
  final String attemptedAt;
  final bool dataSucceeded;
  final bool fullSucceeded;
  final String? failure;
}

class BackgroundReminderHealthDto {
  const BackgroundReminderHealthDto({
    required this.backgroundEnabled,
    required this.intervalMinutes,
    required this.newAssignmentReminderEnabled,
    required this.notificationListenerEnabled,
    required this.notificationListenerGranted,
    this.nextCheckAt,
    required this.pendingNewCount,
    required this.pendingDeadlineCount,
    required this.baselineCompleted,
    required this.pendingSignalCount,
    required this.migrationPending,
    this.lastFailure,
    required this.queryErrors,
  });

  final bool backgroundEnabled;
  final int intervalMinutes;
  final bool newAssignmentReminderEnabled;
  final bool notificationListenerEnabled;
  final bool notificationListenerGranted;
  final String? nextCheckAt;
  final int pendingNewCount;
  final int pendingDeadlineCount;
  final bool baselineCompleted;
  final int pendingSignalCount;
  final bool migrationPending;
  final String? lastFailure;
  final List<String> queryErrors;
}

class ReminderHistoryControlDto {
  const ReminderHistoryControlDto({
    required this.historyGeneration,
    required this.recordingEnabled,
    required this.ownerMatches,
    required this.purgePending,
    this.purgeToken,
  });

  final int historyGeneration;
  final bool recordingEnabled;
  final bool ownerMatches;
  final bool purgePending;
  final String? purgeToken;
}

class ReminderObservationContextDto {
  const ReminderObservationContextDto({
    required this.accountHash,
    required this.sessionEpoch,
    required this.historyGeneration,
    required this.operationSequence,
  });

  final String accountHash;
  final int sessionEpoch;
  final int historyGeneration;
  final int operationSequence;
}

class ReminderObservationDto {
  const ReminderObservationDto({
    this.observationId,
    required this.ordinal,
    required this.subjectKind,
    this.subjectId,
    required this.logicalKey,
    required this.category,
    required this.stage,
    this.reasonCode,
    this.observedAt,
    this.scheduledAt,
    this.notificationId,
    this.batchKey,
  });

  final String? observationId;
  final int ordinal;
  final String subjectKind;
  final String? subjectId;
  final String logicalKey;
  final String category;
  final String stage;
  final String? reasonCode;
  final String? observedAt;
  final String? scheduledAt;
  final int? notificationId;
  final String? batchKey;
}

class ReminderScheduleOutcomeDto {
  const ReminderScheduleOutcomeDto({
    required this.subjectKind,
    this.subjectId,
    required this.logicalKey,
    required this.category,
    required this.stage,
    this.reasonCode,
    this.observedAt,
    this.scheduledAt,
    this.notificationId,
    this.expectedPayload,
    this.evidenceState,
    this.batchKey,
  });

  final String subjectKind;
  final String? subjectId;
  final String logicalKey;
  final String category;
  final String stage;
  final String? reasonCode;
  final String? observedAt;
  final String? scheduledAt;
  final int? notificationId;
  final String? expectedPayload;
  final String? evidenceState;
  final String? batchKey;
}

class ReminderScheduleOutcomeResultDto {
  const ReminderScheduleOutcomeResultDto({
    required this.evidenceUpdated,
    required this.evidenceIgnored,
    required this.inserted,
    required this.duplicate,
    required this.expired,
    this.warning,
  });

  final int evidenceUpdated;
  final int evidenceIgnored;
  final int inserted;
  final int duplicate;
  final int expired;
  final String? warning;
}

class ReminderSubjectRefDto {
  const ReminderSubjectRefDto({required this.kind, this.id});

  final String kind;
  final String? id;
}

class ReminderHistoryItemDto {
  const ReminderHistoryItemDto({
    required this.id,
    required this.observationId,
    required this.operationSequence,
    required this.subjectKind,
    this.subjectId,
    required this.logicalKey,
    required this.category,
    required this.stage,
    this.reasonCode,
    required this.observedAt,
    this.scheduledAt,
    this.notificationId,
    this.batchKey,
  });

  final int id;
  final String observationId;
  final int operationSequence;
  final String subjectKind;
  final String? subjectId;
  final String logicalKey;
  final String category;
  final String stage;
  final String? reasonCode;
  final int observedAt;
  final int? scheduledAt;
  final int? notificationId;
  final String? batchKey;
}

class ReminderHistoryPageDto {
  const ReminderHistoryPageDto({
    required this.items,
    required this.snapshotMaxId,
    this.nextBeforeId,
    required this.checkedAt,
    required this.historyGeneration,
  });

  final List<ReminderHistoryItemDto> items;
  final int snapshotMaxId;
  final int? nextBeforeId;
  final int checkedAt;
  final int historyGeneration;
}

class ReminderNativeSubjectEvidenceDto {
  const ReminderNativeSubjectEvidenceDto({
    required this.subjectKind,
    this.subjectId,
    required this.eventId,
    required this.category,
    required this.logicalKey,
    required this.state,
    this.scheduledAt,
    this.notificationId,
    this.evidenceAt,
    this.alarmScheduled,
  });

  final String subjectKind;
  final String? subjectId;
  final String eventId;
  final String category;
  final String logicalKey;
  final String state;
  final int? scheduledAt;
  final int? notificationId;
  final int? evidenceAt;
  final bool? alarmScheduled;
}

class ReminderPluginSubjectEvidenceDto {
  const ReminderPluginSubjectEvidenceDto({
    required this.subjectKind,
    this.subjectId,
    required this.logicalKey,
    required this.category,
    required this.state,
    this.scheduledAt,
    this.notificationId,
    this.expectedPayload,
    this.evidenceAt,
  });

  final String subjectKind;
  final String? subjectId;
  final String logicalKey;
  final String category;
  final String state;
  final int? scheduledAt;
  final int? notificationId;
  final String? expectedPayload;
  final int? evidenceAt;
}

class ReminderSubjectEvidenceDto {
  const ReminderSubjectEvidenceDto({
    required this.checkedAt,
    required this.nativeEvents,
    required this.pluginEvidence,
    required this.queryWarnings,
    required this.historyGeneration,
  });

  final int checkedAt;
  final List<ReminderNativeSubjectEvidenceDto> nativeEvents;
  final List<ReminderPluginSubjectEvidenceDto> pluginEvidence;
  final List<String> queryWarnings;
  final int historyGeneration;
}

class ReminderHistoryLogoutStartDto {
  const ReminderHistoryLogoutStartDto({
    required this.state,
    required this.historyGeneration,
    this.purgeToken,
  });

  final String state;
  final int historyGeneration;
  final String? purgeToken;
}

class ReminderHistoryLogoutFinishDto {
  const ReminderHistoryLogoutFinishDto({
    required this.cleared,
    required this.historyGeneration,
  });

  final bool cleared;
  final int historyGeneration;
}

class ReminderHistorySessionEnableDto {
  const ReminderHistorySessionEnableDto({
    required this.historyGeneration,
    required this.recordingEnabled,
  });

  final int historyGeneration;
  final bool recordingEnabled;
}

class TestDeadlineNotificationOutcomeDto {
  const TestDeadlineNotificationOutcomeDto({
    required this.status,
    this.channelId,
    this.warning,
    this.retryAfterAt,
  });

  final String status;
  final String? channelId;
  final String? warning;
  final int? retryAfterAt;
}

/// Dual-engine native background reminder, lease coordination, and reminder history bridge.
@HostApi()
abstract class BackgroundRemindersHostApi {
  bool ping();

  @async
  int ensureActiveAccount(String accountHash);

  @async
  int switchAccount(String accountHash, String? previousAccountHash);

  @async
  int rotateSessionEpoch(String accountHash);

  @async
  int clearActiveAccount(String accountHash, int expectedSessionEpoch);

  @async
  bool isSessionCurrent(String accountHash, int sessionEpoch);

  @async
  void updateSettings(ReminderSettingsUpdateDto settings);

  @async
  void reconcileDaytimeSchedule(
    String? targetAt,
    bool enabled,
    int intervalMinutes,
  );

  @async
  SyncLeaseAcquisitionDto acquireSyncLease(
    String accountHash,
    String requestId,
    String requestedAt,
  );

  bool confirmSyncLease(String accountHash, String requestId);

  void cancelSyncLeaseAcquisition(String accountHash, String requestId);

  void releaseSyncLease(String accountHash, String requestId);

  @async
  bool acquireWriteLease(String owner, String requestId);

  bool confirmWriteLease(String owner, String requestId);

  void cancelWriteLeaseAcquisition(String owner, String requestId);

  void releaseWriteLease(String owner, String requestId);

  @async
  void markPendingUpdate(String accountHash, int sessionEpoch);

  @async
  String authorizeNotificationRemoteStart(
    String accountHash,
    int sessionEpoch,
    String claimToken,
    String workerId,
  );

  @async
  ReminderPlanStateDto loadPlanState(String accountHash, int sessionEpoch);

  @async
  ReminderPlanApplyResultDto applyPlan(ApplyReminderPlanRequestDto request);

  @async
  void recordAttempt(RecordReminderAttemptDto request);

  @async
  BackgroundReminderHealthDto inspectHealth(
    String accountHash,
    int sessionEpoch,
  );

  @async
  void cancelAssignmentReminders(String accountHash);

  @async
  void cancelAssignmentDeliveryKeepEvents(
    String? targetHash,
    String? expectedActiveHash,
    int expectedActiveEpoch,
    bool clearOldAccount,
  );

  @async
  ReminderHistoryControlDto getReminderHistoryControl(
    String? accountHash,
    int? sessionEpoch,
  );

  @async
  ReminderObservationContextDto acquireReminderObservationContext(
    String accountHash,
    int sessionEpoch,
  );

  @async
  String appendReminderObservation(
    ReminderObservationContextDto context,
    ReminderObservationDto observation,
  );

  @async
  ReminderScheduleOutcomeResultDto recordReminderScheduleOutcome(
    ReminderObservationContextDto context,
    List<ReminderScheduleOutcomeDto> outcomes,
  );

  @async
  ReminderHistoryPageDto listReminderHistory(
    ReminderObservationContextDto context,
    int? snapshotMaxId,
    int? beforeId,
    String? category,
    List<ReminderSubjectRefDto> subjectRefs,
  );

  @async
  ReminderSubjectEvidenceDto inspectReminderSubjects(
    ReminderObservationContextDto context,
    List<ReminderSubjectRefDto> subjectRefs,
  );

  @async
  ReminderHistoryLogoutStartDto beginReminderHistoryLogout(
    int expectedHistoryGeneration,
    String requestId,
    String accountHash,
    int sessionEpoch,
  );

  @async
  ReminderHistoryLogoutFinishDto finishReminderHistoryLogout(String purgeToken);

  @async
  ReminderHistorySessionEnableDto enableReminderHistorySession(
    String accountHash,
    int sessionEpoch,
    int expectedHistoryGeneration,
  );

  @async
  TestDeadlineNotificationOutcomeDto sendTestDeadlineNotification(
    String? accountHash,
    String? channelId,
    int delayMillis,
  );
}
