import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:journal_data/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/local/native_shared_prefs_adapter.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_campus_cache_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_device_settings_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_notification_ledger_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_personal_state_direct_writes_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_reminder_settings_direct_writes_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_sync_metadata_repository.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:timezone/timezone.dart' as tz;

const String _prefsPrefix = 'flutter.';
const String _journalPrefix = 'notification_schedule_v2_journal_';
const String _activePrefix = 'notification_schedule_v2_active_';

Map<String, Object> _deepCopyPrefsMap(Map<String, Object> source) =>
    <String, Object>{
      for (final MapEntry<String, Object> entry in source.entries)
        entry.key: entry.value is List<String>
            ? List<String>.from(entry.value as List<String>)
            : entry.value is List
            ? List<String>.from((entry.value as List).cast<String>())
            : entry.value,
    };

Map<String, Object> _addPrefix(Map<String, Object> unprefixed) =>
    <String, Object>{
      for (final MapEntry<String, Object> entry in unprefixed.entries)
        entry.key.startsWith(_prefsPrefix)
            ? entry.key
            : '$_prefsPrefix${entry.key}': entry.value is List<String>
            ? List<String>.from(entry.value as List<String>)
            : entry.value is List
            ? List<String>.from((entry.value as List).cast<String>())
            : entry.value,
    };

/// Controlled in-memory [SharedPreferencesStorePlatform] backing the P2.3
/// storage contract suites (restricted by `architecture_guard_test.dart` so
/// business/UI tests cannot bypass raw-seeding ratchets).
class ContractSharedPreferencesStore extends InMemorySharedPreferencesStore {
  ContractSharedPreferencesStore([
    Map<String, Object> initialPrefixed = const <String, Object>{},
  ]) : super.withData(_deepCopyPrefsMap(initialPrefixed));

  int writeCount = 0;
  int getAllCount = 0;
  LogicalWriteStep? _failStep;
  final Map<LogicalWriteStep, int> _faultHitCounts = <LogicalWriteStep, int>{};
  bool _failNextV3MarkerWrite = false;
  int v3MarkerNegativeReceipts = 0;
  LogicalWriteStep? _interruptStep;
  Map<String, Object>? _capturedInterruptImage;
  NotificationCommitWriteFault _commitWriteFault =
      NotificationCommitWriteFault.none;
  String? Function(String committedRaw, String? currentRaw)? _rawCommitFault;
  int _failNextGetAllCount = 0;
  String? _physicalInterruptKey;
  String? _physicalInterruptOp;
  int _physicalInterruptOccurrence = 1;
  bool _physicalInterruptAfterCommit = false;
  bool _physicalInterruptFailNextReload = false;
  void Function()? _onAfterPhysicalInterrupt;
  int _physicalInterruptSeen = 0;
  Map<String, Object>? _capturedPhysicalInterruptImage;

  void armPhysicalInterrupt({
    required String unprefixedKey,
    String op = 'any',
    int occurrence = 1,
    bool afterCommit = false,
    bool failNextReload = false,
    void Function()? onTriggered,
  }) {
    _physicalInterruptKey = '$_prefsPrefix$unprefixedKey';
    _physicalInterruptOp = op;
    _physicalInterruptOccurrence = occurrence;
    _physicalInterruptAfterCommit = afterCommit;
    _physicalInterruptFailNextReload = failNextReload;
    _onAfterPhysicalInterrupt = onTriggered;
    _physicalInterruptSeen = 0;
    _capturedPhysicalInterruptImage = null;
  }

  void clearPhysicalInterrupt() {
    _physicalInterruptKey = null;
    _physicalInterruptOp = null;
    _physicalInterruptOccurrence = 1;
    _physicalInterruptAfterCommit = false;
    _physicalInterruptFailNextReload = false;
    _onAfterPhysicalInterrupt = null;
    _physicalInterruptSeen = 0;
    _capturedPhysicalInterruptImage = null;
  }

  Map<String, Object>? takeCapturedPhysicalInterruptImage() {
    final image = _capturedPhysicalInterruptImage;
    clearPhysicalInterrupt();
    return image;
  }

  void failNextGetAll([int count = 1]) {
    _failNextGetAllCount = count;
  }

  void failStep(LogicalWriteStep? step) {
    _failStep = step;
    if (step == null) {
      _faultHitCounts.clear();
    } else {
      _faultHitCounts[step] = 0;
    }
  }

  int faultHitCount(LogicalWriteStep step) => _faultHitCounts[step] ?? 0;

  /// One-shot negative-receipt fault on `deadline_channel_v3_auto_migrated_v1`
  /// for parity verification against production `saveDeadlineChannelId`.
  void failNextDeadlineV3MarkerWrite() {
    _failNextV3MarkerWrite = true;
    v3MarkerNegativeReceipts = 0;
  }

  void configureCommitWriteFault(NotificationCommitWriteFault fault) {
    _commitWriteFault = fault;
    _rawCommitFault = null;
    _failNextGetAllCount = 0;
  }

  /// One-shot raw commit-write fault for legacy exact-JSON-byte contract tests
  /// (`CT-13-legacy`). Returning non-null overwrites the raw journal string
  /// before returning `false`; returning `null` leaves the existing value intact.
  void configureRawCommitFault(
    String? Function(String committedRaw, String? currentRaw)? handler,
  ) {
    _rawCommitFault = handler;
    _commitWriteFault = NotificationCommitWriteFault.none;
    _failNextGetAllCount = 0;
  }

  void armInterruptBefore(LogicalWriteStep step) {
    _interruptStep = step;
    _capturedInterruptImage = null;
  }

  Map<String, Object>? takeCapturedInterruptImage() {
    final image = _capturedInterruptImage;
    _interruptStep = null;
    _capturedInterruptImage = null;
    return image;
  }

  Future<Map<String, Object>> snapshotAllPrefixed() async =>
      _deepCopyPrefsMap(await super.getAll());

  Future<void> writeRawUnprefixed(String key, Object value) async {
    final prefixed = '$_prefsPrefix$key';
    final valueType = switch (value) {
      String _ => 'String',
      bool _ => 'Bool',
      int _ => 'Int',
      double _ => 'Double',
      List<String> _ => 'StringList',
      _ => throw ArgumentError.value(value, 'value', 'Unsupported pref type'),
    };
    await super.setValue(
      valueType,
      prefixed,
      value is List<String> ? List<String>.from(value) : value,
    );
  }

  Future<void> removeRawUnprefixed(String key) async {
    await super.remove('$_prefsPrefix$key');
  }

  Future<Object?> readRawUnprefixed(String key) async {
    final all = await super.getAll();
    final value = all['$_prefsPrefix$key'];
    return value is List<String> ? List<String>.from(value) : value;
  }

  bool _matchesWriteStep(String prefixedKey, LogicalWriteStep step) =>
      switch (step) {
        LogicalWriteStep.notebookRecoveryBackupWrite =>
          prefixedKey == '${_prefsPrefix}notebook_v1_recovery_backup' ||
              prefixedKey == '${_prefsPrefix}notebook_v1_recovery_backups',
        LogicalWriteStep.pinnedLegacyMirrorWrite =>
          prefixedKey == '${_prefsPrefix}pinned_assignment_ids_v1',
        LogicalWriteStep.notebookSyncMetadataWrite =>
          prefixedKey == '${_prefsPrefix}cloud_sync_meta_v1',
        LogicalWriteStep.cloudSettingsCourseworkWrite =>
          prefixedKey == '${_prefsPrefix}local_coursework_state_v1',
        LogicalWriteStep.backupCourseTermWrite =>
          prefixedKey == '${_prefsPrefix}course_term_preferences_v1',
      };

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) async {
    getAllCount++;
    if (_failNextGetAllCount > 0) {
      _failNextGetAllCount--;
      throw PlatformException(code: 'synthetic_reload_failed');
    }
    return _deepCopyPrefsMap(await super.getAllWithParameters(parameters));
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    writeCount++;
    if (_physicalInterruptKey == key &&
        (_physicalInterruptOp == 'any' || _physicalInterruptOp == 'set')) {
      _physicalInterruptSeen++;
      if (_physicalInterruptSeen == _physicalInterruptOccurrence) {
        final afterCommit = _physicalInterruptAfterCommit;
        final failReload = _physicalInterruptFailNextReload;
        final hook = _onAfterPhysicalInterrupt;
        _physicalInterruptKey = null;
        _physicalInterruptOp = null;
        _onAfterPhysicalInterrupt = null;
        if (afterCommit) {
          await super.setValue(
            valueType,
            key,
            value is List<String> ? List<String>.from(value) : value,
          );
        }
        _capturedPhysicalInterruptImage = await snapshotAllPrefixed();
        if (failReload) _failNextGetAllCount = 1;
        hook?.call();
        throw PlatformException(
          code: afterCommit
              ? 'synthetic_physical_interrupt_after'
              : 'synthetic_physical_interrupt_before',
        );
      }
    }
    if (_failNextV3MarkerWrite &&
        key ==
            '$_prefsPrefix${LocalAssignmentRepository.deadlineChannelV3AutoMigratedKey}') {
      _failNextV3MarkerWrite = false;
      v3MarkerNegativeReceipts++;
      return false;
    }
    final interrupt = _interruptStep;
    if (interrupt != null && _matchesWriteStep(key, interrupt)) {
      _capturedInterruptImage = await snapshotAllPrefixed();
      _interruptStep = null;
      throw PlatformException(code: 'synthetic_process_crash');
    }

    final fail = _failStep;
    if (fail != null && _matchesWriteStep(key, fail)) {
      _faultHitCounts[fail] = (_faultHitCounts[fail] ?? 0) + 1;
      _failStep = null;
      return false;
    }

    if (_rawCommitFault != null &&
        key.startsWith('$_prefsPrefix$_journalPrefix') &&
        value is String) {
      final decoded = jsonDecode(value);
      if (decoded is Map<String, dynamic> && decoded['phase'] == 'committed') {
        final handler = _rawCommitFault!;
        _rawCommitFault = null;
        final currentRaw = (await super.getAll())[key];
        final replacement = handler(
          value,
          currentRaw is String ? currentRaw : null,
        );
        if (replacement != null) {
          await super.setValue(valueType, key, replacement);
        }
        return false;
      }
    }

    if (_commitWriteFault != NotificationCommitWriteFault.none &&
        key.startsWith('$_prefsPrefix$_journalPrefix') &&
        value is String) {
      final decoded = jsonDecode(value);
      if (decoded is Map<String, dynamic> && decoded['phase'] == 'committed') {
        final fault = _commitWriteFault;
        _commitWriteFault = NotificationCommitWriteFault.none;
        switch (fault) {
          case NotificationCommitWriteFault.none:
            break;
          case NotificationCommitWriteFault
              .ackLostInnerReloadFailsOuterSeesCommitted:
            await super.setValue(valueType, key, value);
            _failNextGetAllCount = 1;
            throw PlatformException(code: 'synthetic_commit_ack_lost');
          case NotificationCommitWriteFault.ackLostOuterSeesDifferentBatch:
            final differentBatch = jsonEncode(<String, Object>{
              'version': 2,
              'category': decoded['category'] as Object? ?? 'assignments',
              'phase': 'committed',
              'oldIds': const <int>[999001],
              'newIds': const <int>[2000999002],
            });
            await super.setValue(valueType, key, differentBatch);
            return false;
          case NotificationCommitWriteFault.ackLostOuterSeesMissingStaging:
            await super.remove(key);
            return false;
        }
      }
    }

    return super.setValue(
      valueType,
      key,
      value is List<String> ? List<String>.from(value) : value,
    );
  }

  @override
  Future<bool> remove(String key) async {
    writeCount++;
    if (_physicalInterruptKey == key &&
        (_physicalInterruptOp == 'any' || _physicalInterruptOp == 'remove')) {
      _physicalInterruptSeen++;
      if (_physicalInterruptSeen == _physicalInterruptOccurrence) {
        final afterCommit = _physicalInterruptAfterCommit;
        final failReload = _physicalInterruptFailNextReload;
        final hook = _onAfterPhysicalInterrupt;
        _physicalInterruptKey = null;
        _physicalInterruptOp = null;
        _onAfterPhysicalInterrupt = null;
        if (afterCommit) {
          await super.remove(key);
        }
        _capturedPhysicalInterruptImage = await snapshotAllPrefixed();
        if (failReload) _failNextGetAllCount = 1;
        hook?.call();
        throw PlatformException(
          code: afterCommit
              ? 'synthetic_physical_interrupt_after'
              : 'synthetic_physical_interrupt_before',
        );
      }
    }
    final interrupt = _interruptStep;
    if (interrupt != null && _matchesWriteStep(key, interrupt)) {
      _capturedInterruptImage = await snapshotAllPrefixed();
      _interruptStep = null;
      throw PlatformException(code: 'synthetic_process_crash');
    }
    final fail = _failStep;
    if (fail != null && _matchesWriteStep(key, fail)) {
      _faultHitCounts[fail] = (_faultHitCounts[fail] ?? 0) + 1;
      _failStep = null;
      return false;
    }
    return super.remove(key);
  }

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) async {
    writeCount++;
    return super.clearWithParameters(parameters);
  }
}

class _StorageStateImageSnapshot implements StorageStateImage {
  _StorageStateImageSnapshot(this.prefixedData);

  final Map<String, Object> prefixedData;
}

class _ContractNotificationsPlugin implements FlutterLocalNotificationsPlugin {
  final Map<int, PendingNotificationRequest> _pending =
      <int, PendingNotificationRequest>{};
  final List<ActiveNotification> _active = <ActiveNotification>[];
  final List<int> cancelledIds = <int>[];
  final List<int> _scheduledDuringCall = <int>[];
  final Set<int> _newlyScheduledIds = <int>{};

  Set<int> failCancelIds = const <int>{};
  bool failCancelNewlyScheduled = false;
  bool failGetActiveNotifications = false;

  void seedPending(ContractPendingNotification n) {
    _pending[n.id] = PendingNotificationRequest(
      n.id,
      'title',
      'body',
      n.payload,
    );
  }

  void seedActive(ContractActiveNotification n) {
    _active.add(
      ActiveNotification(
        id: n.id,
        channelId: n.channelId,
        payload: n.payload,
        tag: n.tag,
      ),
    );
  }

  Set<int> get pendingIds => Set<int>.unmodifiable(_pending.keys);

  void beginScheduleCall() {
    _scheduledDuringCall.clear();
  }

  List<int> takeScheduledDuringCall() =>
      List<int>.unmodifiable(_scheduledDuringCall);

  @override
  Future<bool?> initialize(
    InitializationSettings initializationSettings, {
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback?
    onDidReceiveBackgroundNotificationResponse,
  }) async => true;

  @override
  Future<NotificationAppLaunchDetails?>
  getNotificationAppLaunchDetails() async =>
      const NotificationAppLaunchDetails(false);

  @override
  Future<List<PendingNotificationRequest>>
  pendingNotificationRequests() async =>
      List<PendingNotificationRequest>.unmodifiable(_pending.values);

  @override
  Future<List<ActiveNotification>> getActiveNotifications() async {
    if (failGetActiveNotifications) {
      throw PlatformException(code: 'synthetic_active_query_failed');
    }
    return List<ActiveNotification>.unmodifiable(_active);
  }

  @override
  Future<void> cancel(int id, {String? tag}) async {
    if (failCancelIds.contains(id) ||
        (failCancelNewlyScheduled && _newlyScheduledIds.contains(id))) {
      throw PlatformException(code: 'synthetic_cancel_failed_$id');
    }
    cancelledIds.add(id);
    _pending.remove(id);
    _active.removeWhere((ActiveNotification item) => item.id == id);
  }

  @override
  Future<void> zonedSchedule(
    int id,
    String? title,
    String? body,
    tz.TZDateTime scheduledDate,
    NotificationDetails notificationDetails, {
    required UILocalNotificationDateInterpretation
    uiLocalNotificationDateInterpretation,
    required AndroidScheduleMode androidScheduleMode,
    String? payload,
    DateTimeComponents? matchDateTimeComponents,
  }) async {
    _pending[id] = PendingNotificationRequest(id, title, body, payload);
    _scheduledDuringCall.add(id);
    _newlyScheduledIds.add(id);
  }

  @override
  T? resolvePlatformSpecificImplementation<
    T extends FlutterLocalNotificationsPlatform
  >() => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BaselineNotificationContractDriver
    implements NotificationContractDriver {
  _BaselineNotificationContractDriver(this._storeGetter)
    : _plugin = _ContractNotificationsPlugin(),
      _service = null {
    _service = LocalNotificationService(
      plugin: _plugin,
      ledgerRepository: const SharedPrefsNotificationLedgerRepository(),
      clock: () => DateTime.utc(2026, 12, 7, 10, 0),
    );
  }

  final ContractSharedPreferencesStore Function() _storeGetter;
  final _ContractNotificationsPlugin _plugin;
  LocalNotificationService? _service;

  LocalNotificationService get _realService => _service!;

  @override
  void seedPendingNotification(ContractPendingNotification notification) {
    _plugin.seedPending(notification);
  }

  @override
  void seedActiveNotification(ContractActiveNotification notification) {
    _plugin.seedActive(notification);
  }

  @override
  void configurePluginFailure({
    Set<int> failCancelIds = const <int>{},
    bool failCancelNewlyScheduled = false,
    bool failGetActiveNotifications = false,
  }) {
    _plugin.failCancelIds = Set<int>.of(failCancelIds);
    _plugin.failCancelNewlyScheduled = failCancelNewlyScheduled;
    _plugin.failGetActiveNotifications = failGetActiveNotifications;
  }

  @override
  Future<void> seedLedgerJournal(
    String category,
    NotificationScheduleJournal journal,
  ) async {
    await _storeGetter().writeRawUnprefixed(
      '$_journalPrefix$category',
      jsonEncode(journal.toJson()),
    );
    await (await SharedPreferences.getInstance()).reload();
  }

  @override
  Future<void> seedLedgerActiveIds(String category, List<int> ids) async {
    await _storeGetter().writeRawUnprefixed(
      '$_activePrefix$category',
      ids.map((int id) => '$id').toList(),
    );
    await (await SharedPreferences.getInstance()).reload();
  }

  @override
  void configureCommitWriteFault(NotificationCommitWriteFault fault) {
    _storeGetter().configureCommitWriteFault(fault);
  }

  @override
  Future<void> recoverPendingSchedules() async {
    try {
      await _realService.recoverPendingSchedules();
    } on StateError {
      // Recovery intentionally throws after updating `lastWarning` and
      // preserving durable journals; contract cases assert on observable state.
    }
  }

  @override
  Future<List<int>> rescheduleAssignments(List<Assignment> assignments) async {
    _plugin.beginScheduleCall();
    await _realService.rescheduleAssignments(
      assignments,
      offsetsMinutes: const <int>[30],
    );
    return _plugin.takeScheduledDuringCall();
  }

  @override
  List<int> get cancelledPluginIds =>
      List<int>.unmodifiable(_plugin.cancelledIds);

  @override
  Set<int> get pendingPluginIds => _plugin.pendingIds;

  @override
  String? get lastWarning => _realService.lastWarning;

  @override
  Future<NotificationScheduleJournal?> readJournal(String category) async {
    final raw = await _storeGetter().readRawUnprefixed(
      '$_journalPrefix$category',
    );
    if (raw is! String) return null;
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return NotificationScheduleJournal(
      version: decoded['version'] as int,
      category: decoded['category'] as String?,
      phase: decoded['phase'] as String,
      oldIds: (decoded['oldIds'] as List<dynamic>).cast<int>(),
      newIds: (decoded['newIds'] as List<dynamic>).cast<int>(),
    );
  }

  @override
  Future<List<int>> readActiveIds(String category) async {
    final raw = await _storeGetter().readRawUnprefixed(
      '$_activePrefix$category',
    );
    if (raw is! List) return const <int>[];
    return raw.cast<String>().map(int.parse).toList();
  }
}

class _SharedPrefsContractPeer implements StorageContractPeer {
  _SharedPrefsContractPeer(this._repo);

  final LocalAssignmentRepository _repo;

  @override
  PersonalStateRepository get personal => _repo;

  @override
  CloudSyncRepository get cloudSync => _repo;
}

/// Host [StorageContractHarness] binding the behavioral contract suite to the
/// real production [LocalAssignmentRepository], class-B repository
/// implementations, and [LocalNotificationService].
class SharedPrefsContractHarness implements StorageContractHarness {
  SharedPrefsContractHarness._(
    this._originalPlatform,
    this._store,
    this._repo,
  ) {
    _notifications = _BaselineNotificationContractDriver(() => _store);
  }

  static Future<SharedPrefsContractHarness> create() async {
    final original = SharedPreferencesStorePlatform.instance;
    final store = ContractSharedPreferencesStore();
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferences.resetStatic();
    final repo = LocalAssignmentRepository(
      clock: () => DateTime.utc(2026, 12, 7, 10, 0),
    );
    return SharedPrefsContractHarness._(original, store, repo);
  }

  final SharedPreferencesStorePlatform _originalPlatform;
  ContractSharedPreferencesStore _store;
  LocalAssignmentRepository _repo;
  final List<LocalAssignmentRepository> _peers = <LocalAssignmentRepository>[];
  late final _BaselineNotificationContractDriver _notifications;

  @override
  AccountSessionRepository get session => _repo;

  @override
  CourseworkRepository get coursework => _repo;

  @override
  PersonalStateRepository get personal => _repo;

  @override
  CloudSyncRepository get cloudSync => _repo;

  @override
  NotificationContractDriver get notifications => _notifications;

  @override
  AssignmentPureMerger get mergeAssignmentsPure =>
      LocalAssignmentRepository.mergeAssignments;

  /// Production class-B reminder-settings direct-writes repository sharing
  /// [_repo]'s write queue and native write lease.
  SharedPrefsReminderSettingsDirectWritesRepository
  createReminderDirectWritesAdapter() =>
      SharedPrefsReminderSettingsDirectWritesRepository(repository: _repo);

  /// Production class-B personal-state direct-writes repository sharing [_repo].
  SharedPrefsPersonalStateDirectWritesRepository
  createPersonalStateDirectWritesRepository() =>
      SharedPrefsPersonalStateDirectWritesRepository(repository: _repo);

  /// Production class-B sync-metadata repository sharing [_repo].
  SharedPrefsSyncMetadataRepository createSyncMetadataRepository() =>
      SharedPrefsSyncMetadataRepository(repository: _repo);

  /// Production device-settings & fence repository sharing [_repo].
  SharedPrefsDeviceSettingsRepository createDeviceSettingsRepository() =>
      SharedPrefsDeviceSettingsRepository(repository: _repo);

  /// Production campus cache repository.
  SharedPrefsCampusCacheRepository createCampusCacheRepository() =>
      const SharedPrefsCampusCacheRepository();

  /// Production notification ledger repository.
  SharedPrefsNotificationLedgerRepository
  createNotificationLedgerRepository() =>
      const SharedPrefsNotificationLedgerRepository();

  /// Production cross-engine native SharedPreferences adapter.
  NativeSharedPrefsAdapter createNativeSharedPrefsAdapter() =>
      const NativeSharedPrefsAdapter();

  /// Baseline repository instance backing this harness (for side-by-side
  /// adapter-vs-production parity tests in the host entrypoint).
  LocalAssignmentRepository get baselineRepository => _repo;

  void failNextDeadlineV3MarkerWrite() =>
      _store.failNextDeadlineV3MarkerWrite();

  int get deadlineV3MarkerNegativeReceipts => _store.v3MarkerNegativeReceipts;

  int get reloadCount => _store.getAllCount;

  void resetReloadCount() {
    _store.getAllCount = 0;
  }

  String _logicalSlotKey(LogicalStorageSlot slot) => switch (slot) {
    LogicalStorageSlot.notebook => 'notebook_v1',
    LogicalStorageSlot.syncCheckpoint => 'journal_account_switch',
    LogicalStorageSlot.unfollowedCourses => 'unfollowed_courses',
    LogicalStorageSlot.reminderOffsets => 'reminder_offsets_minutes',
  };

  @override
  Future<void> reopenRepository() async {
    _repo.dispose();
    SharedPreferencesStorePlatform.instance = _store;
    SharedPreferences.resetStatic();
    _repo = LocalAssignmentRepository(
      clock: () => DateTime.utc(2026, 12, 7, 10, 0),
    );
  }

  @override
  Future<StorageContractPeer> openPeerRepository() async {
    final peerRepo = LocalAssignmentRepository(
      clock: () => DateTime.utc(2026, 12, 7, 10, 0),
    );
    _peers.add(peerRepo);
    return _SharedPrefsContractPeer(peerRepo);
  }

  @override
  Future<void> seedCorruptedSlot(
    LogicalStorageSlot slot, {
    required String raw,
  }) async {
    await _store.writeRawUnprefixed(_logicalSlotKey(slot), raw);
    await (await SharedPreferences.getInstance()).reload();
  }

  @override
  Future<String?> inspectRawSlotDigest(LogicalStorageSlot slot) async {
    final raw = await _store.readRawUnprefixed(_logicalSlotKey(slot));
    if (raw == null) return null;
    return AccountIdentity.hash(raw is String ? raw : jsonEncode(raw));
  }

  @override
  Future<bool> hasLogicalSlot(LogicalStorageSlot slot) async =>
      (await _store.readRawUnprefixed(_logicalSlotKey(slot))) != null;

  @override
  void failWritesOnStep(LogicalWriteStep step) {
    _store.failStep(step);
  }

  @override
  int writeFaultHitCount(LogicalWriteStep step) => _store.faultHitCount(step);

  @override
  void clearWriteFaults() {
    _store.failStep(null);
  }

  @override
  int get logicalWriteCount => _store.writeCount;

  @override
  void resetLogicalWriteCount() {
    _store.writeCount = 0;
  }

  @override
  Future<StorageStateImage> captureInterruptedStateAt(
    LogicalWriteStep step,
    Future<void> Function() action,
  ) async {
    _store.armInterruptBefore(step);
    Object? observedError;
    try {
      await action();
    } catch (error) {
      observedError = error;
    }
    final image = _store.takeCapturedInterruptImage();
    if (image == null) {
      throw StateError(
        'captureInterruptedStateAt($step) did not hit target step '
        '(observedError: $observedError)',
      );
    }
    return _StorageStateImageSnapshot(image);
  }

  @override
  Future<void> reopenFromImage(StorageStateImage image) async {
    if (image is! _StorageStateImageSnapshot) {
      throw ArgumentError.value(image, 'image', 'Foreign StorageStateImage');
    }
    _repo.dispose();
    for (final peer in _peers) {
      peer.dispose();
    }
    _peers.clear();
    _store = ContractSharedPreferencesStore(image.prefixedData);
    SharedPreferencesStorePlatform.instance = _store;
    SharedPreferences.resetStatic();
    _repo = LocalAssignmentRepository(
      clock: () => DateTime.utc(2026, 12, 7, 10, 0),
    );
  }

  @override
  Future<void> dispose() async {
    _repo.dispose();
    for (final peer in _peers) {
      peer.dispose();
    }
    _peers.clear();
    SharedPreferencesStorePlatform.instance = _originalPlatform;
    SharedPreferences.resetStatic();
  }
}

/// Legacy-format raw-key fixture strictly restricted by
/// `architecture_guard_test.dart` to `test/local/legacy_prefs_format_contract_test.dart`
/// and this support library (Constraint #3).
class LegacyPrefsContractFixture {
  LegacyPrefsContractFixture._(
    this._originalPlatform,
    this.store,
    this.repository,
    this._plugin,
    this.notificationService,
  );

  static Future<LegacyPrefsContractFixture> create(
    Map<String, Object> rawUnprefixedValues,
  ) async {
    final original = SharedPreferencesStorePlatform.instance;
    final store = ContractSharedPreferencesStore(
      _addPrefix(rawUnprefixedValues),
    );
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferences.resetStatic();
    final repo = LocalAssignmentRepository(
      clock: () => DateTime.utc(2026, 12, 7, 10, 0),
    );
    final plugin = _ContractNotificationsPlugin();
    final notifications = LocalNotificationService(
      plugin: plugin,
      ledgerRepository: const SharedPrefsNotificationLedgerRepository(),
      clock: () => DateTime.utc(2026, 12, 7, 10, 0),
    );
    return LegacyPrefsContractFixture._(
      original,
      store,
      repo,
      plugin,
      notifications,
    );
  }

  final SharedPreferencesStorePlatform _originalPlatform;
  ContractSharedPreferencesStore store;
  LocalAssignmentRepository repository;
  final _ContractNotificationsPlugin _plugin;
  final LocalNotificationService notificationService;

  SharedPrefsSyncMetadataRepository createSyncMetadataRepository() =>
      SharedPrefsSyncMetadataRepository(repository: repository);

  SharedPrefsPersonalStateDirectWritesRepository
  createPersonalStateDirectWritesRepository() =>
      SharedPrefsPersonalStateDirectWritesRepository(repository: repository);

  SharedPrefsReminderSettingsDirectWritesRepository
  createReminderDirectWritesAdapter() =>
      SharedPrefsReminderSettingsDirectWritesRepository(repository: repository);

  Future<void> reopenFromImage(Map<String, Object> prefixedImage) async {
    repository.dispose();
    store = ContractSharedPreferencesStore(prefixedImage);
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferences.resetStatic();
    repository = LocalAssignmentRepository(
      clock: () => DateTime.utc(2026, 12, 7, 10, 0),
    );
  }

  void seedPendingNotification(ContractPendingNotification notification) {
    _plugin.seedPending(notification);
  }

  List<int> get cancelledNotificationIds =>
      List<int>.unmodifiable(_plugin.cancelledIds);

  Set<int> get pendingNotificationIds => _plugin.pendingIds;

  Future<Object?> readRaw(String unprefixedKey) =>
      store.readRawUnprefixed(unprefixedKey);

  Future<String?> readRawString(String unprefixedKey) async {
    final value = await store.readRawUnprefixed(unprefixedKey);
    return value is String ? value : null;
  }

  Future<List<String>?> readRawStringList(String unprefixedKey) async {
    final value = await store.readRawUnprefixed(unprefixedKey);
    return value is List ? value.cast<String>() : null;
  }

  Future<bool> containsRaw(String unprefixedKey) async =>
      (await store.readRawUnprefixed(unprefixedKey)) != null;

  Future<void> writeRaw(String unprefixedKey, Object value) async {
    await store.writeRawUnprefixed(unprefixedKey, value);
    await (await SharedPreferences.getInstance()).reload();
  }

  Future<void> reopenRepository() async {
    repository.dispose();
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferences.resetStatic();
    repository = LocalAssignmentRepository(
      clock: () => DateTime.utc(2026, 12, 7, 10, 0),
    );
  }

  Future<void> dispose() async {
    repository.dispose();
    SharedPreferencesStorePlatform.instance = _originalPlatform;
    SharedPreferences.resetStatic();
  }
}
