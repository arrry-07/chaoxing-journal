import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:study_assistant_mobile/src/domain/domain_warning_logger.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart' show StorageKeyRegistry;
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';
import 'package:study_assistant_mobile/src/services/cloud_sync_transport.dart';
import 'package:study_assistant_mobile/src/services/manual_cloud_sync_engine.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/settings_cloud_sync_engine.dart';

import '../support/cloud_sync_test_servers.dart'
    show FakeCloudSyncServer, SettingsServer;
import '../support/core_test_fakes.dart' as core;

import '../support/pigeon_test_helper.dart';
import '../support/test_assembler.dart';

final _now = DateTime.utc(2026, 12, 1, 8);
const _account = 'A';
const _prefsMeta = 'cloud_sync_meta_v1';
const _checkpoint = 'journal_account_switch';
const _secure = FlutterSecureStorage();
const _settingsMeta = 'cloud_sync_settings_meta_v1';
const _pinV2 = 'pinned_assignments_v2';
const _pinV1 = 'pinned_assignment_ids_v1';
const _courses = 'course_term_preferences_v1';
const _settingsKeys = [_pinV2, _pinV1, _courses, _settingsMeta];
const _courseworkPrefsKey = 'local_coursework_state_v1';
const _settingsWithCourseworkKeys = [..._settingsKeys, _courseworkPrefsKey];
const _checkpointWork = 'cx:work:1:2:301';
const _archived = CourseTermOverride(archiveMode: CourseArchiveMode.archived);

ManualEntry _entry(String id, {String? title}) =>
    ManualEntry(id: id, title: title ?? id, kind: ManualEntry.kindTodo);

Future<CloudSyncKeyMaterial> _keys(String code, {String account = _account}) =>
    CloudSyncKeyMaterial.derive(
      masterKey: CloudSyncRecoveryCode.parse(code).masterKeyBytes,
      accountHash: AccountIdentity.hash(account),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Server server;
  late _Notifications notifications;
  late _Attachments attachments;

  setUp(() {
    TestStorageSeeder.empty();
    TestStorageSeeder.seedSecureStorage({'chaoxingAccount': _account});
    server = _Server();
    notifications = _Notifications();
    attachments = _Attachments();
  });

  Future<JournalControllers> openStore({
    BackgroundReminderGateway? native,
    bool androidKeys = false,
    SecureSessionStore? sessionStore,
    SettingsServer? settings,
    core.Client? client,
    LocalAssignmentRepository? repository,
  }) async {
    final store = JournalTestHarness.createControllers(
      repository: repository,
      sessionStore:
          sessionStore ??
          (androidKeys
              ? SecureSessionStore.withAndroidCloudKeys()
              : SecureSessionStore()),
      notificationService: notifications,
      widgetSnapshotService: core.WidgetService(),
      manualAttachmentService: attachments,
      chaoxingClient: client ?? core.Client(),
      cloudSyncTransport: server,
      cloudSettingsTransport: settings,
      clock: () => _now,
      nativeReminderDeliveryEnabled: native != null,
      backgroundReminderGateway: native ?? const BackgroundReminderGateway(),
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    return store;
  }

  Future<void> save(JournalControllers store, List<ManualEntry> entries) async {
    expect(
      await store.notebook.saveNotebook(
        (book) => book.withEntries(entries),
        store.session.accountEpoch,
      ),
      isTrue,
    );
  }

  const ownerKey = 'journal_account_owner';
  const archivePrefix = 'journal_account_archive_';
  const scopes = 'journal_account_switch_recovery_scopes';
  const recoveryOwner = 'journal_account_switch_recovery_owner';
  const unverifiedPrefix = 'journal_account_unverified_active_';

  const backupKey = 'journal_account_switch_recovery_backup';
  const history = 'journal_account_switch_recovery_backups';
  final a = AccountIdentity.hash('A'), b = AccountIdentity.hash('B');
  String book(String id) => StudyNotebook(entries: [_entry(id)]).encode();
  String arc(String hash, String raw) => jsonEncode({
    'owner': hash,
    'trustedProvenance': 1,
    'values': {'notebook_v1': raw},
  });
  Map<String, Object> mixed() => {
    ownerKey: a,
    '$archivePrefix$a': arc(a, book('only-A')),
    '$archivePrefix$b': arc(b, book('only-B')),
    'notebook_v1': book('active-mixed'),
    _checkpoint: '{interrupted',
  };
  Future<void> login(JournalControllers s, String dest) =>
      s.session.loginChaoxing(
        account: dest,
        password: 'fixture',
        agreementAccepted: true,
      );

  group('Upgrade preservation', () {
    const defaultJournal =
        '{"schemaVersion":2,"records":[],"hidden":[],"lastSync":null}';
    const defaults = <String, Object>{
      'chaoxing_journal_v2': defaultJournal,
      'auto_sync_interval_minutes': 240,
      'background_check_enabled_v1': true,
      'background_check_interval_minutes_v1': 240,
      'notification_listener_enabled_v1': false,
      'new_assignment_reminder_enabled_v1': true,
      'background_check_legacy_migration_v1': true,
    };
    final oldArchive = jsonEncode({'owner': null, 'values': defaults});
    const journalKey = StorageKeyRegistry.chaoxingJournalV2;
    const courseKey = 'course_refs';
    const watermarkKey = 'sync_watermarks_v1';
    const stateKey = 'journal_account_switch_recovery_state_v1';
    final slotKey = '$unverifiedPrefix$a';
    final courseRows = [
      for (var i = 1; i <= 18; i++)
        CourseRef(courseId: '$i', clazzId: '2', name: '合成课程 $i').toJson(),
    ];
    final work = [
      for (var i = 0; i < 92; i++)
        core
            .sample('upgrade-$i')
            .copyWith(
              deadlineAt: _now.add(Duration(days: 3, minutes: i)),
              deadlineTrusted: true,
            ),
    ];
    final journal = jsonEncode({
      'schemaVersion': 2,
      'records': work.map((row) => row.toJson()).toList(),
      'hidden': [work.last.id],
      'lastSync': _now.toIso8601String(),
    });
    final watermarks = SyncWatermarkState({
      '1:2': CourseSyncWatermark(
        lastSyncedAtUtc: _now,
        workListEntries: const {},
        cachedDetails: const {},
      ),
    }).encode();

    Future<SharedPreferences> prepareLegacy() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(ownerKey, a);
      await prefs.setString('journal_account_archive_unclaimed', oldArchive);
      for (final field in defaults.entries) {
        switch (field.value) {
          case final int value:
            await prefs.setInt(field.key, value);
          case final bool value:
            await prefs.setBool(field.key, value);
        }
      }
      await prefs.setString(journalKey, journal);
      await prefs.setString(courseKey, jsonEncode(courseRows));
      await prefs.setString(watermarkKey, watermarks);
      return prefs;
    }

    JournalControllers controller(
      _TrackingNative native,
      _CountingClient client, {
      required bool background,
    }) {
      final result = JournalTestHarness.createControllers(
        sessionStore: SecureSessionStore(),
        notificationService: notifications,
        widgetSnapshotService: core.WidgetService(),
        manualAttachmentService: attachments,
        chaoxingClient: client,
        backgroundReminderGateway: native,
        cloudSyncTransport: server,
        clock: () => _now,
        nativeReminderDeliveryEnabled: true,
        manageBackgroundSchedule: !background,
        nativeLeaseOwner: background
            ? 'upgrade-background'
            : 'upgrade-foreground',
      );
      addTearDown(result.dispose);
      return result;
    }

    for (final backgroundFirst in [false, true]) {
      test(
        'same-account cold restore with background first=$backgroundFirst',
        () async {
          final prefs = await prepareLegacy();
          final native = _TrackingNative();
          final client = _CountingClient();
          final first = controller(native, client, background: backgroundFirst);
          final followup = controller(
            native,
            client,
            background: !backgroundFirst,
          );
          for (final store in [first, followup]) {
            await store.restoreSession();
            expect(store.session.isAuthenticated, isTrue);
            expect(store.home.assignments.length, 91);
            expect(
              store.syncController.hiddenAssignments.single.id,
              work.last.id,
            );
            expect(store.home.courses.length, 18);
            expect(store.sessionController.journalRestoreFailed, isFalse);
            expect(store.accountSessionRepository.recoveryWarning, isNull);
            expect(prefs.getString(journalKey), journal);
            expect(prefs.getString(watermarkKey), watermarks);
            expect(prefs.getString(slotKey), isNull);
          }
          expect(native.appliedPlans, isNotEmpty);
          expect(
            native.appliedPlans.every((plan) => plan.snapshots.isNotEmpty),
            isTrue,
          );
          expect(native.appliedPlans.last.deadlineEvents, isNotEmpty);
          expect(client.fetchCalls, 0);
          expect(
            jsonDecode(
              prefs.getString(stateKey)!,
            )['activeScopeProvenanceOwner'],
            a,
          );
        },
      );
    }

    test(
      'unproven copies survive repeated cold restores and ordinary refresh',
      () async {
        final prefs = await prepareLegacy();
        await prefs.remove(journalKey);
        await prefs.remove(courseKey);
        await prefs.remove(watermarkKey);
        final quarantined = jsonEncode({
          'owner': a,
          'values': {
            journalKey: journal,
            courseKey: jsonEncode(courseRows),
            watermarkKey: watermarks,
          },
        });
        await prefs.setString(slotKey, quarantined);
        await prefs.setString(
          stateKey,
          jsonEncode({
            'version': 1,
            'nextGen': 1,
            'activeScopeProvenanceOwner': a,
            'settledOwner': a,
            'settledGen': 1,
            'accounts': {
              a: {'requiresRecoveryAck': true},
            },
          }),
        );
        String? fingerprint;
        for (final background in [true, false, true]) {
          final client = _CountingClient();
          final store = controller(
            _TrackingNative(),
            client,
            background: background,
          );
          await store.restoreSession();
          expect(prefs.getString(slotKey), quarantined);
          expect(
            prefs.containsKey('journal_account_unverified_history_$a'),
            isFalse,
          );
          expect(
            store.home.assignments.any((item) => item.id == work.first.id),
            isFalse,
          );
          expect(store.session.hasUnverifiedCheckpointCopy, isTrue);
          final current = store.session.cloudCheckpointRecoveryFingerprint;
          expect(current, isNotNull);
          fingerprint ??= current;
          expect(current, fingerprint);
          if (background) {
            await store.runBackgroundAutomaticCheck(
              BackgroundSyncTrigger.daytime,
            );
          } else {
            await store.sync.syncAssignments();
          }
          expect(prefs.getString(slotKey), quarantined);
          expect(
            prefs.containsKey('journal_account_unverified_history_$a'),
            isFalse,
          );
        }
      },
    );

    test(
      'overlapping restores reread the upgraded scope through the lease',
      () async {
        final prefs = await prepareLegacy();
        final native = _WaitingUpgradeNative();
        final client = _CountingClient();
        final entered = Completer<void>();
        final unblock = Completer<void>();
        native.beforeWriteLease = () async {
          entered.complete();
          await unblock.future;
        };
        final foreground = controller(native, client, background: false);
        final background = controller(native, client, background: true);
        final first = foreground.restoreSession();
        await entered.future;
        final second = background.restoreSession();
        try {
          await native.contended.future;
        } finally {
          unblock.complete();
        }
        await Future.wait([first, second]);

        expect(foreground.home.assignments.length, 91);
        expect(background.home.assignments.length, 91);
        expect(
          foreground.syncController.hiddenAssignments.single.id,
          work.last.id,
        );
        expect(
          background.syncController.hiddenAssignments.single.id,
          work.last.id,
        );
        expect(prefs.getString(journalKey), journal);
        expect(prefs.getString(watermarkKey), watermarks);
        expect(prefs.getString(slotKey), isNull);
        expect(client.fetchCalls, 0);
      },
    );
  });

  test(
    'Settled archive settings reconcile after a failed first write',
    () async {
      final settings = SettingsServer();
      final original = await openStore(settings: settings);
      final repo =
          original.accountSessionRepository as LocalAssignmentRepository;
      final hidden = core.sample('upgrade-shared-hidden');
      final edited = core.sample('upgrade-new-hidden');
      final newCloudPin = AssignmentPersonalStateCoordinator.pinKeyOf(hidden);
      await repo.mergeAndSave([hidden, edited]);
      await original.syncController.reloadJournal();
      await original.cloudSync.enableCloudSyncWithNewKey();
      expect(
        (await original.cloudSync.syncManualEntriesNow()).status,
        CloudSyncStatus.synced,
      );
      final code = (await original.cloudSync.exportCloudSyncRecoveryCode())!;
      await settings.seedPins(
        await _keys(code),
        PinnedAssignments(keys: [newCloudPin]),
        version: 1,
      );
      expect(
        await original.home.setAssignmentsHidden([hidden.id], true),
        isTrue,
      );

      final prefs = await SharedPreferences.getInstance();
      const journalKey = StorageKeyRegistry.chaoxingJournalV2;
      const stateKey = 'journal_account_switch_recovery_state_v1';
      final oldJournal = prefs.getString(journalKey)!;
      final archiveKey = '$archivePrefix$a';
      final slotKey = '$unverifiedPrefix$a';
      await repo.activateAccount('B', previousAccount: 'A');
      final archive = prefs.getString(archiveKey)!;
      final values = jsonDecode(archive)['values'];
      expect(values[journalKey], oldJournal);
      expect(prefs.containsKey(journalKey), isFalse);
      expect(prefs.containsKey(_checkpoint), isFalse);
      final slot = jsonEncode({'owner': a, 'values': values});
      await prefs.setString(slotKey, slot);
      await prefs.setString(ownerKey, a);
      await prefs.setString(
        stateKey,
        jsonEncode({
          'version': 1,
          'nextGen': 1,
          'activeScopeProvenanceOwner': a,
          'pendingOwner': null,
          'pendingGen': null,
          'settledOwner': a,
          'settledGen': 1,
          'settledLegacyMarkerOwner': null,
          'rawBackupPendingOwners': const <String>[],
          'accounts': {
            a: {'requiresRecoveryAck': true},
          },
        }),
      );

      final failingRepo = _FailAfterStageIRepo()..throwOnCommit = true;
      final recovered = await openStore(
        settings: settings,
        repository: failingRepo,
      );
      expect(prefs.getString(journalKey), oldJournal);
      expect(prefs.getString(slotKey), slot);
      expect(recovered.session.hasUnverifiedCheckpointCopy, isTrue);
      expect(
        await recovered.home.setAssignmentsHidden([edited.id], true),
        isTrue,
      );
      expect(
        await recovered.session.clearCloudCheckpointRecoveryBackup(
          recovered.session.accountEpoch,
          recovered.session.cloudCheckpointRecoveryFingerprint!,
        ),
        isTrue,
      );
      await recovered.cloudSync.syncManualEntriesNow();
      expect(failingRepo.commitAttempts, 1);
      expect(
        recovered.syncController.hiddenAssignments.map((record) => record.id),
        unorderedEquals([hidden.id, edited.id]),
      );
      final cold = await openStore(settings: settings);
      expect(
        cold.syncController.hiddenAssignments.map((record) => record.id),
        unorderedEquals([hidden.id, edited.id]),
      );
      expect(
        (await cold.cloudSync.syncManualEntriesNow()).status,
        CloudSyncStatus.synced,
      );
      expect(cold.home.pinnedAssignments.keys, contains(newCloudPin));
      expect(cold.syncController.hiddenAssignments.map((record) => record.id), [
        edited.id,
      ]);
      expect(prefs.getString(slotKey), slot);
      expect(prefs.getString(archiveKey), archive);
    },
  );

  for (final editAfterReturn in [false, true]) {
    test(
      'a failed marker removal preserves the only copy across later switches (edit=$editAfterReturn)',
      () async {
        TestStorageSeeder.seedRaw(mixed());
        final native = _SwitchingNative();
        final original = SharedPreferencesStorePlatform.instance;
        addTearDown(() => SharedPreferencesStorePlatform.instance = original);
        final backend = _ReviewFailure(await original.getAll())
          ..rejectMarkerRemoval = true;
        SharedPreferencesStorePlatform.instance = backend;
        final store = await openStore(native: native);
        await login(store, 'B');
        expect(store.session.account, 'B');
        final copyKey = 'flutter.$unverifiedPrefix$a';
        final copy = (await backend.getAll())[copyKey];
        expect(copy, contains('active-mixed'));
        backend.rejectMarkerRemoval = false;
        await login(store, 'A');
        expect(store.session.account, 'A');
        expect(
          (await (store.accountSessionRepository as LocalAssignmentRepository)
                  .loadNotebook())
              .entries
              .single
              .id,
          'only-A',
        );
        if (editAfterReturn) {
          await save(store, [_entry('only-A'), _entry('edited-after-return')]);
        }
        await login(store, 'B');
        final disk = await backend.getAll();
        expect(store.session.accountHash, b);
        expect(native.active, b);
        expect(disk[copyKey], copy);
        if (editAfterReturn) {
          expect(
            disk['flutter.$archivePrefix$a'],
            contains('edited-after-return'),
          );
        }
      },
    );
  }

  test(
    'logout deactivates active scope while preserving quarantine records when marker deletion fails',
    () async {
      TestStorageSeeder.seedRaw(mixed());
      final original = SharedPreferencesStorePlatform.instance;
      addTearDown(() => SharedPreferencesStorePlatform.instance = original);
      final backend = _ReviewFailure(await original.getAll())
        ..rejectMarkerRemoval = true;
      SharedPreferencesStorePlatform.instance = backend;
      final store = await openStore(native: _SwitchingNative());
      await login(store, 'B');
      expect(store.session.account, 'B');
      expect(
        (await backend.getAll())['flutter.$unverifiedPrefix$a'],
        isNotNull,
      );
      await store.session.logout();
      final disk = await backend.getAll();
      expect(
        await store.sessionController.sessionStore.readChaoxingAccount(),
        isNull,
      );
      expect(disk['flutter.$recoveryOwner'], a);
      expect(disk['flutter.$ownerKey'], isNull);
      // Policy 2A: quarantine & formal archives stay intact across logout.
      expect(disk['flutter.$unverifiedPrefix$a'], contains('active-mixed'));
      final archivedA =
          jsonDecode(disk['flutter.$archivePrefix$a'] as String)
              as Map<String, dynamic>;
      expect(archivedA['trustedProvenance'], 1);
      expect(
        (archivedA['values'] as Map<String, dynamic>)['notebook_v1'],
        book('only-A'),
      );
      expect((await openStore()).session.isAuthenticated, isFalse);
    },
  );

  test(
    'a failed pin decode during import cannot overwrite a peer repair',
    () async {
      final repo = _ReviewHooks();
      final store = await openStore(repository: repo);
      final x = _entry('pin-x'), y = _entry('pin-y');
      await save(store, [x, y]);
      expect(await store.home.toggleManualPin(x), isTrue);
      final prefs = await SharedPreferences.getInstance();
      final good = prefs.getString(_pinV2)!;
      const damaged = '{unreadable';
      repo.afterImport = () => prefs.setString(_pinV2, damaged);
      final backup = BackupSnapshot.create(
        owner: BackupSnapshot.ownerFor(_account),
        records: const [],
        hidden: const {},
        courses: const [],
        unfollowed: const {},
        reminderOffsets: const [10],
        autoSyncIntervalMinutes: 30,
        createdAt: _now,
      );
      expect(await store.session.restoreLocalBackup(backup), isTrue);
      expect(prefs.getString('${_pinV2}_recovery_backup'), damaged);
      final peer = LocalAssignmentRepository();
      await peer.savePinnedAssignments(
        PinnedAssignments.decode(good),
        _account,
      );
      expect((await peer.loadPinnedAssignments(_account)).keys, [
        'manual:pin-x',
      ]);
      await store.home.toggleManualPin(y);
      expect(
        (await peer.loadPinnedAssignments(_account)).keys,
        contains('manual:pin-x'),
      );
    },
  );

  for (final repair in [false, true]) {
    test(
      'RV7 existing damaged pins do not block import edits (repair=$repair)',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final bootstrap = await openStore();
        final x = _entry('x'), y = _entry('y');
        await save(bootstrap, [x, y]);
        expect(await bootstrap.home.toggleManualPin(x), isTrue);
        final good = PinnedAssignments.decode(prefs.getString(_pinV2)!);
        const broken = '{broken';
        await prefs.setString(_pinV2, broken);
        final store = await openStore();
        expect(
          (store.accountSessionRepository as LocalAssignmentRepository)
              .recoveryWarning,
          isNotNull,
        );

        Future<bool> todo(String id) => store.notebook.saveNotebook(
          (book) => book.withEntries([...book.entries, _entry(id)]),
          store.session.accountEpoch,
        );
        Future<bool> plan(String id) => store.notebook.savePersonal(
          (workspace) => PersonalWorkspace(
            plans: [...workspace.plans, DailyPlanItem(id, '2026-12-01', 20)],
          ),
          store.session.accountEpoch,
        );
        final before = [
          await todo('before-import'),
          await plan('before-import'),
        ];
        final backup = BackupSnapshot.create(
          owner: BackupSnapshot.ownerFor(_account),
          records: const [],
          hidden: const {},
          courses: const [],
          unfollowed: const {},
          reminderOffsets: const [10],
          autoSyncIntervalMinutes: 30,
          createdAt: _now,
        );
        final imported = await store.session.restoreLocalBackup(backup);
        expect(prefs.getString(_pinV2), broken);
        final after = [
          await todo('after-import'),
          await plan('after-import'),
          await store.home.saveHomeFilters(
            const HomeFilters(query: 'f'),
            store.session.accountEpoch,
          ),
          await todo('retry'),
        ];
        final peer = LocalAssignmentRepository();
        if (repair) await peer.savePinnedAssignments(good, _account);
        final again = [
          await plan('after-peer'),
          await todo('after-peer'),
          await store.session.restoreLocalBackup(backup),
        ];
        final cold = await openStore();
        final coldSaved = await cold.notebook.saveNotebook(
          (book) => book.withEntries([...book.entries, _entry('after-cold')]),
          cold.session.accountEpoch,
        );

        expect(before, [true, true]);
        expect(imported, isTrue);
        expect(after, [true, true, true, true]);
        expect(again, [true, true, true]);
        expect(coldSaved, isTrue);
        expect(
          (await peer.loadNotebook()).entries.map((entry) => entry.id),
          containsAll([
            'before-import',
            'after-import',
            'retry',
            'after-peer',
            'after-cold',
          ]),
        );
        expect(
          (await peer.loadPersonalWorkspace()).plans.map(
            (item) => item.assignmentId,
          ),
          containsAll(['before-import', 'after-import', 'after-peer']),
        );
        expect((await peer.loadHomeFilters()).query, 'f');
        if (repair) {
          expect((await peer.loadPinnedAssignments(_account)).keys, [
            'manual:x',
          ]);
        } else {
          expect(prefs.getString(_pinV2), broken);
        }
      },
    );
  }

  for (final damagedJournal in [true, false]) {
    test(
      'an unrelated recovery warning does not reject import edits (journal=$damagedJournal)',
      () async {
        final store = await openStore();
        final entry = _entry('pin-x');
        await save(store, [entry]);
        final prefs = await SharedPreferences.getInstance();
        if (damagedJournal) {
          await prefs.setString(
            'chaoxing_journal_v2',
            '{"schemaVersion":2,"records":[false],"hidden":[],"lastSync":null}',
          );
          await (store.accountSessionRepository as LocalAssignmentRepository)
              .loadJournal();
        } else {
          await prefs.setString('personal_workspace_v1', '{damaged');
          await (store.accountSessionRepository as LocalAssignmentRepository)
              .loadPersonalWorkspace();
        }
        expect(
          (store.accountSessionRepository as LocalAssignmentRepository)
              .recoveryWarning,
          isNotNull,
        );
        final backup = BackupSnapshot.create(
          owner: BackupSnapshot.ownerFor(_account),
          records: const [],
          hidden: const {},
          courses: const [],
          unfollowed: const {},
          reminderOffsets: const [10],
          autoSyncIntervalMinutes: 30,
          createdAt: _now,
        );
        expect(await store.session.restoreLocalBackup(backup), isTrue);
        for (final id in ['after-import', 'after-retry']) {
          expect(
            await store.notebook.saveNotebook(
              (book) => book.withEntries([...book.entries, _entry(id)]),
              store.session.accountEpoch,
            ),
            isTrue,
          );
        }
        expect(await store.home.toggleManualPin(entry), isTrue);
        expect(
          (await (store.accountSessionRepository as LocalAssignmentRepository)
                  .loadNotebook())
              .entries
              .map((e) => e.id),
          ['pin-x', 'after-import', 'after-retry'],
        );
        expect(
          (await (store.accountSessionRepository as LocalAssignmentRepository)
                  .loadPinnedAssignments(_account))
              .keys,
          ['manual:pin-x'],
        );
      },
    );
  }

  test(
    'saving filters during a cloud push preserves the committed value',
    () async {
      final repo = _AfterCloudPushCheck();
      final store = await openStore(repository: repo);
      await store.cloudSync.enableCloudSyncWithNewKey();
      await save(store, [_entry('outbound')]);
      final original = SharedPreferencesStorePlatform.instance;
      addTearDown(() => SharedPreferencesStorePlatform.instance = original);
      final backend = _ReadWriteRace(await original.getAll());
      SharedPreferencesStorePlatform.instance = backend;
      repo.afterCheck = () => backend.capture = true;
      final entered = Completer<void>(), proceed = Completer<void>();
      server.beforePush = () async {
        entered.complete();
        await proceed.future;
      };
      final sync = store.cloudSync.syncManualEntriesNow();
      await Future.any([backend.gotRead.future, entered.future]);
      final readWasInFlight = backend.gotRead.isCompleted;
      if (!readWasInFlight) backend.capture = false;
      final saved = store.home.saveHomeFilters(
        const HomeFilters(query: 'new-filter'),
        store.session.accountEpoch,
      );
      await backend.issuingWrite.future;
      if (readWasInFlight) {
        backend.replyRead.complete();
        await entered.future;
      }
      backend.replyWrite.complete();
      expect(await saved, isTrue);
      final observed = (await repo.loadHomeFilters()).query;
      final raw = (await backend.getAll())['flutter.home_filters_v1'] as String;
      proceed.complete();
      await sync;
      expect(observed, HomeFilters.decode(raw).query);
      expect(observed, 'new-filter');
    },
  );

  test('queued cloud fuse check cannot roll back a saved notebook', () async {
    await TestStorageSeeder.seedThroughRepositories(
      activeAccount: 'A',
      notebook: StudyNotebook(entries: [_entry('old')]),
    );
    final repo = LocalAssignmentRepository();
    await repo.activateAccount('A');
    final original = SharedPreferencesStorePlatform.instance;
    addTearDown(() => SharedPreferencesStorePlatform.instance = original);
    final backend = _ReadWriteRace(await original.getAll())
      ..watched = 'flutter.notebook_v1';
    SharedPreferencesStorePlatform.instance = backend;
    late Future<bool> allowed;
    final write = repo.saveTrackedNotebook(
      'A',
      (_) {
        allowed = repo.cloudPushIsAllowed('A', canCommit: () async => true);
        return StudyNotebook(entries: [_entry('new')]);
      },
      now: _now,
      canCommit: () async => true,
    );
    await backend.issuingWrite.future;
    backend.replyWrite.complete();
    await write;
    expect(await allowed, isTrue);
    await repo.activateAccount('B', previousAccount: 'A');
    await repo.activateAccount('A', previousAccount: 'B');
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    expect((await repo.loadNotebook()).entries.single.id, 'new');
  });

  test(
    'failed unverified copy rolls back login and retries the durable write',
    () async {
      TestStorageSeeder.seedRaw({
        ownerKey: a,
        'journal_account_switch_recovery_state_v1': jsonEncode({
          'version': 1,
          'nextGen': 0,
          'activeScopeProvenanceOwner': a,
          'rawBackupPendingOwners': <String>[],
          'accounts': <String, Object?>{},
        }),
        '$archivePrefix$a': arc(a, book('only-A')),
        '$archivePrefix$b': arc(b, book('only-B')),
        'notebook_v1': book('only-A'),
      });
      final native = _SwitchingNative();
      final store = await openStore(native: native);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('notebook_v1', book('active-mixed'));
      await prefs.setString(_checkpoint, '{interrupted');
      final original = SharedPreferencesStorePlatform.instance;
      addTearDown(() => SharedPreferencesStorePlatform.instance = original);
      final backend = _ReviewFailure(await original.getAll())
        ..rejectCopyOnce = 'flutter.$unverifiedPrefix$a';
      SharedPreferencesStorePlatform.instance = backend;
      await login(store, 'B');
      var disk = await backend.getAll();
      expect(store.session.accountHash, a);
      expect(native.active, a);
      expect(disk['flutter.$ownerKey'], a);
      expect(disk['flutter.notebook_v1'], book('active-mixed'));
      expect(disk['flutter.$unverifiedPrefix$a'], isNull);
      await login(store, 'B');
      disk = await backend.getAll();
      expect(store.session.accountHash, b);
      expect(native.active, b);
      expect(disk['flutter.$ownerKey'], b);
      expect(disk['flutter.notebook_v1'], book('only-B'));
      expect(disk['flutter.$unverifiedPrefix$a'], contains('active-mixed'));
    },
  );

  test(
    'a cached failed copy is rewritten when the same repository retries',
    () async {
      TestStorageSeeder.seedRaw(mixed());
      final repo = LocalAssignmentRepository();
      final original = SharedPreferencesStorePlatform.instance;
      addTearDown(() => SharedPreferencesStorePlatform.instance = original);
      final key = 'flutter.$unverifiedPrefix$a';
      final backend = _ReviewFailure(await original.getAll())
        ..rejectCopyOnce = key;
      SharedPreferencesStorePlatform.instance = backend;
      await expectLater(
        repo.activateAccount('B', previousAccount: 'A'),
        throwsA(isA<LocalStorageWriteException>()),
      );
      expect((await backend.getAll())[key], isNull);
      await repo.activateAccount('B', previousAccount: 'A');
      final disk = await backend.getAll();
      expect(disk[key], contains('active-mixed'));
      expect(disk['flutter.$ownerKey'], b);
    },
  );

  test(
    'clearing a damaged checkpoint still protects the official archive',
    () async {
      TestStorageSeeder.seedRaw({
        ...mixed(),
        scopes: ['prior1', 'prior2', 'prior3'],
      });
      final store = await openStore();
      final firstFingerprint =
          store.session.cloudCheckpointRecoveryFingerprint!;
      expect(
        await store.session.clearCloudCheckpointRecoveryBackup(
          store.session.accountEpoch,
          firstFingerprint,
        ),
        isTrue,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('$unverifiedPrefix$a'), contains('active-mixed'));
      await login(store, 'B');
      expect(store.session.account, 'B');
      expect(prefs.getString('$unverifiedPrefix$a'), contains('active-mixed'));
      await login(store, 'A');
      final archivedA =
          jsonDecode(prefs.getString('$archivePrefix$a')!)
              as Map<String, dynamic>;
      expect(archivedA['trustedProvenance'], 1);
      expect(
        (archivedA['values'] as Map<String, dynamic>)['notebook_v1'],
        book('only-A'),
      );
      expect(
        (await (store.accountSessionRepository as LocalAssignmentRepository)
                .loadNotebook())
            .entries
            .single
            .id,
        'only-A',
      );
    },
  );

  test(
    'failed marker removal after commit keeps native, Store and disk aligned',
    () async {
      TestStorageSeeder.seedRaw({
        ownerKey: a,
        'journal_account_switch_recovery_state_v1': jsonEncode({
          'version': 1,
          'nextGen': 0,
          'activeScopeProvenanceOwner': a,
          'rawBackupPendingOwners': <String>[],
          'accounts': <String, Object?>{},
        }),
        '$archivePrefix$a': arc(a, book('only-A')),
        '$archivePrefix$b': arc(b, book('only-B')),
        'notebook_v1': book('only-A'),
      });
      final native = _SwitchingNative();
      final store = await openStore(native: native);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('notebook_v1', book('active-mixed'));
      await prefs.setString(_checkpoint, '{interrupted');
      final original = SharedPreferencesStorePlatform.instance;
      addTearDown(() => SharedPreferencesStorePlatform.instance = original);
      final backend = _ReviewFailure(await original.getAll())
        ..rejectMarkerRemoval = true;
      SharedPreferencesStorePlatform.instance = backend;
      await login(store, 'B');
      final disk = await backend.getAll();
      expect(backend.markerRemovals, 1);
      expect(store.session.accountHash, b);
      expect(native.active, b);
      expect(disk['flutter.$ownerKey'], b);
      expect(disk['flutter.notebook_v1'], book('only-B'));
      expect(disk['flutter.$recoveryOwner'], a);
    },
  );

  test(
    'logout preserves quarantine copies and recovery history under Policy 2A until settled',
    () async {
      TestStorageSeeder.seedRaw({
        ...mixed(),
        scopes: ['prior'],
        backupKey: '{first',
        '$unverifiedPrefix$b': arc(b, book('extra')),
      });
      final store = await openStore();
      await login(store, 'B');
      expect(store.session.account, 'B');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('$unverifiedPrefix$a'), isTrue);
      expect(prefs.containsKey(history), isTrue);
      await store.session.logout();
      await prefs.reload();
      expect(store.session.account, isNull);
      expect(prefs.containsKey(ownerKey), isFalse);
      // Policy 2A: unverified copies & recovery backups survive logout.
      expect(prefs.containsKey('$unverifiedPrefix$a'), isTrue);
      expect(prefs.containsKey('$unverifiedPrefix$b'), isTrue);
      expect(prefs.containsKey(backupKey), isTrue);
      expect(prefs.containsKey(history), isTrue);
    },
  );

  test('full original history allows login and confirmed clear', () async {
    const originals = ['{second', '{third', '{fourth'];
    TestStorageSeeder.seedRaw({
      ...mixed(),
      backupKey: '{first',
      history: originals,
    });
    final store = await openStore();
    final prefs = await SharedPreferences.getInstance();
    expect(store.session.isAuthenticated, isTrue);
    expect(prefs.containsKey(_checkpoint), isFalse);
    expect(prefs.getString(backupKey), '{first');
    expect(prefs.getStringList(history), originals);
    expect(
      await store.session.clearCloudCheckpointRecoveryBackup(
        store.session.accountEpoch,
        store.session.cloudCheckpointRecoveryFingerprint!,
      ),
      isTrue,
    );
    expect(prefs.containsKey(backupKey), isFalse);
    expect(prefs.containsKey(history), isFalse);
    await login(store, 'B');
    expect(store.session.account, 'B');
    final archivedA =
        jsonDecode(prefs.getString('$archivePrefix$a')!)
            as Map<String, dynamic>;
    expect(archivedA['trustedProvenance'], 1);
    expect(
      (archivedA['values'] as Map<String, dynamic>)['notebook_v1'],
      book('only-A'),
    );
  });

  test(
    'a missing owner claim quarantines doubtful active scope and restores formal archive',
    () async {
      TestStorageSeeder.seedRaw(mixed()..remove(ownerKey));
      final repo = LocalAssignmentRepository();
      final prefs = await SharedPreferences.getInstance();
      await repo.activateAccount('A', previousAccount: 'A');
      expect((await repo.loadNotebook()).entries.single.id, 'only-A');
      expect(prefs.getString('$unverifiedPrefix$a'), contains('active-mixed'));
      await repo.activateAccount('B', previousAccount: 'A');
      await repo.activateAccount('A', previousAccount: 'B');
      expect((await repo.loadNotebook()).entries.single.id, 'only-A');
      expect(prefs.getString('$unverifiedPrefix$a'), contains('active-mixed'));
    },
  );

  test(
    'a persistent marker write error leaves recovery clear blocked and logout preserves raw fence',
    () async {
      TestStorageSeeder.seedRaw(mixed());
      final original = SharedPreferencesStorePlatform.instance;
      addTearDown(() => SharedPreferencesStorePlatform.instance = original);
      final backend = _ReviewFailure(await original.getAll())
        ..rejectMarkerWrite = true;
      SharedPreferencesStorePlatform.instance = backend;
      final first = await openStore();
      final restarted = await openStore();
      for (final store in [first, restarted]) {
        expect(store.session.isAuthenticated, isTrue);
        expect(store.session.cloudCheckpointRecoveryFingerprint, isNotNull);
        expect(
          (store.accountSessionRepository as LocalAssignmentRepository)
              .syncCheckpointNeedsRecovery,
          isTrue,
        );
      }
      expect(
        await restarted.session.clearCloudCheckpointRecoveryBackup(
          restarted.session.accountEpoch,
          restarted.session.cloudCheckpointRecoveryFingerprint!,
        ),
        isFalse,
      );
      final disk = await backend.getAll();
      expect(disk['flutter.$_checkpoint'], '{interrupted');
      expect(
        (restarted.accountSessionRepository as LocalAssignmentRepository)
            .syncCheckpointNeedsRecovery,
        isTrue,
      );
      await login(restarted, 'B');
      expect(restarted.session.account, 'A');
      expect(restarted.session.error, contains('未能保存账号本机记录，原记录已保留'));
      expect((await backend.getAll())['flutter.$ownerKey'], a);
      expect(
        (await backend.getAll())['flutter.$archivePrefix$a'],
        arc(a, book('only-A')),
      );
      await restarted.session.logout();
      expect(restarted.session.account, isNull);
      final remaining = await backend.getAll();
      // Policy 2A: S1 raw damaged checkpoint remains intact for lossless
      // quarantine on the next login instead of being wiped during logout.
      expect(remaining['flutter.$_checkpoint'], '{interrupted');
      expect(remaining['flutter.$archivePrefix$a'], arc(a, book('only-A')));
    },
  );

  test(
    'ASTRA normal restore must preserve an existing pin after its reload fails',
    () async {
      final repo = _ReviewHooks();
      final store = await openStore(repository: repo);
      final x = _entry('pin-x'), y = _entry('pin-y');
      await save(store, [x, y]);
      expect(await store.home.toggleManualPin(x), isTrue);
      repo.afterImport = () => repo.rejectPinLoad = true;
      final backup = BackupSnapshot.create(
        owner: BackupSnapshot.ownerFor(_account),
        records: const [],
        hidden: const {},
        courses: const [],
        unfollowed: const {},
        reminderOffsets: const [10],
        autoSyncIntervalMinutes: 30,
        createdAt: _now,
      );
      expect(await store.session.restoreLocalBackup(backup), isTrue);
      final observer = LocalAssignmentRepository();
      expect((await observer.loadPinnedAssignments(_account)).keys, [
        'manual:pin-x',
      ]);
      final saved = await store.home.toggleManualPin(y);
      final keys = (await observer.loadPinnedAssignments(_account)).keys;
      expect(saved, isFalse);
      expect(keys, ['manual:pin-x']);
      repo.rejectPinLoad = false;
      expect(await store.home.toggleManualPin(y), isTrue);
      expect(
        (await observer.loadPinnedAssignments(_account)).keys,
        unorderedEquals(['manual:pin-x', 'manual:pin-y']),
      );
    },
  );

  test(
    'ASTRA partial journal warning must not lock a notebook-only publication',
    () async {
      final store = await openStore();
      await store.cloudSync.enableCloudSyncWithNewKey();
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      await _Remote(server, await _keys(code)).edit(_entry('remote-only'));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'chaoxing_journal_v2',
        jsonEncode({
          'schemaVersion': 2,
          'records': [false],
          'hidden': [],
          'lastSync': null,
        }),
      );
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .loadJournal();
      expect(
        (store.accountSessionRepository as LocalAssignmentRepository)
            .recoveryWarning,
        isNotNull,
      );
      final result = await store.cloudSync.syncManualEntriesNow();
      expect(
        (await (store.accountSessionRepository as LocalAssignmentRepository)
                .loadNotebook())
            .entries
            .map((e) => e.id),
        contains('remote-only'),
      );
      final write = await store.notebook.saveNotebook(
        (book) => book.withEntries([...book.entries, _entry('after')]),
        store.session.accountEpoch,
      );
      await prefs.setString(
        'chaoxing_journal_v2',
        jsonEncode({
          'schemaVersion': 2,
          'records': [],
          'hidden': [],
          'lastSync': null,
        }),
      );
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .loadJournal();
      final second = await store.notebook.saveNotebook(
        (book) => book.withEntries([...book.entries, _entry('retry')]),
        store.session.accountEpoch,
      );
      expect(result.status, CloudSyncStatus.synced);
      expect([write, second], [true, true]);
      expect(
        (await (store.accountSessionRepository as LocalAssignmentRepository)
                .loadNotebook())
            .entries
            .map((e) => e.id),
        containsAll(['remote-only', 'after', 'retry']),
      );
    },
  );

  test(
    'ASTRA pause at last settings write lease release must prevent outbound batch',
    () async {
      final native = _NativeSession();
      final repo = _ReviewHooks(native);
      final settings = SettingsServer();
      final store = await openStore(
        native: native,
        settings: settings,
        repository: repo,
      );
      await store.cloudSync.enableCloudSyncWithNewKey();
      await repo.saveCourseTermPreferences(
        CourseTermPreferences(entries: {'7:8': _archived}),
        _account,
      );
      final before = settings.batches.length;
      Future<CloudSyncResult>? pause;
      var sentAfterPause = false;
      settings.beforePush = () async {
        sentAfterPause = pause != null;
      };
      repo.armDuringProgress = () {
        native.onWriteRelease = () {
          pause = store.cloudSync.disableCloudSync();
        };
      };
      await store.cloudSync.syncManualEntriesNow();
      expect(pause, isNotNull);
      await pause;
      expect(settings.batches.length, before);
      expect(sentAfterPause, isFalse);
    },
  );

  for (final manual in [true, false]) {
    test(
      'peer fuse after lease release can leave one outbound batch manual=$manual',
      () async {
        final native = _PeerRelease();
        final repo = _ArmLastCheck(native);
        final peer = LocalAssignmentRepository(
          backgroundReminderGateway: native,
        )..crossEngineLockEnabled = true;
        final settings = SettingsServer();
        final store = await openStore(
          repository: repo,
          native: native,
          settings: settings,
        );
        await store.cloudSync.enableCloudSyncWithNewKey();
        if (manual) {
          await save(store, [_entry('unsent')]);
        } else {
          await repo.saveCourseTermPreferences(
            CourseTermPreferences(entries: {'7:8': _archived}),
            _account,
          );
        }
        final prefs = await SharedPreferences.getInstance();
        final initial = manual ? server.pushCalls : settings.batches.length;
        var interleaved = false;
        repo.arm = () {
          native.afterUnlock = () async {
            await prefs.setString(_checkpoint, '{damaged');
            await expectLater(peer.loadNotebook(), throwsStateError);
            await peer.activateAccount(_account);
            expect(peer.syncCheckpointNeedsRecovery, isTrue);
            interleaved = true;
          };
        };
        await store.cloudSync.syncManualEntriesNow();
        expect(interleaved, isTrue);
        expect(prefs.getString('${_checkpoint}_recovery_backup'), '{damaged');
        final extra =
            (manual ? server.pushCalls : settings.batches.length) - initial;
        expect(extra, 1);
      },
    );
  }
  test(
    'first push waits for the Android key receipt and a lost acknowledgment can be retried',
    () async {
      final native = _AndroidKeys();
      final persisting = _Block();
      native.beforeWrite = () async {
        await persisting.pause();
        return true;
      };
      final store = await openStore(androidKeys: true);
      await save(store, [_entry('existing')]);
      final entered = Completer<void>();
      final release = Completer<void>();
      server.beforePush = () async {
        final hash = AccountIdentity.hash(_account);
        final key = await SecureSessionStore.withAndroidCloudKeys()
            .readCloudSyncMasterKey(hash, alternate: false);
        final prefs = await SharedPreferences.getInstance();
        expect(key?.length, 32);
        expect(jsonDecode(prefs.getString(_prefsMeta)!)['enabled'], isTrue);
        entered.complete();
        await release.future;
      };
      server.afterPush = (_) {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
      final enable = store.cloudSync.enableCloudSyncWithNewKey();
      await persisting.entered.future;
      expect(server.pullCalls, 0);
      expect(server.pushCalls, 0);
      expect(store.cloudSync.cloudSyncState.enabled, isFalse);
      expect(store.cloudSync.cloudSyncState.hasRecoveryCode, isFalse);
      persisting.release.complete();
      await entered.future;
      final edit = store.notebook.saveNotebook(
        (book) => book.withEntries([...book.entries, _entry('during-enable')]),
        store.session.accountEpoch,
      );
      release.complete();
      expect((await enable).status, CloudSyncStatus.unavailable);
      expect(await edit, isTrue);
      expect(store.cloudSync.cloudSyncState.pendingCount, 2);
      expect(store.cloudSync.cloudSyncState.lastSyncedAt, isNull);
      final reopened = await openStore(androidKeys: true);
      final code = (await reopened.cloudSync.exportCloudSyncRecoveryCode())!;
      final keys = await _keys(code);
      expect(server.items(keys).single.entryId, 'existing');
      server.beforePush = null;
      server.afterPush = null;

      await reopened.sync.runDueAutoSync();
      expect(
        (await reopened.cloudSync.syncManualEntriesNow()).status,
        CloudSyncStatus.synced,
      );
      expect(server.items(keys).map((row) => row.entryId).toSet(), {
        'existing',
        'during-enable',
      });
      expect(reopened.cloudSync.cloudSyncState.pendingCount, 0);
      final backup = jsonDecode(
        (await (store.accountSessionRepository as LocalAssignmentRepository)
                .createBackupSnapshot(_account))
            .encode(),
      );
      expect(backup['notebook']['version'], 1);
      expect(
        backup['notebook']['entries'].every((e) => e.length == 10),
        isTrue,
      );
      expect(jsonEncode(backup).contains(code), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys().any((key) => key.startsWith('cloudSyncMasterKey_')),
        isFalse,
      );
      final key = CloudSyncRecoveryCode.parse(code).masterKeyBytes;
      final settings = jsonDecode(prefs.getString(_prefsMeta)!);
      expect(settings['vaultId'] == keys.vaultId, isTrue);
      final writerSeed = settings['localWriterSeed'] as String;
      expect(jsonEncode(backup).contains(writerSeed), isFalse);
      expect(
        server
            .items(keys)
            .any((row) => jsonEncode(row.envelope).contains(writerSeed)),
        isFalse,
      );
      expect(jsonEncode(backup).contains(keys.vaultId), isFalse);
      expect(prefs.getString(_prefsMeta)!.contains(keys.authProof), isFalse);
      expect(
        prefs.getKeys().any(
          (name) => '${prefs.get(name)}'.contains(base64Encode(key)),
        ),
        isFalse,
      );
    },
  );

  test(
    'foreground edits debounce into one push and pause cancels it',
    () async {
      final store = await openStore();
      await store.cloudSync.enableCloudSyncWithNewKey();
      await store.cloudSync.refreshCloudFromHome();
      store.cloudSync.setCloudForegroundActive(true);
      final initial = server.pushCalls;
      final pushed = Completer<void>();
      server.afterPush = (_) => pushed.complete();
      await save(store, [_entry('first')]);
      await save(store, [_entry('first'), _entry('second')]);
      expect(server.pushCalls, initial);
      expect(store.cloudSync.hasUnsyncedCloudChanges, isTrue);
      await pushed.future.timeout(const Duration(seconds: 8));
      await store.cloudSync.syncManualEntriesNow();
      expect(server.pushCalls, initial + 1);
      expect(store.cloudSync.hasUnsyncedCloudChanges, isFalse);

      await save(store, [_entry('first'), _entry('second'), _entry('third')]);
      await store.cloudSync.disableCloudSync();
      await Future<void>.delayed(const Duration(milliseconds: 4200));
      expect(server.pushCalls, initial + 1);
      expect(store.cloudSync.cloudSyncState.pendingCount, 1);
    },
  );

  for (final failure in ['false', 'exception', 'missing plugin']) {
    test(
      'Android first write failure ($failure) prevents any transport call',
      () async {
        if (failure != 'missing plugin') {
          _AndroidKeys().beforeWrite = () async {
            if (failure == 'exception') {
              throw PlatformException(code: 'cloud_sync_key_storage_failed');
            }
            return false;
          };
        }
        final store = await openStore(androidKeys: true);
        await save(store, [_entry('retained')]);

        for (var attempt = 0; attempt < 2; attempt++) {
          await expectLater(
            store.cloudSync.enableCloudSyncWithNewKey(),
            throwsA(isA<CloudSyncStorageException>()),
          );
          expect(store.cloudSync.cloudSyncState.hasStorageError, isTrue);
          expect(store.cloudSync.cloudSyncState.enabled, isFalse);
          expect(store.cloudSync.cloudSyncState.hasRecoveryCode, isFalse);
          expect(await store.cloudSync.exportCloudSyncRecoveryCode(), isNull);
        }
        expect(server.pullCalls, 0);
        expect(server.pushCalls, 0);
        expect(store.notebook.notebook.entries.single.id, 'retained');
        expect(
          (await (store.accountSessionRepository as LocalAssignmentRepository)
                  .loadNotebook())
              .entries
              .single
              .id,
          'retained',
        );
        expect(
          (await SharedPreferences.getInstance()).getString(_prefsMeta),
          isNull,
        );
        expect((await _secure.readAll()).keys, ['chaoxingAccount']);
      },
    );
  }

  for (final failure in [
    'missing',
    'native exception',
    'invalid length',
    'key for another vault',
  ]) {
    test(
      'cold-start key failure ($failure) permits only explicit vault recovery',
      () async {
        final native = _AndroidKeys();
        final store = await openStore(androidKeys: true);
        await save(store, [_entry('retained')]);
        await store.cloudSync.enableCloudSyncWithNewKey();
        final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
        final remote = _Remote(server, await _keys(code));
        await remote.edit(_entry('retained', title: 'remote edit'));
        await save(store, [
          _entry('retained', title: 'local edit'),
          _entry('only-local'),
        ]);
        final pulls = server.pullCalls;
        final pushes = server.pushCalls;
        final primary = native.slots.keys.single;
        final alternate = '${primary}_alternate';
        native.slots[alternate] = Uint8List(32);
        switch (failure) {
          case 'native exception':
            native.beforeRead = (slot) {
              if (slot == primary) {
                throw PlatformException(code: 'cloud_sync_key_storage_failed');
              }
            };
          case 'invalid length':
            native.slots[primary] = Uint8List(1);
          case 'missing':
            native.slots.remove(primary);
          case 'key for another vault':
            native.slots[primary] =
                CloudSyncRecoveryCode.generate().masterKeyBytes;
        }

        final reopened = await openStore(androidKeys: true);
        final prefs = await SharedPreferences.getInstance();
        final original = {
          for (final key in prefs.getKeys()) key: prefs.get(key),
        };
        final slotsBefore = Map.of(native.slots);
        void expectUnchanged() {
          expect({
            for (final key in prefs.getKeys()) key: prefs.get(key),
          }, original);
          expect(native.slots, slotsBefore);
          expect(reopened.cloudSync.cloudSyncState.hasRecoveryCode, isFalse);
          expect(reopened.cloudSync.cloudSyncState.hasStorageError, isTrue);
          expect(
            reopened.notebook.notebook.entries.map((e) => e.title).toSet(),
            {'local edit', 'only-local'},
          );
        }

        expect(reopened.cloudSync.cloudSyncState.hasStorageError, isTrue);
        expect(reopened.cloudSync.cloudSyncState.hasRecoveryCode, isFalse);
        expect(await reopened.cloudSync.exportCloudSyncRecoveryCode(), isNull);
        await expectLater(
          reopened.cloudSync.syncManualEntriesNow(),
          throwsA(isA<CloudSyncStorageException>()),
        );
        await expectLater(
          reopened.cloudSync.enableCloudSyncWithNewKey(),
          throwsA(isA<CloudSyncStorageException>()),
        );
        await expectLater(
          reopened.cloudSync.resumeCloudSync(),
          throwsA(isA<CloudSyncStorageException>()),
        );
        expect(server.pullCalls, pulls);
        expect(server.pushCalls, pushes);

        expect(
          (await reopened.cloudSync.enableCloudSyncWithRecoveryCode(
            'invalid',
          )).status,
          CloudSyncStatus.invalidLocalData,
        );
        expect(server.pullCalls, pulls);
        expectUnchanged();
        final unrelated = CloudSyncRecoveryCode.generate().format();
        expect(
          (await reopened.cloudSync.enableCloudSyncWithRecoveryCode(
            unrelated,
          )).status,
          CloudSyncStatus.vaultNotFound,
        );
        expect(server.pushCalls, pushes);
        expectUnchanged();
        server.afterPush = (_) {
          throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
        };
        expect(
          (await reopened.cloudSync.enableCloudSyncWithRecoveryCode(
            code,
          )).status,
          CloudSyncStatus.unavailable,
        );
        expectUnchanged();

        server.afterPush = null;
        expect(
          (await reopened.cloudSync.enableCloudSyncWithRecoveryCode(
            code,
          )).status,
          CloudSyncStatus.synced,
        );
        expect(reopened.notebook.notebook.entries.map((e) => e.title).toSet(), {
          'remote edit',
          '[冲突副本] local edit',
          'only-local',
        });
        expect(reopened.notebook.notebook.entries, hasLength(3));
        expect(
          (await (reopened.accountSessionRepository
                      as LocalAssignmentRepository)
                  .loadNotebook())
              .encode(),
          reopened.notebook.notebook.encode(),
        );
        expect(native.slots.keys, [alternate]);
        final restarted = await openStore(androidKeys: true);
        expect(
          (await restarted.cloudSync.exportCloudSyncRecoveryCode()) == code,
          isTrue,
        );
        expect(restarted.cloudSync.cloudSyncState.hasStorageError, isFalse);
      },
    );
  }

  test(
    'lost write ACK cannot revive a maximum-size entry with manual sync',
    () async {
      final store = await openStore();
      final entry = _entry('lost-ack').copyWith(updatedAt: _now);
      final available =
          24501 -
          utf8.encode(jsonEncode({...entry.toJson(), 'version': 1})).length;
      final note = '界' * (available ~/ 3) + 'x' * (available % 3);
      expect(note.length, lessThanOrEqualTo(10000));
      await save(store, [entry.copyWith(note: note)]);
      expect(
        utf8
            .encode(
              jsonEncode({
                ...store.notebook.notebook.entries.single.toJson(),
                'version': 1,
              }),
            )
            .length,
        24501,
      );
      server.afterPush = (_) {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
      expect(
        (await store.cloudSync.enableCloudSyncWithNewKey()).status,
        CloudSyncStatus.unavailable,
      );
      server.afterPush = null;
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      final otherDevice = _Remote(server, await _keys(code));
      await otherDevice.sync();
      expect(otherDevice.notebook.entries.single.title, 'lost-ack');
      expect(otherDevice.notebook.entries.single.note == note, isTrue);
      expect(server.items(otherDevice.keys).single.version, 1);

      await save(store, []);
      final before =
          (await (store.accountSessionRepository as LocalAssignmentRepository)
                  .loadCloudSyncSettings(_account, canCommit: () async => true))
              .metadata!;
      expect(before.dirtyEntryIds, {'lost-ack'});
      expect(before.tombstones, contains('lost-ack'));
      expect(before.itemVersions, isEmpty);

      // Exhaust this round's CAS budget to observe the rebased pending
      // deletion, then let the next manual sync finish it.
      server.rejectEntryId = 'lost-ack';
      final retry = await store.cloudSync.syncManualEntriesNow();
      expect(store.notebook.notebook.entries, isEmpty);
      expect(retry.status, CloudSyncStatus.conflictsPending);
      expect(retry.deleteConflictCount, 0);
      final pending =
          (await (store.accountSessionRepository as LocalAssignmentRepository)
                  .loadCloudSyncSettings(_account, canCommit: () async => true))
              .metadata!;
      expect(pending.dirtyEntryIds, {'lost-ack'});
      expect(pending.tombstones, before.tombstones);
      expect(pending.itemVersions['lost-ack']?.version, 1);

      server.rejectEntryId = null;
      expect(
        (await store.cloudSync.syncManualEntriesNow()).status,
        CloudSyncStatus.synced,
      );
      expect(server.items(otherDevice.keys).single.deleted, isTrue);
      expect(server.items(otherDevice.keys).single.version, 2);
      await otherDevice.sync();
      expect(otherDevice.notebook.entries, isEmpty);
    },
  );

  for (final (path, restart, editAgain, acknowledged) in [
    ('same-vault recovery', false, false, false),
    ('manual retry after restart', true, false, false),
    ('edit again before deleting', false, true, false),
    ('already acknowledged base', false, true, true),
  ]) {
    test('lost write ACK cannot revive an offline deletion ($path)', () async {
      final native = _AndroidKeys();
      final store = await openStore(androidKeys: true);
      await save(store, [_entry('lost-ack')]);
      if (acknowledged) {
        expect(
          (await store.cloudSync.enableCloudSyncWithNewKey()).status,
          CloudSyncStatus.synced,
        );
        await save(store, [_entry('lost-ack', title: 'sent edit')]);
      }
      server.afterPush = (_) {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
      final prefs = await SharedPreferences.getInstance();
      final priorMetadata = prefs.getString(_prefsMeta);
      final priorNotebook = prefs.getString('notebook_v1');
      final lost = acknowledged
          ? await store.cloudSync.syncManualEntriesNow()
          : await store.cloudSync.enableCloudSyncWithNewKey();
      expect(lost.status, CloudSyncStatus.unavailable);
      expect(lost.pendingCount, 1);
      if (acknowledged) {
        expect(prefs.getString(_prefsMeta) == priorMetadata, isTrue);
        expect(prefs.getString('notebook_v1'), priorNotebook);
      }
      server.afterPush = null;
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      final otherDevice = _Remote(server, await _keys(code));
      await otherDevice.sync();
      final written = server.items(otherDevice.keys).single;
      expect(written.version, acknowledged ? 2 : 1);
      if (editAgain) {
        await save(store, [_entry('lost-ack', title: 'never sent edit')]);
      }
      await save(store, []);

      final recovering = path == 'same-vault recovery';
      if (recovering) {
        final primary = native.slots.keys.single;
        native.beforeRead = (slot) {
          if (slot == primary) {
            throw PlatformException(code: 'cloud_sync_key_storage_failed');
          }
        };
      }
      final retryStore = restart ? await openStore(androidKeys: true) : store;
      final pending =
          (await (retryStore.accountSessionRepository
                      as LocalAssignmentRepository)
                  .loadCloudSyncSettings(_account, canCommit: () async => true))
              .metadata!;
      expect(pending.dirtyEntryIds, {'lost-ack'});
      expect(pending.tombstones, contains('lost-ack'));
      expect(
        pending.itemVersions['lost-ack']?.version,
        acknowledged ? 1 : null,
      );

      final retry = recovering
          ? await retryStore.cloudSync.enableCloudSyncWithRecoveryCode(code)
          : await retryStore.cloudSync.syncManualEntriesNow();
      expect(retry.status, CloudSyncStatus.synced);
      expect(retryStore.notebook.notebook.entries, isEmpty);
      expect(retry.deleteConflictCount, 0);
      expect(retry.pendingCount, 0);
      final deleted = server.items(otherDevice.keys).single;
      expect(deleted.deleted, isTrue);
      expect(deleted.version, written.version + 1);
      await otherDevice.sync();
      expect(otherDevice.notebook.entries, isEmpty);
      if (recovering) {
        expect(
          (await store.cloudSync.exportCloudSyncRecoveryCode()) == code,
          isTrue,
        );
      }
    });
  }

  test(
    'a newer local edit can still push to its ID after a lost write ACK',
    () async {
      final store = await openStore();
      await save(store, [_entry('lost-ack-edit')]);
      server.afterPush = (_) {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
      expect(
        (await store.cloudSync.enableCloudSyncWithNewKey()).status,
        CloudSyncStatus.unavailable,
      );
      server.afterPush = null;
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      final otherDevice = _Remote(server, await _keys(code));
      await otherDevice.sync();
      await save(store, [_entry('lost-ack-edit', title: 'next local edit')]);

      final retry = await store.cloudSync.syncManualEntriesNow();
      expect(retry.status, CloudSyncStatus.synced);
      expect(retry.conflictCount, 0);
      expect(store.notebook.notebook.entries.single.title, 'next local edit');
      expect(server.items(otherDevice.keys).single.version, 2);
      await otherDevice.sync();
      expect(otherDevice.notebook.entries.single.title, 'next local edit');
    },
  );

  for (final legacy in [false, true]) {
    final client = legacy ? 'an unmarked peer' : 'a peer';
    test(
      '$client edit after a lost write ACK wins and reports the conflict',
      () async {
        final store = await openStore();
        await save(store, [_entry('lost-ack')]);
        server.afterPush = (_) {
          throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
        };
        expect(
          (await store.cloudSync.enableCloudSyncWithNewKey()).status,
          CloudSyncStatus.unavailable,
        );
        server.afterPush = null;
        final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
        final otherDevice = _Remote(server, await _keys(code));
        await save(store, []);
        if (legacy) {
          final entry = _entry('lost-ack', title: 'peer edit');
          final envelope = await const CloudSyncCrypto().encryptManualPayload(
            keys: otherDevice.keys,
            entryId: entry.id,
            deleted: false,
            payload: {...entry.toJson(), 'version': 2},
          );
          await server.push(
            keys: otherDevice.keys,
            operations: [
              CloudSyncPushOperation(
                entryId: entry.id,
                expectedVersion: 1,
                deleted: false,
                envelope: envelope,
              ),
            ],
          );
        } else {
          // The peer wins CAS after the local store has already recognized
          // its own first write and prepared a deletion against version 1.
          server.beforePush = () async {
            server.beforePush = null;
            await otherDevice.edit(_entry('lost-ack', title: 'peer edit'));
          };
        }
        final retry = await store.cloudSync.syncManualEntriesNow();
        expect(retry.status, CloudSyncStatus.synced);
        expect(retry.deleteConflictCount, 1);
        expect(retry.pendingCount, 0);
        expect(store.notebook.notebook.entries.single.title, 'peer edit');
        final edited = server.items(otherDevice.keys).single;
        expect(edited.version, 2);
        expect(edited.deleted, isFalse);
      },
    );
  }

  test(
    'legacy metadata gains a writer but an old unmarked write is a conflict',
    () async {
      final store = await openStore();
      await save(store, [_entry('legacy-write')]);
      expect(
        (await store.cloudSync.enableCloudSyncWithNewKey()).status,
        CloudSyncStatus.synced,
      );
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      final keys = await _keys(code);
      final prefs = await SharedPreferences.getInstance();
      final legacy = (jsonDecode(prefs.getString(_prefsMeta)!) as Map)
        ..remove('localWriterSeed');
      // Reproduce old persisted state after a commit with no ACK.
      (legacy['itemVersions'] as Map).clear();
      legacy['dirtyEntryIds'] = ['legacy-write'];
      legacy['lastSyncedAt'] = null;
      expect(await prefs.setString(_prefsMeta, jsonEncode(legacy)), isTrue);
      final row = server.items(keys).single;
      const crypto = CloudSyncCrypto();
      final payload = await crypto.decryptManualPayload(
        keys: keys,
        entryId: row.entryId,
        deleted: false,
        envelope: row.envelope,
      );
      payload.remove(CloudSyncCrypto.writeProofField);
      server.replace(
        keys,
        CloudSyncRemoteItem(
          entryId: row.entryId,
          version: row.version,
          seq: row.seq,
          deleted: false,
          envelope: await crypto.encryptManualPayload(
            keys: keys,
            entryId: row.entryId,
            deleted: false,
            payload: payload,
          ),
        ),
      );

      final reopened = await openStore();
      final migrated = jsonDecode(prefs.getString(_prefsMeta)!) as Map;
      expect(migrated.remove('localWriterSeed'), isA<String>());
      expect(migrated, legacy);
      await save(reopened, []);
      final pushes = server.pushCalls;
      final result = await reopened.cloudSync.syncManualEntriesNow();
      expect(result.status, CloudSyncStatus.synced);
      expect(result.deleteConflictCount, 1);
      expect(reopened.notebook.notebook.entries.single.id, 'legacy-write');
      expect(server.pushCalls, pushes);
    },
  );

  test(
    'original recovery code keeps an offline deletion with an unreadable key',
    () async {
      final native = _AndroidKeys();
      final store = await openStore(androidKeys: true);
      await save(store, [_entry('offline-delete')]);
      expect(
        (await store.cloudSync.enableCloudSyncWithNewKey()).status,
        CloudSyncStatus.synced,
      );
      await store.cloudSync.syncManualEntriesNow();
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      final otherDevice = _Remote(server, await _keys(code));
      await otherDevice.sync();
      expect(otherDevice.notebook.entries.single.id, 'offline-delete');

      await save(store, []);
      final pending =
          (await (store.accountSessionRepository as LocalAssignmentRepository)
                  .loadCloudSyncSettings(_account, canCommit: () async => true))
              .metadata!;
      expect(pending.dirtyEntryIds, {'offline-delete'});
      expect(pending.tombstones, contains('offline-delete'));
      expect(pending.itemVersions['offline-delete']?.version, 1);
      expect(pending.lastServerSeq, greaterThan(0));
      final primary = native.slots.keys.single;
      native.beforeRead = (slot) {
        if (slot == primary) {
          throw PlatformException(code: 'cloud_sync_key_storage_failed');
        }
      };

      final reopened = await openStore(androidKeys: true);
      expect(reopened.cloudSync.cloudSyncState.hasStorageError, isTrue);
      expect(
        (await reopened.cloudSync.enableCloudSyncWithRecoveryCode(code)).status,
        CloudSyncStatus.synced,
      );
      expect(reopened.notebook.notebook.entries, isEmpty);
      final tombstone = server.items(otherDevice.keys).single;
      expect(tombstone.deleted, isTrue);
      expect(tombstone.version, 2);
      await otherDevice.sync();
      expect(otherDevice.notebook.entries, isEmpty);

      final restarted = await openStore(androidKeys: true);
      expect(restarted.cloudSync.cloudSyncState.pendingCount, 0);
      expect(restarted.cloudSync.cloudSyncState.hasStorageError, isFalse);
      expect(restarted.notebook.notebook.entries, isEmpty);
      expect(
        (await restarted.cloudSync.exportCloudSyncRecoveryCode()) == code,
        isTrue,
      );
      final pushes = server.pushCalls;
      expect(
        (await restarted.cloudSync.syncManualEntriesNow()).status,
        CloudSyncStatus.synced,
      );
      expect(server.pushCalls, pushes);
    },
  );

  test(
    'same-vault recovery lets a concurrent edit win the delete CAS',
    () async {
      final native = _AndroidKeys();
      final store = await openStore(androidKeys: true);
      await save(store, [_entry('concurrent')]);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      final remote = _Remote(server, await _keys(code));
      await save(store, []);
      native.slots.clear();
      server.beforePush = () async {
        server.beforePush = null;
        await remote.edit(_entry('concurrent', title: 'concurrent edit'));
      };

      final recovery = await store.cloudSync.enableCloudSyncWithRecoveryCode(
        code,
      );
      expect(recovery.status, CloudSyncStatus.synced);
      expect(recovery.deleteConflictCount, 1);
      expect(store.notebook.notebook.entries.single.title, 'concurrent edit');
      expect(server.items(remote.keys).single.deleted, isFalse);
      expect(server.items(remote.keys).single.version, 2);
    },
  );

  for (final binding in ['fresh', 'other vault', 'same vault without writer']) {
    test('recovery binds before upload ($binding)', () async {
      final store = await openStore();
      await save(store, [_entry('local')]);
      final prefs = await SharedPreferences.getInstance();
      if (binding != 'fresh') await store.cloudSync.enableCloudSyncWithNewKey();
      final code = binding == 'same vault without writer'
          ? (await store.cloudSync.exportCloudSyncRecoveryCode())!
          : CloudSyncRecoveryCode.generate().format();
      final peer = _Remote(server, await _keys(code));
      await peer.edit(_entry('from-peer'));
      await save(store, [
        ...store.notebook.notebook.entries,
        _entry('to-upload'),
      ]);
      if (binding == 'same vault without writer') {
        final old = jsonDecode(prefs.getString(_prefsMeta)!) as Map;
        old.remove('localWriterSeed');
        await prefs.setString(_prefsMeta, jsonEncode(old));
      }
      final initialBook = prefs.getString('notebook_v1');
      final initialMetadata = prefs.getString(_prefsMeta);
      final initialKeys = await _secure.readAll();
      final pushes = server.pushCalls;
      server.beforePull = () async {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
      expect(
        (await store.cloudSync.enableCloudSyncWithRecoveryCode(code)).status,
        CloudSyncStatus.unavailable,
      );
      expect(prefs.getString(_prefsMeta), initialMetadata);
      expect(prefs.getString('notebook_v1'), initialBook);
      expect(mapEquals(await _secure.readAll(), initialKeys), isTrue);
      expect(server.pushCalls, pushes);
      server.beforePull = null;
      final recovered = await store.cloudSync.enableCloudSyncWithRecoveryCode(
        code,
      );
      expect(server.pushCalls, pushes);
      expect(recovered.status, CloudSyncStatus.recoveredPending);
      expect(
        recovered.pendingCount,
        binding == 'same vault without writer' ? 1 : 2,
      );
      final bound = prefs.getString(_prefsMeta)!;
      expect(jsonDecode(bound)['localWriterSeed'], isA<String>());
      expect(jsonDecode(bound)['vaultId'] == peer.keys.vaultId, isTrue);
      expect(
        (await store.cloudSync.exportCloudSyncRecoveryCode()) == code,
        isTrue,
      );
      final recoveredBook = prefs.getString('notebook_v1');
      server.afterPush = (_) {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
      final restarted = await openStore();
      expect(
        (await restarted.cloudSync.syncManualEntriesNow()).status,
        CloudSyncStatus.unavailable,
      );
      expect(prefs.getString(_prefsMeta), bound);
      expect(prefs.getString('notebook_v1'), recoveredBook);
      server.afterPush = null;
      await peer.sync();
      expect(peer.notebook.entries.any((e) => e.id == 'to-upload'), isTrue);
      await save(
        restarted,
        restarted.notebook.notebook.entries
            .where((e) => e.id != 'to-upload')
            .toList(),
      );
      final again = await openStore();
      final retry = await again.cloudSync.syncManualEntriesNow();
      expect(retry.status, CloudSyncStatus.synced);
      expect(retry.deleteConflictCount, 0);
      await peer.sync();
      expect(peer.notebook.entries.any((e) => e.id == 'to-upload'), isFalse);
    });
  }

  test(
    'a different vault keeps its same-ID row and the local active entries',
    () async {
      final native = _AndroidKeys();
      final store = await openStore(androidKeys: true);
      await save(store, [_entry('shared-id'), _entry('keep-local')]);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final original = await _keys(
        (await store.cloudSync.exportCloudSyncRecoveryCode())!,
      );
      await save(store, [_entry('keep-local')]);
      final otherCode = CloudSyncRecoveryCode.generate().format();
      final other = _Remote(server, await _keys(otherCode));
      await other.edit(_entry('shared-id', title: 'other vault'));
      native.slots.clear();

      expect(
        (await store.cloudSync.enableCloudSyncWithRecoveryCode(
          otherCode,
        )).status,
        CloudSyncStatus.recoveredPending,
      );
      expect(store.notebook.notebook.entries.map((e) => e.title).toSet(), {
        'keep-local',
        'other vault',
      });
      expect(
        server.items(original).every((row) => !row.deleted && row.version == 1),
        isTrue,
      );
      final unchanged = server
          .items(other.keys)
          .singleWhere((e) => e.entryId == 'shared-id');
      expect(unchanged.deleted, isFalse);
      expect(unchanged.version, 1);
      final prefs = await SharedPreferences.getInstance();
      final settings = jsonDecode(prefs.getString(_prefsMeta)!);
      expect(settings['vaultId'] == other.keys.vaultId, isTrue);
      expect(settings['tombstones'], isEmpty);
      expect(settings['dirtyEntryIds'], ['keep-local']);
    },
  );

  for (final bindBy in ['startup', 'offline sync', 'recovery']) {
    test('legacy pending delete waits for proof (bind on $bindBy)', () async {
      final native = _AndroidKeys();
      final store = await openStore(androidKeys: true);
      await save(store, [_entry('legacy-delete')]);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      final original = await _keys(code);
      await save(store, []);
      final prefs = await SharedPreferences.getInstance();
      final legacy = (jsonDecode(prefs.getString(_prefsMeta)!) as Map)
        ..remove('vaultId');
      final legacyRaw = jsonEncode(legacy);
      expect(await prefs.setString(_prefsMeta, legacyRaw), isTrue);
      final priorNotebook = prefs.getString('notebook_v1');
      final primary = native.slots.keys.single;
      final savedKey = native.slots.remove(primary)!;
      final otherCode = CloudSyncRecoveryCode.generate().format();
      final other = _Remote(server, await _keys(otherCode));
      await other.edit(_entry('legacy-delete', title: 'other vault'));
      final pulls = server.pullCalls;
      final pushes = server.pushCalls;

      final reopened = await openStore(androidKeys: true);
      for (final recoveryCode in [code, otherCode]) {
        final result = await reopened.cloudSync.enableCloudSyncWithRecoveryCode(
          recoveryCode,
        );
        expect(result.status, CloudSyncStatus.vaultIdentityUnverified);
        expect(result.pendingCount, 1);
        expect(prefs.getString(_prefsMeta), legacyRaw);
        expect(prefs.getString('notebook_v1'), priorNotebook);
        expect(native.slots, isEmpty);
      }
      expect(server.pullCalls, pulls);
      expect(server.pushCalls, pushes);

      native.slots[primary] = savedKey;
      final recovered = bindBy == 'startup'
          ? await openStore(androidKeys: true)
          : reopened;
      if (bindBy == 'offline sync') {
        server.beforePull = () async {
          throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
        };
        expect(
          (await reopened.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.unavailable,
        );
        server.beforePull = null;
      }
      if (bindBy != 'recovery') {
        final bound = jsonDecode(prefs.getString(_prefsMeta)!) as Map;
        expect(bound.remove('vaultId') == original.vaultId, isTrue);
        expect(bound, legacy);
        expect(prefs.getString('notebook_v1'), priorNotebook);
        expect(server.pullCalls, pulls);
        native.slots.remove(primary);
      }
      expect(
        (await recovered.cloudSync.enableCloudSyncWithRecoveryCode(
          code,
        )).status,
        CloudSyncStatus.synced,
      );
      expect(recovered.notebook.notebook.entries, isEmpty);
      expect(server.items(original).single.deleted, isTrue);
      expect(server.items(other.keys).single.deleted, isFalse);
      expect(
        jsonDecode(prefs.getString(_prefsMeta)!)['vaultId'] == original.vaultId,
        isTrue,
      );
    });
  }

  test(
    'recovery retries a committed cloud deletion after local rollback',
    () async {
      final native = _AndroidKeys();
      final store = await openStore(androidKeys: true);
      await save(store, [_entry('retry-delete')]);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      final keys = await _keys(code);
      await save(store, []);
      final primary = native.slots.keys.single;
      native.beforeRead = (slot) {
        if (slot == primary) {
          throw PlatformException(code: 'cloud_sync_key_storage_failed');
        }
      };
      final pull = _Block();
      server.beforePull = pull.pause;
      final interrupted = store.cloudSync.enableCloudSyncWithRecoveryCode(code);
      await pull.entered.future;
      final pause = store.cloudSync.disableCloudSync();
      pull.release.complete();
      expect((await interrupted).status, CloudSyncStatus.sessionChanged);
      expect((await pause).status, CloudSyncStatus.disabled);
      expect(native.slots.keys, [primary]);
      expect(server.items(keys).single.deleted, isFalse);
      expect(store.cloudSync.cloudSyncState.pendingCount, 1);

      final prefs = await SharedPreferences.getInstance();
      final metadataBefore = prefs.getString(_prefsMeta);
      final notebookBefore = prefs.getString('notebook_v1');
      server.beforePull = () async {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
      expect(
        (await store.cloudSync.enableCloudSyncWithRecoveryCode(code)).status,
        CloudSyncStatus.unavailable,
      );
      expect(prefs.getString(_prefsMeta), metadataBefore);
      expect(prefs.getString('notebook_v1'), notebookBefore);
      expect(native.slots.keys, [primary]);
      server.beforePull = null;

      final platform = SharedPreferencesStorePlatform.instance;
      addTearDown(() => SharedPreferencesStorePlatform.instance = platform);
      SharedPreferencesStorePlatform.instance = _PreferencesFailure({
        for (final key in prefs.getKeys()) 'flutter.$key': prefs.get(key)!,
      });

      await expectLater(
        store.cloudSync.enableCloudSyncWithRecoveryCode(code),
        throwsA(isA<CloudSyncStorageException>()),
      );
      expect(prefs.getString(_prefsMeta), metadataBefore);
      expect(prefs.getString('notebook_v1'), notebookBefore);
      expect(prefs.getString(_checkpoint), isNull);
      expect(native.slots, contains(primary));
      expect(server.items(keys).single.deleted, isTrue);
      final pushes = server.pushCalls;

      final reopened = await openStore(androidKeys: true);
      expect(reopened.cloudSync.cloudSyncState.hasStorageError, isTrue);
      expect(reopened.cloudSync.cloudSyncState.pendingCount, 1);
      expect(
        (await reopened.cloudSync.enableCloudSyncWithRecoveryCode(code)).status,
        CloudSyncStatus.synced,
      );
      expect(reopened.notebook.notebook.entries, isEmpty);
      expect(reopened.cloudSync.cloudSyncState.pendingCount, 0);
      expect(server.pushCalls, pushes);
      expect(native.slots.keys, ['${primary}_alternate']);
    },
  );

  test(
    'bad local encoding cannot carry versions into a different vault',
    () async {
      final store = await openStore();
      await save(store, [_entry('shared', title: 'old vault')]);
      await store.cloudSync.enableCloudSyncWithNewKey();
      await save(store, [_entry('shared', title: 'updated old vault')]);
      await store.cloudSync.syncManualEntriesNow();
      final otherCode = CloudSyncRecoveryCode.generate().format();
      final remote = _Remote(server, await _keys(otherCode));
      await remote.edit(_entry('shared', title: 'other vault'));
      final primary = 'cloudSyncMasterKey_${AccountIdentity.hash(_account)}';
      await _secure.write(key: primary, value: 'invalid encoding');

      final reopened = await openStore();
      expect(reopened.cloudSync.cloudSyncState.hasRecoveryCode, isFalse);
      expect(
        (await reopened.cloudSync.enableCloudSyncWithRecoveryCode(
          otherCode,
        )).status,
        CloudSyncStatus.recoveredPending,
      );
      expect(
        reopened.notebook.notebook.entries.map((entry) => entry.title).toSet(),
        {'other vault', '[冲突副本] updated old vault'},
      );
      expect(
        (await reopened.cloudSync.exportCloudSyncRecoveryCode()) == otherCode,
        isTrue,
      );
      expect(await _secure.read(key: primary), isNull);
    },
  );

  test('retired slot cleanup failure reports the committed recovery', () async {
    final native = _AndroidKeys();
    final store = await openStore(androidKeys: true);
    await save(store, [_entry('local')]);
    await store.cloudSync.enableCloudSyncWithNewKey();
    final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
    final primary = native.slots.keys.single;
    native.slots[primary] = Uint8List(1);
    native.beforeDelete = (slot) {
      if (slot == primary) {
        throw PlatformException(code: 'synthetic_delete_failure');
      }
    };
    final reopened = await openStore(androidKeys: true);

    await expectLater(
      reopened.cloudSync.enableCloudSyncWithRecoveryCode(code),
      throwsA(
        isA<CloudSyncStorageException>().having(
          (error) => error.toString(),
          'message',
          '恢复已提交，旧云同步恢复码清理未完成',
        ),
      ),
    );
    expect(reopened.cloudSync.cloudSyncState.hasStorageError, isTrue);
    expect(reopened.cloudSync.cloudSyncState.hasRecoveryCode, isTrue);
    expect(native.slots.keys.toSet(), {primary, '${primary}_alternate'});
    expect(
      (await reopened.cloudSync.exportCloudSyncRecoveryCode()) == code,
      isTrue,
    );
    expect(
      (await (reopened.accountSessionRepository as LocalAssignmentRepository)
              .loadNotebook())
          .entries
          .single
          .id,
      'local',
    );

    final otherSlot = 'cloudSyncMasterKey_${AccountIdentity.hash('B')}';
    native.slots[otherSlot] = Uint8List(32);
    native.beforeDelete = null;
    expect(
      (await reopened.cloudSync.disableCloudSync(forgetKey: true)).status,
      CloudSyncStatus.disabled,
    );
    expect(native.slots.keys, [otherSlot]);
    expect(reopened.cloudSync.cloudSyncState.hasStorageError, isFalse);
    expect(reopened.notebook.notebook.entries.single.id, 'local');
  });

  test(
    'switching A to B and back preserves each vault and rejects a late pull',
    () async {
      _AndroidKeys();
      final store = await openStore(androidKeys: true);
      await save(store, [_entry('a-only')]);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final aCode = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      final remote = _Remote(server, await _keys(aCode));
      await remote.edit(_entry('a-only', title: 'late A update'));
      final pull = _Block();
      server.beforePull = pull.pause;
      final syncing = store.cloudSync.syncManualEntriesNow();
      await pull.entered.future;
      expect(
        identical(store.cloudSync.syncManualEntriesNow(), syncing),
        isTrue,
      );
      final switching = store.session.loginChaoxing(
        account: 'B',
        password: 'fixture',
        agreementAccepted: true,
      );
      pull.release.complete();
      expect((await syncing).status, CloudSyncStatus.sessionChanged);
      await switching;
      server.beforePull = null;
      expect(store.session.account, 'B');
      expect(store.notebook.notebook.entries, isEmpty);
      expect(store.cloudSync.cloudSyncState.enabled, isFalse);
      expect(await store.cloudSync.exportCloudSyncRecoveryCode(), isNull);
      await save(store, [_entry('b-only')]);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final bCode = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      expect(aCode != bCode, isTrue);

      await store.session.loginChaoxing(
        account: _account,
        password: 'fixture',
        agreementAccepted: true,
      );
      expect(store.notebook.notebook.entries.single.title, 'a-only');
      expect(store.cloudSync.cloudSyncState.enabled, isTrue);
      expect(
        (await store.cloudSync.exportCloudSyncRecoveryCode()) == aCode,
        isTrue,
      );
      await store.session.loginChaoxing(
        account: 'B',
        password: 'fixture',
        agreementAccepted: true,
      );
      expect(store.notebook.notebook.entries.single.id, 'b-only');
      expect(
        (await store.cloudSync.exportCloudSyncRecoveryCode()) == bCode,
        isTrue,
      );
    },
  );

  test(
    'logout rejects a late push acknowledgment and clears keys and metadata',
    () async {
      final native = _AndroidKeys();
      final store = await openStore(androidKeys: true);
      await save(store, [_entry('a-only')]);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final primary = 'cloudSyncMasterKey_${AccountIdentity.hash(_account)}';
      expect(native.slots.keys, [primary]);
      for (final slot in [
        '${primary}_alternate',
        'cloudSyncMasterKey_${AccountIdentity.hash('B')}',
      ]) {
        native.slots[slot] = Uint8List(32);
      }
      expect(await _secure.read(key: 'chaoxingAccount'), _account);
      await save(store, [_entry('a-only', title: 'local edit')]);
      final push = _Block();
      server.beforePush = push.pause;
      final syncing = store.cloudSync.syncManualEntriesNow();
      await push.entered.future;
      final logout = store.session.logout();
      expect(store.cloudSync.cloudSyncState.enabled, isFalse);
      push.release.complete();
      expect((await syncing).status, CloudSyncStatus.sessionChanged);
      await logout;
      expect(store.notebook.notebook.entries, isEmpty);
      expect(store.cloudSync.cloudSyncState.hasRecoveryCode, isFalse);
      expect(native.slots, isEmpty);
      expect(await _secure.readAll(), isEmpty);
      expect(
        (await SharedPreferences.getInstance()).getString(_prefsMeta),
        isNull,
      );
    },
  );

  test(
    'logout still clears account and data if Android key cleanup fails',
    () async {
      final native = _AndroidKeys();
      final store = await openStore(androidKeys: true);
      await save(store, [_entry('a-only')]);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final aSlot = native.slots.keys.single;
      await store.sessionController.sessionStore.saveChaoxingAccount(
        account: _account,
        password: 'fixture',
        displayName: 'fixture',
      );
      native.beforeClear = () {
        throw PlatformException(code: 'synthetic_native_failure');
      };

      await store.session.logout();
      expect(store.session.isAuthenticated, isFalse);
      expect(store.session.account, isNull);
      expect(store.session.accountHash, isNull);
      expect(store.notebook.notebook.entries, isEmpty);
      expect(store.cloudSync.cloudSyncState.enabled, isFalse);
      expect(store.cloudSync.cloudSyncState.hasRecoveryCode, isFalse);
      expect(await _secure.readAll(), isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('journal_account_owner'), isNull);
      expect(prefs.getString(_prefsMeta), isNull);
      expect(prefs.getString('notebook_v1'), isNull);
      expect(store.session.error, contains('云同步恢复码清理未完成'));
      expect(store.session.error, isNot(contains('synthetic_native_failure')));
      expect(native.slots.keys, [aSlot]);

      native.beforeClear = null;
      await store.session.loginChaoxing(
        account: 'B',
        password: 'fixture',
        agreementAccepted: true,
      );
      await save(store, [_entry('b-only')]);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final bCode = await store.cloudSync.exportCloudSyncRecoveryCode();
      expect(bCode != null, isTrue);
      expect(
        (await store.cloudSync.syncManualEntriesNow()).status,
        CloudSyncStatus.synced,
      );
      expect(
        (await store.cloudSync.exportCloudSyncRecoveryCode()) == bCode,
        isTrue,
      );
      expect(native.slots, hasLength(2));
      expect(native.clearCalls, 1);

      await store.session.logout();
      expect(native.clearCalls, 2);
      expect(native.slots, isEmpty);
      expect(store.session.error, isNull);
    },
  );

  test(
    'pause invalidates the flight immediately, tracks offline edits, and resumes the same key',
    () async {
      final native = _AndroidKeys();
      final store = await openStore(androidKeys: true);
      await save(store, [_entry('base')]);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      final remote = _Remote(server, await _keys(code));
      await remote.edit(_entry('base', title: 'remote edit'));
      final pull = _Block();
      server.beforePull = pull.pause;
      final syncing = store.cloudSync.syncManualEntriesNow();
      await pull.entered.future;
      final pause = store.cloudSync.disableCloudSync();
      expect(store.cloudSync.cloudSyncState.enabled, isFalse);
      final edit = store.notebook.saveNotebook(
        (book) =>
            book.withEntries([...book.entries, _entry('queued-while-pausing')]),
        store.session.accountEpoch,
      );
      pull.release.complete();
      expect((await syncing).status, CloudSyncStatus.sessionChanged);
      expect((await pause).status, CloudSyncStatus.disabled);
      expect(await edit, isTrue);
      expect(store.notebook.notebook.entries.first.title, 'base');
      expect(store.cloudSync.cloudSyncState.pendingCount, 1);
      expect(
        (await store.cloudSync.exportCloudSyncRecoveryCode()) == code,
        isTrue,
      );
      server.beforePull = null;
      expect(
        (await store.cloudSync.resumeCloudSync()).status,
        CloudSyncStatus.synced,
      );
      expect(store.notebook.notebook.entries.first.title, 'remote edit');
      expect(store.cloudSync.cloudSyncState.pendingCount, 0);

      final book = store.notebook.notebook.encode();
      expect(
        (await store.cloudSync.disableCloudSync(forgetKey: true)).status,
        CloudSyncStatus.disabled,
      );
      expect(store.notebook.notebook.encode(), book);
      expect(
        (await (store.accountSessionRepository as LocalAssignmentRepository)
                .loadNotebook())
            .encode(),
        book,
      );
      expect(store.cloudSync.cloudSyncState.hasRecoveryCode, isFalse);
      expect(store.cloudSync.cloudSyncState.lastSyncedAt, isNull);
      expect(await store.cloudSync.exportCloudSyncRecoveryCode(), isNull);
      expect(
        (await SharedPreferences.getInstance()).getString(_prefsMeta),
        isNull,
      );
      expect(native.slots, isEmpty);
    },
  );

  test(
    'invalid, wrong, and corrupt-vault recovery do not replace state or key',
    () async {
      final store = await openStore();
      await save(store, [_entry('local')]);
      await store.cloudSync.enableCloudSyncWithNewKey();
      await store.cloudSync.disableCloudSync();
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      final prefs = await SharedPreferences.getInstance();
      final before = prefs.getString(_prefsMeta);
      final book = prefs.getString('notebook_v1');
      final keysBefore = await _secure.readAll();
      final pulls = server.pullCalls;
      expect(
        (await store.cloudSync.enableCloudSyncWithRecoveryCode('bad')).status,
        CloudSyncStatus.invalidLocalData,
      );
      expect(server.pullCalls, pulls);
      final otherCode = CloudSyncRecoveryCode.generate().format();
      final pushes = server.pushCalls;
      expect(
        (await store.cloudSync.enableCloudSyncWithRecoveryCode(
          otherCode,
        )).status,
        CloudSyncStatus.vaultNotFound,
      );
      expect(server.pushCalls, pushes);
      final otherKeys = await _keys(otherCode);
      final remote = _Remote(server, otherKeys);
      await remote.edit(_entry('remote'));
      final row = server.items(otherKeys).single;
      server.replace(
        otherKeys,
        CloudSyncRemoteItem(
          entryId: row.entryId,
          version: row.version,
          seq: row.seq,
          deleted: row.deleted,
          envelope: const {'bad': true},
        ),
      );
      expect(
        (await store.cloudSync.enableCloudSyncWithRecoveryCode(
          otherCode,
        )).status,
        CloudSyncStatus.invalidRemoteData,
      );
      expect(server.pushCalls, pushes + 1);
      expect(prefs.getString(_prefsMeta), before);
      expect(prefs.getString('notebook_v1'), book);
      expect(mapEquals(await _secure.readAll(), keysBefore), isTrue);
      expect(store.cloudSync.cloudSyncState.enabled, isFalse);
      expect(
        (await store.cloudSync.exportCloudSyncRecoveryCode()) == code,
        isTrue,
      );

      server.replace(otherKeys, row);
      expect(
        (await store.cloudSync.enableCloudSyncWithRecoveryCode(
          otherCode,
        )).status,
        CloudSyncStatus.recoveredPending,
      );
      expect(store.cloudSync.cloudSyncState.enabled, isTrue);
      expect(store.notebook.notebook.entries.map((e) => e.id).toSet(), {
        'local',
        'remote',
      });
      expect(
        (await store.cloudSync.exportCloudSyncRecoveryCode()) == otherCode,
        isTrue,
      );
      final reopened = await openStore();
      expect(
        (await reopened.cloudSync.exportCloudSyncRecoveryCode()) == otherCode,
        isTrue,
      );
      expect(reopened.cloudSync.cloudSyncState.enabled, isTrue);
    },
  );

  test(
    'payload edits become dirty but attachments and standalone time changes do not',
    () async {
      final store = await openStore();
      await store.cloudSync.enableCloudSyncWithNewKey();
      expect(
        store.notebook.newManualEntryId(),
        isNot(store.notebook.newManualEntryId()),
      );
      await save(store, [_entry('stable')]);
      final firstTime = store.notebook.notebook.entries.single.updatedAt!;
      expect(firstTime.toUtc(), _now);
      await save(store, [
        store.notebook.notebook.entries.single.completed(true, now: _now),
      ]);
      final completedTime = store.notebook.notebook.entries.single.updatedAt!;
      expect(completedTime.isAfter(firstTime), isTrue);
      expect(store.cloudSync.cloudSyncState.pendingCount, 1);
      await store.cloudSync.syncManualEntriesNow();
      final writes = server.pushCalls;
      final attachment = ManualAttachment(
        id: 'shared',
        kind: ManualAttachment.kindFile,
        name: 'sample.pdf',
        relativePath: 'manual_attachments/shared.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 10,
        addedAt: _now,
      );
      await save(store, [
        store.notebook.notebook.entries.single.copyWith(
          updatedAt: _now.add(const Duration(days: 1)),
          attachments: [attachment],
        ),
      ]);
      expect(
        store.notebook.notebook.entries.single.updatedAt?.toUtc(),
        _now.add(const Duration(days: 1)),
      );
      expect(store.cloudSync.cloudSyncState.pendingCount, 0);
      await store.cloudSync.syncManualEntriesNow();
      expect(server.pushCalls, writes);
      await save(store, [
        store.notebook.notebook.entries.single,
        _entry('also-references').copyWith(attachments: [attachment]),
      ]);
      await store.cloudSync.syncManualEntriesNow();
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      final remote = _Remote(server, await _keys(code));
      await remote.edit(_entry('stable', title: 'remote-edit'));
      final beforePullWrites = server.pushCalls;
      await store.cloudSync.syncManualEntriesNow();
      final changed = store.notebook.notebook.entries.firstWhere(
        (e) => e.id == 'stable',
      );
      expect(changed.title, 'remote-edit');
      expect(changed.attachments.single.relativePath, attachment.relativePath);
      await store.cloudSync.syncManualEntriesNow();
      expect(server.pushCalls, beforePullWrites);

      expect(await store.home.toggleManualPin(changed), isTrue);
      await remote.delete('stable');
      await store.cloudSync.syncManualEntriesNow();
      expect(store.home.isManualPinned(changed), isFalse);
      expect(attachments.deleted, isEmpty);
      expect(notifications.lastManual, ['also-references']);
      await remote.delete('also-references');
      await store.cloudSync.syncManualEntriesNow();
      expect(attachments.deleted, [attachment.relativePath]);
      expect(notifications.lastManual, isEmpty);
    },
  );

  test(
    'portable backup import tracks new records and preserves a confirmed tombstone',
    () async {
      final store = await openStore();
      await store.cloudSync.enableCloudSyncWithNewKey();
      await save(store, [_entry('deleted')]);
      await store.cloudSync.syncManualEntriesNow();
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      final keys = await _keys(code);
      await save(store, []);
      expect(store.cloudSync.cloudSyncState.pendingCount, 1);
      final prefs = await SharedPreferences.getInstance();
      expect(
        jsonDecode(prefs.getString(_prefsMeta)!)['tombstones']['deleted'],
        _now.toIso8601String(),
      );
      expect(
        (await store.cloudSync.syncManualEntriesNow()).status,
        CloudSyncStatus.synced,
      );
      expect(store.notebook.notebook.entries, isEmpty);
      await store.cloudSync.disableCloudSync();
      final imported = BackupSnapshot.create(
        owner: BackupSnapshot.ownerFor(_account),
        records: const [],
        hidden: const {},
        courses: const [],
        unfollowed: const {},
        reminderOffsets: const [10],
        autoSyncIntervalMinutes: 30,
        createdAt: _now,
        notebook: StudyNotebook(
          entries: [
            _entry('deleted', title: 'backup copy'),
            _entry('new-from-backup'),
          ],
        ),
      );
      expect(await store.session.restoreLocalBackup(imported), isTrue);
      expect(store.cloudSync.cloudSyncState.pendingCount, 2);
      final result = await store.cloudSync.resumeCloudSync();
      expect(result.status, CloudSyncStatus.synced);
      expect(result.conflictCount, 1);
      expect(store.notebook.notebook.entries.map((e) => e.title).toSet(), {
        '[冲突副本] backup copy',
        'new-from-backup',
      });
      expect(
        server.items(keys).firstWhere((e) => e.entryId == 'deleted').deleted,
        isTrue,
      );
    },
  );

  test(
    'a failed metadata write rolls back the notebook and skips side effects',
    () async {
      final store = await openStore();
      await save(store, [_entry('local')]);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      final remote = _Remote(server, await _keys(code));
      await remote.edit(_entry('local', title: 'remote'));
      final prefs = await SharedPreferences.getInstance();
      final prior = prefs.getString(_prefsMeta);
      final platform = SharedPreferencesStorePlatform.instance;
      addTearDown(() => SharedPreferencesStorePlatform.instance = platform);
      final failure = _PreferencesFailure({
        for (final key in prefs.getKeys()) 'flutter.$key': prefs.get(key)!,
      });
      SharedPreferencesStorePlatform.instance = failure;
      final schedules = notifications.reschedules;

      await expectLater(
        store.cloudSync.syncManualEntriesNow(),
        throwsA(isA<CloudSyncStorageException>()),
      );
      expect(store.notebook.notebook.entries.single.title, 'local');
      expect(
        (await (store.accountSessionRepository as LocalAssignmentRepository)
                .loadNotebook())
            .entries
            .single
            .title,
        'local',
      );
      expect(prefs.getString(_prefsMeta), prior);
      expect(prefs.getString(_checkpoint), isNull);
      expect(notifications.reschedules, schedules);
      expect(store.cloudSync.cloudSyncState.hasStorageError, isTrue);

      expect(
        (await store.cloudSync.syncManualEntriesNow()).status,
        CloudSyncStatus.synced,
      );
      expect(store.notebook.notebook.entries.single.title, 'remote');
      expect(store.cloudSync.cloudSyncState.hasStorageError, isFalse);
      expect(notifications.reschedules, schedules + 1);
    },
  );

  for (final lateLogin in [false, true]) {
    test(
      'damaged notice cache permits edits after backup restore (late login=$lateLogin)',
      () async {
        TestStorageSeeder.seedRaw({
          'course_notices_v1': '{damaged notice cache',
        });
        final repo = _CloudPublicationFailureRepository();
        final client = core.Client();
        final store = await openStore(client: client, repository: repo);
        final snapshot = BackupSnapshot.create(
          owner: BackupSnapshot.ownerFor(_account),
          records: const [],
          hidden: const {},
          courses: const [],
          unfollowed: const {},
          reminderOffsets: const [10],
          autoSyncIntervalMinutes: 30,
          createdAt: _now,
          notebook: StudyNotebook(entries: [_entry('from-backup')]),
        );
        Future<void>? login;
        if (lateLogin) {
          repo.afterBackupCommit = () {
            client.failLogin = true;
            login = store.session.loginChaoxing(
              account: _account,
              password: 'fixture',
              agreementAccepted: true,
            );
          };
        }
        expect(await store.session.restoreLocalBackup(snapshot), isTrue);
        await login;
        expect(
          await store.notebook.saveNotebook(
            (book) =>
                book.withEntries([...book.entries, _entry('after-restore')]),
            store.session.accountEpoch,
          ),
          isTrue,
        );
        expect(
          await store.notebook.savePersonal(
            (_) => PersonalWorkspace(
              plans: [const DailyPlanItem('plan-new', '2026-12-01', 25)],
            ),
            store.session.accountEpoch,
          ),
          isTrue,
        );
        expect((await repo.loadNotebook()).entries.map((item) => item.id), [
          'from-backup',
          'after-restore',
        ]);
        expect(
          (await repo.loadPersonalWorkspace()).plans.single.assignmentId,
          'plan-new',
        );
        expect(repo.recoveryWarning, isNotNull);
      },
    );
  }
  test(
    'a failed personal read after backup commit cannot erase an existing plan',
    () async {
      const x = DailyPlanItem('plan-x', '2026-12-01', 25);
      const y = DailyPlanItem('plan-y', '2026-12-01', 30);
      final repo = _CloudPublicationFailureRepository();
      final client = core.Client();
      final store = await openStore(client: client, repository: repo);
      expect(
        await store.notebook.savePersonal(
          (_) => PersonalWorkspace(plans: [x]),
          store.session.accountEpoch,
        ),
        isTrue,
      );
      final backup = BackupSnapshot.create(
        owner: BackupSnapshot.ownerFor(_account),
        records: const [],
        hidden: const {},
        courses: const [],
        unfollowed: const {},
        reminderOffsets: const [10],
        autoSyncIntervalMinutes: 30,
        createdAt: _now,
        notebook: StudyNotebook(entries: [_entry('from-backup')]),
      );
      Future<void>? login;
      repo.afterBackupCommit = () {
        repo.rejectPersonalRead = true;
        client.failLogin = true;
        login = store.session.loginChaoxing(
          account: _account,
          password: 'fixture',
          agreementAccepted: true,
        );
      };
      expect(await store.session.restoreLocalBackup(backup), isTrue);
      expect(login, isNotNull);
      await login;
      PersonalWorkspace addPlan(PersonalWorkspace book) =>
          PersonalWorkspace(plans: [...book.plans, y]);
      expect(
        await store.notebook.savePersonal(addPlan, store.session.accountEpoch),
        isFalse,
      );
      expect(
        (await LocalAssignmentRepository().loadPersonalWorkspace()).plans.map(
          (item) => item.assignmentId,
        ),
        ['plan-x'],
      );
      repo.rejectPersonalRead = false;
      expect(
        await store.notebook.savePersonal(addPlan, store.session.accountEpoch),
        isTrue,
      );
      expect(store.notebook.personal.plans.map((item) => item.assignmentId), [
        'plan-x',
        'plan-y',
      ]);
    },
  );

  test(
    'before first settings sync, reconcile keeps canonical completion and alias deadline',
    () async {
      const key = 'cx:activity:7:8:55';
      const alias = 'cached-activity-55';
      final deadline = _now.add(const Duration(days: 2));
      final item = Assignment(
        id: alias,
        source: AssignmentSource.classroomActivity,
        activityType: 42,
        persistedCourseTaskKey: key,
        courseName: 'Fixture',
        title: 'Legacy activity',
        deadlineAt: null,
        deadlineTrusted: false,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: _now,
      );
      final repo = LocalAssignmentRepository();
      await repo.activateAccount(_account);
      await repo.mergeAndSave([item]);
      await repo.saveCourseworkState(
        LocalCourseworkState()
            .withLocallyCompleted(key, const [], true)
            .withManualDeadline(alias, const [], deadline),
        _account,
      );
      final settings = SettingsServer();
      final store = await openStore(settings: settings, repository: repo);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final current = store.home.findAssignment(alias) ?? item;
      expect(store.home.isLocallyCompleted(current), isTrue);
      expect(store.home.manualDeadlineFor(current)?.toUtc(), deadline);
      final written = await repo.loadCourseworkState(_account);
      expect(written.entries.keys, [key]);
      expect(written.entries[key]?.manualDeadlineAt?.toUtc(), deadline);
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      final keys = await _keys(code);
      LocalCourseworkEntry? peerEntry;
      final received = await SettingsCloudSyncEngine(settings).sync(
        keys: keys,
        binding: 'a' * 64,
        pins: const PinnedAssignments.empty(),
        courses: const CourseTermPreferences.empty(),
        metadataRaw: null,
        aliasToCanonical: const {},
        canCommit: () async => true,
        saveProgress: (_) async {},
        readCoursework: () async => const LocalCourseworkState.empty(),
        commit: (_, __, changes, ___) async {
          peerEntry = changes[key]?.after;
          return true;
        },
      );
      expect(received, CloudSyncStatus.synced);
      expect(peerEntry?.locallyCompleted, isTrue);
      expect(peerEntry?.manualDeadlineAt?.toUtc(), deadline);
    },
  );

  test(
    'backup import rolls back when the account session changes mid-write',
    () async {
      final client = core.Client();
      final store = await openStore(client: client);
      await save(store, [_entry('existing')]);
      final imported = BackupSnapshot.create(
        owner: BackupSnapshot.ownerFor(_account),
        records: const [],
        hidden: const {},
        courses: const [],
        unfollowed: const {},
        reminderOffsets: const [10],
        autoSyncIntervalMinutes: 30,
        createdAt: _now,
        notebook: StudyNotebook(entries: [_entry('from-backup')]),
      );
      final original = SharedPreferencesStorePlatform.instance;
      addTearDown(() => SharedPreferencesStorePlatform.instance = original);
      Future<void>? login;
      SharedPreferencesStorePlatform.instance = _PreferencesFailure(
        await original.getAll(),
        afterNotebookWrite: () async {
          client.failLogin = true;
          login = store.session.loginChaoxing(
            account: _account,
            password: 'fixture',
            agreementAccepted: true,
          );
        },
      );
      expect(await store.session.restoreLocalBackup(imported), isFalse);
      expect(login, isNotNull);
      await login;
      expect(
        (await LocalAssignmentRepository().loadNotebook()).entries.map(
          (e) => e.id,
        ),
        ['existing'],
      );
    },
  );

  test(
    'repository checksum guard rejects a late commit after an external write',
    () async {
      final store = await openStore();
      await save(store, [_entry('base')]);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      await _Remote(server, await _keys(code)).edit(_entry('remote'));
      final pull = _Block();
      server.beforePull = pull.pause;
      final syncing = store.cloudSync.syncManualEntriesNow();
      await pull.entered.future;
      final writer = LocalAssignmentRepository();
      await writer.saveTrackedNotebook(
        _account,
        (book) => book.withEntries([...book.entries, _entry('other-engine')]),
        now: _now,
        canCommit: () async => true,
      );
      pull.release.complete();
      expect((await syncing).status, CloudSyncStatus.sessionChanged);
      expect((await writer.loadNotebook()).entries.map((e) => e.id), [
        'base',
        'other-engine',
      ]);
      server.beforePull = null;
      expect(
        (await store.cloudSync.syncManualEntriesNow()).status,
        CloudSyncStatus.synced,
      );
      expect(store.notebook.notebook.entries.map((e) => e.id).toSet(), {
        'base',
        'remote',
        'other-engine',
      });
    },
  );

  test('native epoch is rechecked under the repository write lease', () async {
    final native = _NativeSession();
    final store = await openStore(native: native);
    await save(store, [_entry('existing')]);
    await store.cloudSync.enableCloudSyncWithNewKey();
    final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
    final remote = _Remote(server, await _keys(code));
    await remote.edit(_entry('remote'));
    final prefs = await SharedPreferences.getInstance();
    final before = prefs.getString(_prefsMeta);
    server.afterPull = () => native.epoch++;

    expect(
      (await store.cloudSync.syncManualEntriesNow()).status,
      CloudSyncStatus.sessionChanged,
    );
    expect(native.checkedWhileLocked, isTrue);
    expect(store.notebook.notebook.entries.single.id, 'existing');
    expect(
      (await (store.accountSessionRepository as LocalAssignmentRepository)
              .loadNotebook())
          .entries
          .single
          .id,
      'existing',
    );
    expect(prefs.getString(_prefsMeta), before);
    expect(await store.cloudSync.exportCloudSyncRecoveryCode(), isNull);
  });

  test(
    'invalidation after the notebook write rolls back both persisted values',
    () async {
      final store = await openStore();
      await save(store, [_entry('existing')]);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      await _Remote(server, await _keys(code)).edit(_entry('remote'));
      final prefs = await SharedPreferences.getInstance();
      final oldMeta = prefs.getString(_prefsMeta)!;
      final oldNotebook = prefs.getString('notebook_v1');
      final platform = SharedPreferencesStorePlatform.instance;
      addTearDown(() => SharedPreferencesStorePlatform.instance = platform);
      final write = _Block();
      SharedPreferencesStorePlatform.instance = _PreferencesFailure({
        for (final key in prefs.getKeys()) 'flutter.$key': prefs.get(key)!,
      }, afterNotebookWrite: write.pause);
      final syncing = store.cloudSync.syncManualEntriesNow();
      await write.entered.future;
      final paused = store.cloudSync.disableCloudSync();
      write.release.complete();
      expect((await syncing).status, CloudSyncStatus.sessionChanged);
      expect((await paused).status, CloudSyncStatus.disabled);
      expect(prefs.getString('notebook_v1'), oldNotebook);
      expect(jsonDecode(prefs.getString(_prefsMeta)!), {
        ...jsonDecode(oldMeta) as Map<String, dynamic>,
        'enabled': false,
      });
      expect(prefs.containsKey(_checkpoint), isFalse);
      expect(store.notebook.notebook.entries.single.id, 'existing');
    },
  );

  test(
    'restart rolls an interrupted notebook transaction back before loading',
    () async {
      final store = await openStore();
      await save(store, [_entry('retained')]);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final prefs = await SharedPreferences.getInstance();
      final originalMeta = prefs.getString(_prefsMeta);
      final originalNotebook = prefs.getString('notebook_v1');
      await prefs.setString(
        _checkpoint,
        jsonEncode({
          'notebookTransaction': true,
          'owner': AccountIdentity.hash(_account),
          'values': {'notebook_v1': originalNotebook, _prefsMeta: originalMeta},
        }),
      );
      await prefs.setString(
        'notebook_v1',
        StudyNotebook(entries: [_entry('partial')]).encode(),
      );
      await prefs.remove(_prefsMeta);

      final restored = await openStore();
      expect(restored.notebook.notebook.entries.single.id, 'retained');
      expect(restored.cloudSync.cloudSyncState.enabled, isTrue);
      expect(restored.cloudSync.cloudSyncState.hasRecoveryCode, isTrue);
      expect(prefs.getString(_prefsMeta), originalMeta);
      expect(prefs.containsKey(_checkpoint), isFalse);
    },
  );

  Future<void> seedSettings(
    SettingsServer settings,
    CloudSyncKeyMaterial keys,
    PinnedAssignments pins,
  ) async {
    expect(
      await SettingsCloudSyncEngine(settings).sync(
        keys: keys,
        binding: 'a' * 64,
        pins: pins,
        courses: CourseTermPreferences(entries: {'1:1': _archived}),
        metadataRaw: null,
        aliasToCanonical: const {},
        canCommit: () async => true,
        saveProgress: (_) async {},
        readCoursework: () async => const LocalCourseworkState.empty(),
        commit: (_, __, ___, ____) async => true,
      ),
      CloudSyncStatus.synced,
    );
  }

  test(
    'a peer pin survives when the same pull cancels local completion',
    () async {
      const work = 'cx:work:7:8:9';
      final repo = LocalAssignmentRepository();
      await repo.activateAccount(_account);
      final item = Assignment(
        id: work,
        courseName: 'Fixture',
        title: 'Peer pin',
        deadlineAt: _now.add(const Duration(days: 1)),
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: _now,
      );
      await repo.mergeAndSave([item]);
      final settings = SettingsServer();
      final store = await openStore(settings: settings, repository: repo);
      await store.cloudSync.enableCloudSyncWithNewKey();
      expect(await store.home.setLocallyCompleted(item, true), isTrue);
      await store.cloudSync.syncManualEntriesNow();
      final keys = await _keys(
        (await store.cloudSync.exportCloudSyncRecoveryCode())!,
      );
      final id = keys.workEntryId(work);
      final old = settings.rows[id]!;
      final envelope = await const CloudSyncCrypto().encryptSettingsPayload(
        keys: keys,
        entryId: id,
        recordVersion: old.version + 1,
        payload: {'key': work, 'locallyCompleted': false},
      );
      await settings.push(
        keys: keys,
        operations: [
          CloudSyncPushOperation(
            entryId: id,
            expectedVersion: old.version,
            deleted: false,
            envelope: envelope,
          ),
        ],
      );
      await seedSettings(settings, keys, PinnedAssignments(keys: [work]));
      final version = settings.rows['pins']!.version;
      await store.cloudSync.syncManualEntriesNow();
      expect(store.home.isLocallyCompleted(item), isFalse);
      expect(store.home.pinnedAssignments.keys, [work]);
      expect(settings.rows['pins']!.version, version);
    },
  );

  test(
    'settings-only recovery works, including after the old logout cleanup',
    () async {
      final settings = SettingsServer();
      final store = await openStore(settings: settings);
      final code = CloudSyncRecoveryCode.generate().format();
      final keys = await _keys(code);
      await seedSettings(
        settings,
        keys,
        PinnedAssignments(keys: ['cx:work:1:1:1']),
      );
      expect(
        (await store.cloudSync.enableCloudSyncWithRecoveryCode(code)).status,
        CloudSyncStatus.synced,
      );
      expect(await store.cloudSync.exportCloudSyncRecoveryCode(), code);
      expect(store.home.pinnedAssignments.keys, ['cx:work:1:1:1']);
      final prefs = await SharedPreferences.getInstance();
      final retainedByOldCode = prefs.getString(_settingsMeta)!;
      final oldManualSeed = jsonDecode(
        prefs.getString(_prefsMeta)!,
      )['localWriterSeed'];

      // v1.97.0 tag (9a215ad) logout calls SecureSessionStore.clear and then
      // LocalAssignmentRepository.clear. Simulate the exact retained key by
      // restoring it after the current logout executes the shared cleanup.
      await store.session.logout();
      expect(prefs.getString(_prefsMeta), isNull);
      expect(prefs.getString(_pinV2), isNull);
      expect(prefs.getString(_settingsMeta), isNull);
      await prefs.setString(_settingsMeta, retainedByOldCode);
      TestStorageSeeder.seedSecureStorage({'chaoxingAccount': _account});
      final upgraded = await openStore(settings: settings);
      expect(upgraded.home.pinnedAssignments.isEmpty, isTrue);
      expect(
        (await upgraded.cloudSync.enableCloudSyncWithRecoveryCode(code)).status,
        CloudSyncStatus.synced,
      );
      expect(
        jsonDecode(prefs.getString(_prefsMeta)!)['localWriterSeed'],
        isNot(oldManualSeed),
      );
      expect(upgraded.home.pinnedAssignments.keys, ['cx:work:1:1:1']);
      expect(upgraded.home.courseTermPreferences.entryFor('1:1'), _archived);
      expect(settings.batches, hasLength(2));
    },
  );

  test(
    'full settings probe validates later rows before changing existing key',
    () async {
      final settings = SettingsServer();
      final store = await openStore(settings: settings);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final original = await store.cloudSync.exportCloudSyncRecoveryCode();
      final candidate = CloudSyncRecoveryCode.generate().format();
      final keys = await _keys(candidate);
      await settings.seedCourse(keys, '1:1', _archived);
      await settings.seedCourse(keys, '2:2', _archived);
      final id = keys.courseEntryId('2:2');
      final row = settings.rows[id]!;
      settings.rows[id] = CloudSyncRemoteItem(
        entryId: id,
        seq: row.seq,
        version: row.version,
        deleted: false,
        envelope: const {'bad': true},
      );
      expect(
        (await store.cloudSync.enableCloudSyncWithRecoveryCode(
          candidate,
        )).status,
        CloudSyncStatus.invalidRemoteData,
      );
      expect(await store.cloudSync.exportCloudSyncRecoveryCode(), original);
      expect(store.home.courseTermPreferences.isEmpty, isTrue);
    },
  );

  for (final (failure, expected) in [
    (null, CloudSyncStatus.vaultNotFound),
    (CloudSyncStatus.unavailable, CloudSyncStatus.unavailable),
    (CloudSyncStatus.rateLimited, CloudSyncStatus.rateLimited),
    (
      CloudSyncStatus.authenticationFailed,
      CloudSyncStatus.authenticationFailed,
    ),
  ]) {
    test(
      'empty manual recovery respects settings probe status $expected',
      () async {
        final settings = SettingsServer()..pullFailure = failure;
        final store = await openStore(settings: settings);
        expect(
          (await store.cloudSync.enableCloudSyncWithRecoveryCode(
            CloudSyncRecoveryCode.generate().format(),
          )).status,
          expected,
        );
        expect(await store.cloudSync.exportCloudSyncRecoveryCode(), isNull);
      },
    );
  }

  test('old server leaves successful manual result and time intact', () async {
    final settings = SettingsServer()
      ..pullFailure = CloudSyncStatus.unavailable;
    final store = await openStore(settings: settings);
    await save(store, [_entry('active')]);
    expect(
      (await store.cloudSync.enableCloudSyncWithNewKey()).status,
      CloudSyncStatus.synced,
    );
    expect(
      store.cloudSync.cloudSyncState.lastResult?.status,
      CloudSyncStatus.synced,
    );
    expect(
      store.cloudSync.cloudSyncState.settingsStatus,
      CloudSyncStatus.unavailable,
    );
    expect(store.cloudSync.cloudSyncState.lastSyncedAt, _now);
  });

  for (final failure in [
    CloudSyncStatus.unavailable,
    CloudSyncStatus.rateLimited,
    CloudSyncStatus.invalidRemoteData,
  ]) {
    test(
      'skipped settings clears its previous result after manual $failure',
      () async {
        final settings = SettingsServer();
        final store = await openStore(settings: settings);
        expect(
          (await store.cloudSync.enableCloudSyncWithNewKey()).status,
          CloudSyncStatus.synced,
        );
        expect(
          store.cloudSync.cloudSyncState.settingsStatus,
          CloudSyncStatus.synced,
        );
        final settingsEvents = settings.events.toList();
        server.beforePull = () async =>
            throw CloudSyncTransportException(failure);
        expect((await store.cloudSync.syncManualEntriesNow()).status, failure);
        expect(store.cloudSync.cloudSyncState.lastResult?.status, failure);
        expect(store.cloudSync.cloudSyncState.settingsStatus, isNull);
        expect(settings.events, settingsEvents);
        server.beforePull = null;
        expect(
          (await store.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );
        expect(
          store.cloudSync.cloudSyncState.settingsStatus,
          CloudSyncStatus.synced,
        );
      },
    );
  }

  test(
    'remote manual pin survives a missing target until its tombstone',
    () async {
      final settings = SettingsServer();
      final store = await openStore(settings: settings);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final keys = await _keys(
        (await store.cloudSync.exportCloudSyncRecoveryCode())!,
      );
      final remote = _Remote(server, keys);
      await seedSettings(
        settings,
        keys,
        PinnedAssignments(keys: ['manual:new']),
      );
      await store.cloudSync.syncManualEntriesNow();
      expect(store.home.pinnedAssignments.keys, ['manual:new']);
      await save(store, [_entry('unrelated')]);
      expect(store.home.pinnedAssignments.keys, ['manual:new']);
      await remote.edit(_entry('new'));
      await remote.delete('new');
      await store.cloudSync.syncManualEntriesNow();
      expect(store.home.pinnedAssignments.isEmpty, isTrue);
      final restarted = await openStore(settings: settings);
      expect(restarted.home.pinnedAssignments.isEmpty, isTrue);
    },
  );

  Future<void> changeSettingsSession(
    JournalControllers store,
    String action,
  ) async {
    await switch (action) {
      'pause' => store.cloudSync.disableCloudSync(),
      'reset' => store.cloudSync.disableCloudSync(forgetKey: true),
      'switch' => store.session.loginChaoxing(
        account: 'B',
        password: 'fixture',
        agreementAccepted: true,
      ),
      'logout' => store.session.logout(),
      _ => throw ArgumentError.value(action),
    };
  }

  const peerPin = 'cx:work:9:9:9';
  final localEntry = _entry('local-pin');

  for (final action in ['pause', 'reset', 'switch', 'logout']) {
    for (final atCommitTail in [false, true]) {
      final phase = atCommitTail ? 'commit tail' : 'push receipt';
      test(
        'settings $phase tolerates $action and preserves the peer pin',
        () async {
          final settings = SettingsServer();
          final store = await openStore(settings: settings);
          await save(store, [localEntry]);
          await store.cloudSync.enableCloudSyncWithNewKey();
          expect(await store.home.toggleManualPin(localEntry), isTrue);
          final keys = await _keys(
            (await store.cloudSync.exportCloudSyncRecoveryCode())!,
          );
          await seedSettings(
            settings,
            keys,
            PinnedAssignments(keys: [peerPin]),
          );

          final original = SharedPreferencesStorePlatform.instance;
          final backend = _CommitTailPrefs(await original.getAll());
          addTearDown(() => SharedPreferencesStorePlatform.instance = original);
          SharedPreferencesStorePlatform.instance = backend;
          var commits = 0;
          Future<void>? changed;
          backend.onSettingsCheckpointCleared = () {
            commits++;
            if (atCommitTail) changed ??= changeSettingsSession(store, action);
          };
          if (!atCommitTail) {
            settings.mapPushResult = (receipt) => _SettingsReceipt(receipt, () {
              changed ??= changeSettingsSession(store, action);
            });
          }
          final result = await store.cloudSync.syncManualEntriesNow();
          expect(changed, isNotNull);
          await changed;
          expect(result.status, CloudSyncStatus.sessionChanged);
          expect(commits, atCommitTail ? 1 : 0);

          final prefs = await SharedPreferences.getInstance();
          await prefs.reload();
          final diskPins = PinnedAssignments.decode(prefs.getString(_pinV2));
          final diskCourses = prefs.getString(_courses);
          final retainedAccount = action == 'pause' || action == 'reset';
          expect(diskPins.keys, [
            if (retainedAccount && atCommitTail) peerPin,
            if (retainedAccount) localEntry.pinKey,
          ]);
          expect(store.home.pinnedAssignments, diskPins);
          expect(
            store.home.courseTermPreferences,
            diskCourses == null
                ? const CourseTermPreferences.empty()
                : CourseTermPreferences.decode(diskCourses),
          );
          expect(
            store.home.courseTermPreferences.entryFor('1:1'),
            retainedAccount && atCommitTail ? _archived : null,
          );
          if (action == 'switch') expect(store.session.account, 'B');
          if (action == 'logout') expect(store.session.account, isNull);

          settings.mapPushResult = null;
          final pushes = settings.batches.length;
          PinnedAssignments? peer;
          expect(
            await SettingsCloudSyncEngine(settings).sync(
              keys: keys,
              binding: 'b' * 64,
              pins: const PinnedAssignments.empty(),
              courses: const CourseTermPreferences.empty(),
              metadataRaw: null,
              aliasToCanonical: const {},
              canCommit: () async => true,
              saveProgress: (_) async {},
              readCoursework: () async => const LocalCourseworkState.empty(),
              commit: (pins, _, __, ___) async {
                peer = pins;
                return true;
              },
            ),
            CloudSyncStatus.synced,
          );
          expect(peer?.keys, [peerPin, localEntry.pinKey]);
          expect(settings.batches, hasLength(pushes));
        },
      );
    }
  }

  for (final action in ['pause', 'reset', 'switch', 'logout']) {
    test('settings rejects a response arriving after $action', () async {
      final settings = SettingsServer();
      final store = await openStore(settings: settings);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final before = settings.batches.length;
      final block = _Block();
      settings.beforePull = block.pause;
      final syncing = store.cloudSync.syncManualEntriesNow();
      await block.entered.future;
      final changed = switch (action) {
        'pause' => store.cloudSync.disableCloudSync(),
        'reset' => store.cloudSync.disableCloudSync(forgetKey: true),
        'switch' => store.session.loginChaoxing(
          account: 'B',
          password: 'fixture',
          agreementAccepted: true,
        ),
        _ => store.session.logout(),
      };
      block.release.complete();
      expect((await syncing).status, CloudSyncStatus.sessionChanged);
      await changed;
      expect(settings.batches.length, before);
      expect(store.cloudSync.cloudSyncState.enabled, isFalse);
      if (action == 'reset' || action == 'logout') {
        expect(
          (await SharedPreferences.getInstance()).get(_settingsMeta),
          isNull,
        );
      }
    });
  }

  for (final action in ['pause', 'reset']) {
    test(
      'settings memory follows disk when $action lands in the commit tail',
      () async {
        final settings = SettingsServer();
        final store = await openStore(settings: settings);
        await store.cloudSync.enableCloudSyncWithNewKey();
        final keys = await _keys(
          (await store.cloudSync.exportCloudSyncRecoveryCode())!,
        );
        await seedSettings(
          settings,
          keys,
          PinnedAssignments(keys: ['cx:work:9:9:9']),
        );
        final original = SharedPreferencesStorePlatform.instance;
        final backend = _CommitTailPrefs(await original.getAll());
        addTearDown(() => SharedPreferencesStorePlatform.instance = original);
        SharedPreferencesStorePlatform.instance = backend;
        Future<CloudSyncResult>? changed;
        backend.onSettingsCheckpointCleared = () {
          changed ??= store.cloudSync.disableCloudSync(
            forgetKey: action == 'reset',
          );
        };
        await store.cloudSync.syncManualEntriesNow();
        expect(changed, isNotNull);
        await changed;
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        final disk = PinnedAssignments.decode(prefs.getString(_pinV2)!);
        expect(disk.keys, ['cx:work:9:9:9']);
        expect(store.home.pinnedAssignments, disk);
        expect(
          store.home.courseTermPreferences,
          CourseTermPreferences.decode(prefs.getString(_courses)!),
        );
      },
    );
  }

  test(
    'failed same-account login republishes durable settings after the commit tail',
    () async {
      final settings = SettingsServer();
      final client = core.Client();
      final store = await openStore(settings: settings, client: client);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final keys = await _keys(
        (await store.cloudSync.exportCloudSyncRecoveryCode())!,
      );
      await settings.seedCourse(keys, '1:1', _archived);
      final original = SharedPreferencesStorePlatform.instance;
      final backend = _CommitTailPrefs(await original.getAll());
      addTearDown(() => SharedPreferencesStorePlatform.instance = original);
      SharedPreferencesStorePlatform.instance = backend;
      Future<void>? login;
      backend.onSettingsCheckpointCleared = () {
        client.failLogin = true;
        login ??= store.session.loginChaoxing(
          account: _account,
          password: 'fixture',
          agreementAccepted: true,
        );
      };
      await store.cloudSync.syncManualEntriesNow();
      expect(login, isNotNull);
      await login;
      expect(store.session.account, _account);
      expect(store.home.courseTermPreferences.entryFor('1:1'), _archived);
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      expect(
        CourseTermPreferences.decode(prefs.getString(_courses)!),
        store.home.courseTermPreferences,
      );
    },
  );

  test(
    'failed same-account login republishes the durable notebook and reminders',
    () async {
      final client = core.Client();
      final store = await openStore(client: client);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final remote = _Remote(
        server,
        await _keys((await store.cloudSync.exportCloudSyncRecoveryCode())!),
      );
      final reminder = _entry(
        'peer-note',
      ).copyWith(at: _now.add(const Duration(days: 1)), remind: true);
      await remote.edit(reminder);
      final original = SharedPreferencesStorePlatform.instance;
      final backend = _CommitTailPrefs(await original.getAll());
      addTearDown(() => SharedPreferencesStorePlatform.instance = original);
      SharedPreferencesStorePlatform.instance = backend;
      Future<void>? login;
      backend.onNotebookCheckpointCleared = () {
        client.failLogin = true;
        login ??= store.session.loginChaoxing(
          account: _account,
          password: 'fixture',
          agreementAccepted: true,
        );
      };
      await store.cloudSync.syncManualEntriesNow();
      expect(login, isNotNull);
      await login;
      expect(store.notebook.notebook.entries.map((entry) => entry.id), [
        reminder.id,
      ]);
      expect(notifications.lastManual, contains(reminder.id));
      final repository = LocalAssignmentRepository();
      expect(
        (await repository.loadNotebook()).encode(),
        store.notebook.notebook.encode(),
      );
    },
  );

  test(
    'login during lease release still schedules the committed notebook',
    () async {
      final diagnostics = <String>[];
      final priorLogger = journalDomainLogWarning;
      addTearDown(() => journalDomainLogWarning = priorLogger);
      journalDomainLogWarning = (tag, code, message, stack) {
        diagnostics.add('$tag/$code $message ${stack ?? ''}');
      };
      final native = _NativeSession();
      final client = core.Client();
      final store = await openStore(client: client, native: native);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final remote = _Remote(
        server,
        await _keys((await store.cloudSync.exportCloudSyncRecoveryCode())!),
      );
      final reminder = _entry(
        'during-release',
      ).copyWith(at: _now.add(const Duration(days: 1)), remind: true);
      await remote.edit(reminder);
      final original = SharedPreferencesStorePlatform.instance;
      final backend = _CommitTailPrefs(await original.getAll());
      addTearDown(() => SharedPreferencesStorePlatform.instance = original);
      SharedPreferencesStorePlatform.instance = backend;
      Future<void>? login;
      backend.onNotebookCheckpointCleared = () {
        native.onWriteRelease = () {
          client.failLogin = true;
          login = store.session.loginChaoxing(
            account: _account,
            password: 'fixture',
            agreementAccepted: true,
          );
        };
      };
      await store.cloudSync.syncManualEntriesNow();
      expect(login, isNotNull);
      await login;
      expect(store.notebook.notebook.entries.map((entry) => entry.id), [
        reminder.id,
      ]);
      expect(
        notifications.lastManual,
        contains(reminder.id),
        reason: '${store.sync.serviceWarnings}; $diagnostics',
      );
    },
  );

  for (final approximate in [true, false]) {
    test(
      'reminder health warning does not block editing, export or pause (approximate=$approximate)',
      () async {
        final settings = SettingsServer();
        final client = core.Client();
        final store = await openStore(settings: settings, client: client);
        await store.cloudSync.enableCloudSyncWithNewKey();
        final keys = await _keys(
          (await store.cloudSync.exportCloudSyncRecoveryCode())!,
        );
        await settings.seedCourse(keys, '1:1', _archived);
        final original = SharedPreferencesStorePlatform.instance;
        final backend = _CommitTailPrefs(await original.getAll());
        addTearDown(() => SharedPreferencesStorePlatform.instance = original);
        SharedPreferencesStorePlatform.instance = backend;
        Future<void>? login;
        backend.onSettingsCheckpointCleared = () {
          if (login != null) return;
          notifications.failAssignments = !approximate;
          notifications.approximateAssignments = approximate;
          client.failLogin = true;
          login = store.session.loginChaoxing(
            account: _account,
            password: 'fixture',
            agreementAccepted: true,
          );
        };
        await store.cloudSync.syncManualEntriesNow();
        await login;
        expect(store.home.courseTermPreferences.entryFor('1:1'), _archived);
        StudyNotebook edit(StudyNotebook book) => book.withEntries([
          ...book.entries,
          _entry('after-reminder-failure'),
        ]);
        expect(
          store.sync.serviceWarnings.any((warning) => warning.contains('提醒')),
          isTrue,
        );
        expect(
          await store.notebook.saveNotebook(edit, store.session.accountEpoch),
          isTrue,
        );
        final exported = await store.cloudSync.exportCloudSyncRecoveryCode();
        final paused = await store.cloudSync.disableCloudSync();
        expect(exported != null, isTrue);
        expect(paused.status, CloudSyncStatus.disabled);
      },
    );
  }

  test(
    'settings cannot push after manual data committed but publication failed',
    () async {
      final repo = _CloudPublicationFailureRepository();
      final settings = SettingsServer();
      final store = await openStore(settings: settings, repository: repo);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final keys = await _keys(
        (await store.cloudSync.exportCloudSyncRecoveryCode())!,
      );
      await _Remote(server, keys).edit(_entry('peer-before-settings'));
      await repo.saveCourseTermPreferences(
        CourseTermPreferences(entries: {'8:9': _archived}),
        _account,
      );
      repo.rejectPublication = true;
      final count = settings.batches.length;
      expect(
        (await store.cloudSync.syncManualEntriesNow()).status,
        CloudSyncStatus.synced,
      );
      expect(
        store.cloudSync.cloudSyncState.settingsStatus,
        CloudSyncStatus.invalidLocalData,
      );
      expect(settings.batches, hasLength(count));
      expect(
        (await repo.loadNotebook()).entries.map((entry) => entry.id),
        contains('peer-before-settings'),
      );
    },
  );

  test(
    'a matching recovery code repairs the missing key through pending publication',
    () async {
      final native = _AndroidKeys();
      final settings = SettingsServer();
      final client = core.Client();
      final store = await openStore(
        settings: settings,
        client: client,
        androidKeys: true,
      );
      await store.cloudSync.enableCloudSyncWithNewKey();
      final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
      final keys = await _keys(code);
      await settings.seedCourse(keys, '1:1', _archived);
      final original = SharedPreferencesStorePlatform.instance;
      final backend = _CommitTailPrefs(await original.getAll());
      addTearDown(() => SharedPreferencesStorePlatform.instance = original);
      SharedPreferencesStorePlatform.instance = backend;
      Future<void>? login;
      backend.onSettingsCheckpointCleared = () {
        if (login != null) return;
        native.slots.clear();
        client.failLogin = true;
        login = store.session.loginChaoxing(
          account: _account,
          password: 'fixture',
          agreementAccepted: true,
        );
      };
      await store.cloudSync.syncManualEntriesNow();
      expect(login, isNotNull);
      await login;
      expect(
        await store.notebook.saveNotebook(
          (book) => book,
          store.session.accountEpoch,
        ),
        isFalse,
      );
      expect(
        (await store.cloudSync.enableCloudSyncWithRecoveryCode(code)).status,
        CloudSyncStatus.synced,
      );
      expect(
        (await store.cloudSync.exportCloudSyncRecoveryCode()) == code,
        isTrue,
      );
      expect(
        await store.notebook.saveNotebook(
          (book) =>
              book.withEntries([...book.entries, _entry('after-key-repair')]),
          store.session.accountEpoch,
        ),
        isTrue,
      );
      expect(
        (await store.cloudSync.syncManualEntriesNow()).status,
        CloudSyncStatus.synced,
      );
    },
  );

  for (final recovery in ['retry', 'logout', 'switch']) {
    test(
      'failed first-recovery publication blocks stale edits before $recovery',
      () async {
        final repo = _CloudPublicationFailureRepository();
        final client = core.Client();
        final store = await openStore(client: client, repository: repo);
        final code = CloudSyncRecoveryCode.generate().format();
        final remote = _Remote(server, await _keys(code));
        final peer = _entry('recovered-peer');
        await remote.edit(peer);
        final original = SharedPreferencesStorePlatform.instance;
        final backend = _CommitTailPrefs(await original.getAll());
        addTearDown(() => SharedPreferencesStorePlatform.instance = original);
        SharedPreferencesStorePlatform.instance = backend;
        Future<void>? login;
        backend.onNotebookCheckpointCleared = () {
          if (login != null) return;
          repo.rejectPublication = true;
          client.failLogin = true;
          login = store.session.loginChaoxing(
            account: _account,
            password: 'fixture',
            agreementAccepted: true,
          );
        };
        await store.cloudSync.enableCloudSyncWithRecoveryCode(code);
        expect(login, isNotNull);
        await login;
        expect(store.notebook.notebook.entries, isEmpty);
        expect((await repo.loadNotebook()).entries.map((entry) => entry.id), [
          peer.id,
        ]);

        var evaluated = false;
        final wrote = await store.notebook.saveNotebook((book) {
          evaluated = true;
          return book.withEntries([...book.entries, _entry('added-locally')]);
        }, store.session.accountEpoch);
        expect(wrote, isFalse);
        expect(evaluated, isFalse);
        final notice = CourseNotice(
          id: 'cx:notice:fixture',
          courseName: 'Fixture',
          title: 'Notice',
          lastSyncedAt: _now,
        );
        const node = ChapterNode(
          sectionId: 'cx:chapter:fixture',
          level: 1,
          code: '1.1',
          title: 'Chapter',
          state: ChapterTaskState.pendingPoints,
          pendingPoints: 1,
        );
        final chapters = CourseChapterSnapshot(
          courseId: '1',
          clazzId: '2',
          courseName: 'Fixture',
          nodes: [node],
          lastSyncedAt: _now,
        );
        final reminderAt = _now.add(const Duration(days: 1));
        expect(
          await store.courses.createReminderFromNotice(
            notice,
            remindAt: reminderAt,
          ),
          isNull,
        );
        expect(
          await store.courses.createTodoFromChapterNode(chapters, node),
          isNull,
        );
        expect((await repo.loadNotebook()).entries.map((entry) => entry.id), [
          peer.id,
        ]);

        final attempts = repo.publicationAttempts;
        await store.refreshAssignments();
        expect(repo.publicationAttempts, greaterThan(attempts));
        expect((await repo.loadNotebook()).entries.map((entry) => entry.id), [
          peer.id,
        ]);
        if (recovery != 'retry') {
          if (recovery == 'logout') {
            await store.session.logout();
            expect(store.notebook.notebook.entries, isEmpty);
            TestStorageSeeder.seedSecureStorage({'chaoxingAccount': 'B'});
            await store.restoreSession();
          } else {
            client.failLogin = false;
            await store.session.loginChaoxing(
              account: 'B',
              password: 'fixture',
              agreementAccepted: true,
            );
          }
          expect(store.session.account, 'B');
          expect(store.notebook.notebook.entries, isEmpty);
          expect(
            await store.notebook.saveNotebook(
              (book) => book.withEntries([_entry('new-account-only')]),
              store.session.accountEpoch,
            ),
            isTrue,
          );
          expect((await repo.loadNotebook()).entries.map((entry) => entry.id), [
            'new-account-only',
          ]);
          return;
        }
        final block = _Block();
        repo.beforePublication = block.pause;
        final attemptsBeforeFlight = repo.publicationAttempts;
        final remindersBeforeFlight = notifications.reschedules;
        final refreshing = store.cloudSync.exportCloudSyncRecoveryCode();
        await block.entered.future.timeout(const Duration(seconds: 2));
        final outsideQueue = store.sync.syncAssignments();
        try {
          await Future<void>.delayed(Duration.zero);
          expect(repo.publicationAttempts - attemptsBeforeFlight, 1);
          expect(notifications.reschedules, remindersBeforeFlight);
          block.release.complete();
          expect((await refreshing) == null, isTrue);
          await outsideQueue;
          expect(repo.publicationAttempts - attemptsBeforeFlight, 1);
          expect(notifications.reschedules - remindersBeforeFlight, 0);
        } finally {
          if (!block.release.isCompleted) block.release.complete();
        }
        repo.rejectPublication = false;
        expect(
          (await store.cloudSync.exportCloudSyncRecoveryCode()) != null,
          isTrue,
        );
        expect(repo.publicationAttempts - attemptsBeforeFlight, 2);
        expect(notifications.reschedules - remindersBeforeFlight, 1);
        expect(
          await store.notebook.saveNotebook(
            (book) =>
                book.withEntries([...book.entries, _entry('added-locally')]),
            store.session.accountEpoch,
          ),
          isTrue,
        );
        expect(
          (await repo.loadNotebook()).entries.map((entry) => entry.id),
          unorderedEquals([peer.id, 'added-locally']),
        );
        final external = LocalAssignmentRepository();
        for (final entry in ['external-for-notice', 'external-for-chapter']) {
          await external.saveTrackedNotebook(
            _account,
            (book) => book.withEntries([...book.entries, _entry(entry)]),
            now: _now,
            canCommit: () async => true,
          );
          final created = entry.endsWith('notice')
              ? await store.courses.createReminderFromNotice(
                  notice,
                  remindAt: reminderAt,
                )
              : await store.courses.createTodoFromChapterNode(chapters, node);
          expect(created, isNotNull);
          expect(
            (await external.loadNotebook()).entries.map((item) => item.id),
            containsAll([peer.id, entry, created!.id]),
          );
        }
      },
    );
  }

  for (final failing in _settingsWithCourseworkKeys) {
    test('settings rolls back all five values if $failing fails', () async {
      final repo = LocalAssignmentRepository();
      addTearDown(repo.dispose);
      await repo.activateAccount(_account);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_pinV1, ['old-legacy-pin']);
      await prefs.setString(
        _courses,
        CourseTermPreferences(entries: {'2:2': _archived}).encode(),
      );
      await prefs.setString(_settingsMeta, '{"old":true}');
      final snapshot = await repo.loadCloudSettingsSnapshot(
        _account,
        canCommit: () async => true,
      );
      final old = [
        for (final key in _settingsWithCourseworkKeys) prefs.get(key),
      ];
      final original = SharedPreferencesStorePlatform.instance;
      final backend = _SettingsPrefs(await original.getAll(), failing);
      addTearDown(() => SharedPreferencesStorePlatform.instance = original);
      SharedPreferencesStorePlatform.instance = backend;
      await expectLater(
        repo.commitCloudSettingsSnapshot(
          _account,
          snapshot,
          PinnedAssignments(keys: ['remote']),
          CourseTermPreferences(entries: {'1:1': _archived}),
          '{"new":true}',
          canCommit: () async => true,
          courseworkChanges: {
            _checkpointWork: (
              before: null,
              after: const LocalCourseworkEntry(locallyCompleted: true),
            ),
          },
        ),
        throwsA(isA<Exception>()),
      );
      expect(backend.didFail, isTrue);
      await prefs.reload();
      expect([
        for (final key in _settingsWithCourseworkKeys) prefs.get(key),
      ], old);
      expect(prefs.getString(_checkpoint), isNull);
    });

    test(
      'restart restores settings checkpoint interrupted after $failing',
      () async {
        final first = await openStore();
        final prefs = await SharedPreferences.getInstance();
        final old = {
          for (final key in _settingsWithCourseworkKeys) key: prefs.get(key),
        };
        final next = {
          _pinV2: PinnedAssignments(keys: ['unfinished']).encode(),
          _pinV1: ['unfinished'],
          _courses: CourseTermPreferences(entries: {'1:1': _archived}).encode(),
          _settingsMeta: '{"unfinished":true}',
          _courseworkPrefsKey: LocalCourseworkState()
              .withLocallyCompleted(_checkpointWork, const [], true)
              .encode(),
        };
        await prefs.setString(
          _checkpoint,
          jsonEncode({
            'notebookTransaction': true,
            'settingsTransaction': true,
            'owner': AccountIdentity.hash(_account),
            'values': {
              'notebook_v1': prefs.get('notebook_v1'),
              _prefsMeta: prefs.get(_prefsMeta),
              ...old,
            },
          }),
        );
        for (final key in _settingsWithCourseworkKeys) {
          final value = next[key]!;
          if (value is String) {
            await prefs.setString(key, value);
          } else {
            await prefs.setStringList(key, value as List<String>);
          }
          if (key == failing) break;
        }
        final restored = await openStore();
        expect(restored.home.pinnedAssignments, first.home.pinnedAssignments);
        expect(
          restored.home.courseTermPreferences,
          first.home.courseTermPreferences,
        );
        expect({
          for (final key in _settingsWithCourseworkKeys) key: prefs.get(key),
        }, old);
        expect(prefs.getString(_checkpoint), isNull);
      },
    );
  }

  test('settings detects a concurrent legacy mirror write', () async {
    final settings = SettingsServer();
    final store = await openStore(settings: settings);
    await store.cloudSync.enableCloudSyncWithNewKey();
    final prefs = await SharedPreferences.getInstance();
    final block = _Block();
    settings.beforePull = block.pause;
    final syncing = store.cloudSync.syncManualEntriesNow();
    await block.entered.future;
    await prefs.setStringList(_pinV1, ['external']);
    block.release.complete();
    await syncing;
    expect(
      store.cloudSync.cloudSyncState.settingsStatus,
      CloudSyncStatus.sessionChanged,
    );
    expect(prefs.getStringList(_pinV1), ['external']);
  });

  test('rollback warning blocks settings before any remote access', () async {
    final settings = SettingsServer();
    final store = await openStore(settings: settings);
    await store.cloudSync.enableCloudSyncWithNewKey();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pinV2, 'damaged pins');
    settings.events.clear();
    expect(
      (await store.cloudSync.syncManualEntriesNow()).status,
      CloudSyncStatus.synced,
    );
    expect(
      store.cloudSync.cloudSyncState.settingsStatus,
      CloudSyncStatus.invalidLocalData,
    );
    expect(settings.events, isEmpty);
    expect(prefs.getString(_pinV2), 'damaged pins');
  });

  test(
    'settings commit remains durable when releasing the lease fails',
    () async {
      final native = _NativeSession();
      final repo = LocalAssignmentRepository(backgroundReminderGateway: native)
        ..crossEngineLockEnabled = true;
      addTearDown(repo.dispose);
      await repo.activateAccount(_account);
      final snapshot = await repo.loadCloudSettingsSnapshot(
        _account,
        canCommit: () async => true,
      );
      final next = PinnedAssignments(keys: ['durable']);
      var committed = false;
      native.failRelease = true;
      await expectLater(
        repo.commitCloudSettingsSnapshot(
          _account,
          snapshot,
          next,
          const CourseTermPreferences.empty(),
          '{"new":true}',
          canCommit: () async => true,
          didCommit: (_) => committed = true,
        ),
        throwsA(isA<LocalStorageLeaseReleaseException>()),
      );
      expect(committed, isTrue);
      expect(await repo.loadPinnedAssignments(_account), next);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(_pinV1), next.keys);
      expect(prefs.getString(_settingsMeta), '{"new":true}');
      expect(prefs.containsKey(_checkpoint), isFalse);
    },
  );

  test(
    'a settings response cannot write while a background writer holds the lease',
    () async {
      final settings = SettingsServer();
      final native = _NativeSession();
      final store = await openStore(settings: settings, native: native);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final before = settings.batches.length;
      final block = _Block();
      settings.beforePull = block.pause;
      final syncing = store.cloudSync.syncManualEntriesNow();
      await block.entered.future;
      native.denyLease = true;
      block.release.complete();
      expect((await syncing).status, CloudSyncStatus.synced);
      expect(
        store.cloudSync.cloudSyncState.settingsStatus,
        CloudSyncStatus.invalidLocalData,
      );
      expect(settings.batches.length, before);
    },
  );

  for (final manual in [true, false]) {
    test(
      'checkpoint fuse raised before push stops new sends (manual=$manual)',
      () async {
        final settings = SettingsServer();
        final repo = _CloudPublicationFailureRepository();
        final store = await openStore(settings: settings, repository: repo);
        await store.cloudSync.enableCloudSyncWithNewKey();
        if (manual) await save(store, [_entry('local-unsent')]);
        if (!manual) {
          await LocalAssignmentRepository().saveCourseTermPreferences(
            CourseTermPreferences(entries: {'7:8': _archived}),
            _account,
          );
        }
        final block = _Block();
        if (manual) {
          server.beforePull = block.pause;
        } else {
          repo.afterSettingsProgress = block.pause;
        }
        final manualSends = server.pushCalls;
        final settingsSends = settings.batches.length;
        final syncing = store.cloudSync.syncManualEntriesNow();
        await block.entered.future;
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_checkpoint, '{damaged midway');
          final peer = LocalAssignmentRepository();
          await expectLater(peer.loadNotebook(), throwsStateError);
          await peer.activateAccount(_account);
          expect(peer.syncCheckpointNeedsRecovery, isTrue);
        } finally {
          block.release.complete();
        }
        await syncing;
        expect(server.pushCalls, manualSends);
        expect(settings.batches, hasLength(settingsSends));
      },
    );
  }

  test(
    'Store sync keeps conflicting coursework while uploading its other domains',
    () async {
      final repo = LocalAssignmentRepository();
      await repo.activateAccount(_account);
      const key = 'cx:activity:7:8:99';
      const first = 'legacy-first-99';
      const second = 'legacy-second-99';
      final item = Assignment(
        id: first,
        source: AssignmentSource.classroomActivity,
        activityType: 42,
        persistedCourseTaskKey: key,
        courseName: 'Fixture',
        title: 'Activity',
        deadlineAt: null,
        deadlineTrusted: false,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: _now,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'chaoxing_journal_v2',
        jsonEncode({
          'schemaVersion': 2,
          'records': [item.toJson(), item.copyWith(id: second).toJson()],
          'hidden': <String>[],
          'lastSync': null,
        }),
      );
      final conflicting = LocalCourseworkState()
          .withLocallyCompleted(key, const [], true)
          .withManualDeadline(
            first,
            const [],
            _now.add(const Duration(days: 2)),
          )
          .withManualDeadline(
            second,
            const [],
            _now.add(const Duration(days: 3)),
          );
      await repo.saveCourseworkState(conflicting, _account);
      await repo.saveCourseTermPreferences(
        CourseTermPreferences(entries: {'7:8': _archived}),
        _account,
      );
      final settings = SettingsServer();
      final store = await openStore(settings: settings, repository: repo);
      final todo = _entry('independent-pin');
      await save(store, [todo]);
      expect(await store.home.toggleManualPin(todo), isTrue);
      await store.cloudSync.enableCloudSyncWithNewKey();
      expect(
        store.cloudSync.cloudSyncState.settingsStatus,
        CloudSyncStatus.synced,
      );
      expect(await repo.loadCourseworkState(_account), conflicting);
      final keys = await _keys(
        (await store.cloudSync.exportCloudSyncRecoveryCode())!,
      );
      expect(settings.rows, contains(keys.courseEntryId('7:8')));
      expect(settings.rows, contains('pins'));
      expect(settings.rows.containsKey(keys.workEntryId(key)), isFalse);
    },
  );

  test(
    'a checkpoint found under the prune lease preserves the durable pin',
    () async {
      final native = _NativeSession();
      final store = await openStore(native: native);
      final item = _entry('pinned');
      await save(store, [item]);
      expect(await store.home.toggleManualPin(item), isTrue);
      final prefs = await SharedPreferences.getInstance();
      native.onWriteRelease = () {
        native.beforeWriteLease = () async {
          await prefs.setString(_checkpoint, '{damaged-on-lease');
        };
      };
      await save(store, [item.copyWith(done: true)]);
      // The notebook save precedes the pruning save, so inject at the latter
      // by arming the lease hook from the notebook write receipt.
      expect(store.home.isManualPinned(item), isTrue);
      expect(prefs.getStringList(_pinV1), contains('manual:pinned'));
    },
  );

  test(
    'same-account relogin before scheduling retries the published reminder plan',
    () async {
      final client = core.Client();
      final store = await openStore(client: client);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final local = _entry('removed-with-file').copyWith(
        attachments: [
          ManualAttachment(
            id: 'fixture',
            kind: ManualAttachment.kindFile,
            name: 'fixture.pdf',
            relativePath: 'manual_attachments/fixture.pdf',
            mimeType: 'application/pdf',
            sizeBytes: 10,
            addedAt: _now,
          ),
        ],
      );
      await save(store, [local]);
      await store.cloudSync.syncManualEntriesNow();
      final keys = await _keys(
        (await store.cloudSync.exportCloudSyncRecoveryCode())!,
      );
      final remote = _Remote(server, keys);
      await remote.delete(local.id);
      final reminder = _entry(
        'remote-reminder',
      ).copyWith(at: _now.add(const Duration(days: 1)), remind: true);
      await remote.edit(reminder);
      Future<void>? login;
      attachments.beforeDelete = () {
        expect(store.notebook.notebook.entries.map((entry) => entry.id), [
          reminder.id,
        ]);
        client.failLogin = true;
        login = store.session.loginChaoxing(
          account: _account,
          password: 'fixture',
          agreementAccepted: true,
        );
      };
      await store.cloudSync.syncManualEntriesNow();
      expect(login, isNotNull);
      await login;
      expect(notifications.lastManual, [reminder.id]);
    },
  );

  test(
    'a failed prune blocks settings push until the pin drop is durable',
    () async {
      final settings = SettingsServer();
      final store = await openStore(settings: settings);
      final entry = _entry('active');
      await save(store, [entry]);
      expect(await store.home.toggleManualPin(entry), isTrue);
      await store.cloudSync.enableCloudSyncWithNewKey();
      final original = SharedPreferencesStorePlatform.instance;
      final backend = _SettingsPrefs(
        await original.getAll(),
        _pinV2,
        failAlways: true,
      );
      addTearDown(() => SharedPreferencesStorePlatform.instance = original);
      SharedPreferencesStorePlatform.instance = backend;
      await save(store, [entry.copyWith(done: true)]);
      final before = settings.batches.length;
      await store.cloudSync.syncManualEntriesNow();
      expect(backend.didFail, isTrue);
      expect(
        store.cloudSync.cloudSyncState.settingsStatus,
        CloudSyncStatus.invalidLocalData,
      );
      expect(settings.batches.length, before);
    },
  );

  group('Issue-b Step 3 session lifecycle & background fence', () {
    test(
      'M13: oldAccount==null login credential-save failure rollback preserves archives and quarantine copies',
      () async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('$archivePrefix$a', arc(a, book('only-A')));
        await prefs.setString('$archivePrefix$b', arc(b, book('only-B')));
        // Do NOT seed a quarantine zone first: verifies rollback calls
        // deactivateActiveScopePreservingRecords() rather than clear() even
        // when no quarantine/recovery keys exist yet.
        final session = core.Session()
          ..account = null
          ..failNextSave = true;
        final store = JournalTestHarness.createControllers(
          sessionStore: session,
          notificationService: notifications,
          widgetSnapshotService: core.WidgetService(),
          manualAttachmentService: attachments,
          chaoxingClient: core.Client(),
          cloudSyncTransport: server,
          clock: () => _now,
        );
        addTearDown(store.dispose);
        await store.restoreSession();
        expect(store.session.isAuthenticated, isFalse);

        await login(store, 'A');
        expect(store.session.isAuthenticated, isFalse);
        expect(store.session.error, isNotNull);
        expect(prefs.getString('$archivePrefix$a'), arc(a, book('only-A')));
        expect(prefs.getString('$archivePrefix$b'), arc(b, book('only-B')));
        expect(prefs.getString(ownerKey), isNull);
        expect(prefs.getString('notebook_v1'), isNull);
      },
    );

    test(
      'M14: repeated restoreSession under S2 5th-copy freeze preserves auth, resets cloud memory, runs privacy cleanup, skips widget/native overwrite, and unfreezes via Phase 2 dismiss',
      () async {
        final native = _TrackingNative();
        final widget = _TrackingWidgetService();
        final trackingNotif = _TrackingNotifications();
        final store = JournalTestHarness.createControllers(
          sessionStore: SecureSessionStore(),
          notificationService: trackingNotif,
          widgetSnapshotService: widget,
          manualAttachmentService: attachments,
          chaoxingClient: core.Client(),
          cloudSyncTransport: server,
          clock: () => _now,
          nativeReminderDeliveryEnabled: true,
          backgroundReminderGateway: native,
        );
        addTearDown(store.dispose);
        await store.restoreSession();
        await store.cloudSync.enableCloudSyncWithNewKey();
        await save(store, [_entry('only-A')]);
        expect(store.cloudSync.cloudSyncState.pendingCount, greaterThan(0));

        // Seed formal archive + 4 full unverified slots + 5th doubtful active scope + pending privacy cleanup.
        final prefs = await SharedPreferences.getInstance();
        String unverifiedSlot(String id) => jsonEncode({
          'owner': a,
          'values': {'notebook_v1': book(id)},
        });
        await prefs.setString('$archivePrefix$a', arc(a, book('only-A')));
        await prefs.setString('$unverifiedPrefix$a', unverifiedSlot('s0'));
        await prefs.setString(
          'journal_account_unverified_history_$a',
          jsonEncode([
            unverifiedSlot('s1'),
            unverifiedSlot('s2'),
            unverifiedSlot('s3'),
          ]),
        );
        await prefs.setString('notebook_v1', book('s4-fifth'));
        await prefs.setString(_checkpoint, '{damaged-5th');
        await prefs.setBool('notification_privacy_cleanup_pending_v1', true);

        native.updateSettingsCalls = 0;
        widget.unauthenticatedEmptyWipes = 0;
        trackingNotif.cancelPrivateCalls = 0;

        // Repeated restoreSession on the already-used Store hits 5th-copy S2 freeze.
        await store.restoreSession();
        expect(store.session.isAuthenticated, isTrue);
        expect(store.cloudSync.cloudSyncState.pendingCount, 0);
        expect(widget.unauthenticatedEmptyWipes, 0);
        expect(native.updateSettingsCalls, 0);
        expect(trackingNotif.cancelPrivateCalls, greaterThan(0));
        expect(
          await store.accountSessionRepository.checkActiveScopeFence(),
          isTrue,
        );

        // Phase 2 self-service single-slot dismiss unfreezes S2 in place!
        final bundle = (await store.session.readCheckpointRecoveryCopies())!;
        expect(
          await store.session.dismissUnverifiedRecoveryCopy(
            expectedEpoch: store.session.accountEpoch,
            bundleFingerprint: bundle.fingerprint,
            slot: 0,
          ),
          isTrue,
        );
        expect(
          await store.accountSessionRepository.checkActiveScopeFence(),
          isFalse,
        );
        expect(store.notebook.notebook.entries.map((e) => e.id).toList(), [
          'only-A',
        ]);
        expect(
          prefs.getString('journal_account_unverified_history_$a'),
          contains('s4-fifth'),
        );
      },
    );

    test(
      'M15: same-account manual relogin under rejectMarkerWrite fence skips version marker, native settings, and post-login sync',
      () async {
        final native = _TrackingNative();
        final client = _CountingClient();
        final store = await openStore(native: native, client: client);
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('last_launched_app_version_code_v1');
        await prefs.setString('$archivePrefix$a', arc(a, book('only-A')));
        await prefs.setString('$archivePrefix$b', arc(b, book('only-B')));
        await prefs.setString('notebook_v1', book('mixed-origin'));
        await prefs.setString(_checkpoint, '{interrupted-relogin');

        final original = SharedPreferencesStorePlatform.instance;
        addTearDown(() => SharedPreferencesStorePlatform.instance = original);
        final backend = _ReviewFailure(await original.getAll())
          ..rejectMarkerWrite = true;
        SharedPreferencesStorePlatform.instance = backend;

        native.updateSettingsCalls = 0;
        native.syncLeaseCalls = 0;
        client.fetchCalls = 0;

        await login(store, 'A');
        await Future<void>.delayed(Duration.zero);
        await store.operationQueue.enqueue(() async {});
        expect(store.session.operationError, isNull);
        expect(store.session.isAuthenticated, isTrue);
        expect(store.sessionController.journalRestoreFailed, isTrue);
        expect(
          await store.accountSessionRepository.checkActiveScopeFence(),
          isTrue,
        );
        expect(native.updateSettingsCalls, 0);
        expect(native.syncLeaseCalls, 0);
        expect(client.fetchCalls, 0);
        expect(store.sync.syncReport.phase, SyncPhase.idle);
        expect(store.sync.syncReport.attemptedAt, isNull);
        expect(
          store.sessionController.recoveryWarnings,
          contains('账号本机记录待恢复或已冻结，已暂缓同步与提醒迁移'),
        );
        expect(
          (await backend.getAll())['flutter.last_launched_app_version_code_v1'],
          isNull,
        );
      },
    );

    test(
      'background automatic check and foreground runDueAutoSync early-exit under active scope fence with zero remote reads',
      () async {
        final client = _CountingClient();
        final daytimeClock = DateTime(2026, 12, 1, 10, 0);
        final store = JournalTestHarness.createControllers(
          sessionStore: SecureSessionStore(),
          notificationService: notifications,
          widgetSnapshotService: core.WidgetService(),
          manualAttachmentService: attachments,
          chaoxingClient: client,
          cloudSyncTransport: server,
          clock: () => daytimeClock,
        );
        addTearDown(store.dispose);
        await store.restoreSession();
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_checkpoint, '{damaged-bg');
        client.fetchCalls = 0;

        final bgResult = await store.syncController
            .runBackgroundAutomaticCheckAndRecord(
              BackgroundSyncTrigger.daytime,
            );
        expect(bgResult.success, isFalse);
        expect(bgResult.skipped, isTrue);
        expect(
          bgResult.skipReason,
          BackgroundCheckResult.checkpointRecoveryFenceSkipReason,
        );
        expect(bgResult.remoteReadInvoked, isFalse);
        expect(bgResult.nextTargetAt, isNull);
        expect(client.fetchCalls, 0);

        final dueRan = await store.sync.runDueAutoSync(now: daytimeClock);
        expect(dueRan, isFalse);
        expect(client.fetchCalls, 0);
      },
    );
  });

  group('Issue-b Step 4 double-engine cloud rollback reconciliation', () {
    test(
      'C1 (M16): one-time T1 sanitize strips stale unpushed delete while uploading post-recovery delete across A->B->A round-trip',
      () async {
        final store = await openStore();
        final eStale = _entry('e_stale');
        final eAfter = _entry('e_after');
        final eKeep = _entry('e_keep');
        await save(store, [eStale, eAfter, eKeep]);
        await store.cloudSync.enableCloudSyncWithNewKey();
        expect(
          (await store.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );
        // Create offline deletion of e_stale at T1 (pause server so it stays dirty/unpushed).
        server.beforePush = () async {
          throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
        };
        await save(store, [eAfter, eKeep]);
        await store.cloudSync.syncManualEntriesNow();
        server.beforePush = null;

        // Snapshot T1 active scope into a trusted formal archive_A, then inject damaged switch.
        final prefs = await SharedPreferences.getInstance();
        final t1Values = <String, Object?>{
          'notebook_v1': prefs.getString('notebook_v1'),
          _prefsMeta: prefs.getString(_prefsMeta),
        };
        await prefs.setString(
          '$archivePrefix$a',
          jsonEncode({'owner': a, 'trustedProvenance': 1, 'values': t1Values}),
        );
        await prefs.setString('$archivePrefix$b', arc(b, book('only-B')));
        await prefs.setString('notebook_v1', book('polluted-switch'));
        await prefs.setString(_checkpoint, '{damaged-c1');

        // Cold restart -> W1..W9 rolls back to T1 and runs ONE-TIME sanitize.
        final recovered = await openStore();
        expect(recovered.session.hasCloudCheckpointRecoveryBackup, isTrue);
        // After recovery, user explicitly deletes e_after.
        await save(recovered, [eKeep]);
        // Round-trip A -> B -> A must NOT re-run sanitize or undo e_after deletion!
        await login(recovered, 'B');
        await login(recovered, 'A');
        expect(
          await recovered.session.clearCloudCheckpointRecoveryBackup(
            recovered.session.accountEpoch,
            recovered.session.cloudCheckpointRecoveryFingerprint!,
          ),
          isTrue,
        );
        final res = await recovered.cloudSync.syncManualEntriesNow();
        expect(res.status, CloudSyncStatus.synced);
        final ids = recovered.notebook.notebook.entries
            .map((e) => e.id)
            .toSet();
        expect(ids, containsAll(['e_stale', 'e_keep']));
        expect(ids, isNot(contains('e_after')));
        // Server must have e_after tombstoned and e_stale alive.
        final code = (await recovered.cloudSync.exportCloudSyncRecoveryCode())!;
        final peer = _Remote(server, await _keys(code));
        await peer.sync();
        final remoteIds = peer.notebook.entries.map((e) => e.id).toSet();
        expect(remoteIds, containsAll(['e_stale', 'e_keep']));
        expect(remoteIds, isNot(contains('e_after')));
      },
    );

    test(
      'C2: rotated localWriterSeed preserves newer same-writer T2 cloud edit and emits conflict copy for stale T1 offline edit',
      () async {
        final store = await openStore();
        await save(store, [_entry('e_edit', title: 'v1')]);
        await store.cloudSync.enableCloudSyncWithNewKey();
        final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
        final keyMat = await _keys(code);
        final prefs = await SharedPreferences.getInstance();
        final oldSeed =
            (jsonDecode(prefs.getString(_prefsMeta)!) as Map)['localWriterSeed']
                as String;

        // T1 has an unpushed offline edit on e_edit.
        server.beforePush = () async {
          throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
        };
        await save(store, [_entry('e_edit', title: 'T1-offline')]);
        await store.cloudSync.syncManualEntriesNow();
        server.beforePush = null;

        final t1Values = <String, Object?>{
          'notebook_v1': prefs.getString('notebook_v1'),
          _prefsMeta: prefs.getString(_prefsMeta),
        };
        // Simulate T2 from the SAME old localWriterSeed pushing v2='T2-cloud' to cloud.
        await _Remote(
          server,
          keyMat,
        ).edit(_entry('e_edit', title: 'T2-cloud'), writerSeed: oldSeed);

        await prefs.setString(
          '$archivePrefix$a',
          jsonEncode({'owner': a, 'trustedProvenance': 1, 'values': t1Values}),
        );
        await prefs.setString('$archivePrefix$b', arc(b, book('only-B')));
        await prefs.setString('notebook_v1', book('polluted-c2'));
        await prefs.setString(_checkpoint, '{damaged-c2');

        final recovered = await openStore();
        expect(
          await recovered.session.clearCloudCheckpointRecoveryBackup(
            recovered.session.accountEpoch,
            recovered.session.cloudCheckpointRecoveryFingerprint!,
          ),
          isTrue,
        );
        expect(
          (await recovered.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );
        final titles = recovered.notebook.notebook.entries
            .map((e) => e.title)
            .toList();
        expect(titles, contains('T2-cloud'));
        expect(
          titles.any((t) => t.contains('T1-offline') && t.contains('冲突副本')),
          isTrue,
        );
      },
    );

    test(
      'C3 (M17): unclaimed->A rollback keeps same-version cloud pin w1, unhides w1, keeps user post-recovery hide/pin/course edits',
      () async {
        final settings = SettingsServer();
        final store = await openStore(settings: settings);
        final w1 = core.sample('w1');
        final wUserHide = core.sample('w_user_hide');
        final pNew = core.sample('p_new');
        final repo =
            store.accountSessionRepository as LocalAssignmentRepository;
        await repo.mergeAndSave([w1, wUserHide, pNew]);
        await store.syncController.reloadJournal();
        expect(await store.home.togglePin(w1), isTrue);
        await store.cloudSync.enableCloudSyncWithNewKey();
        expect(
          (await store.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );
        expect(
          store.cloudSync.cloudSyncState.settingsStatus,
          CloudSyncStatus.synced,
        );

        // Cloud course 1:1 advances v1->archived(v2)->auto(v3) on another device; pins stay v1={w1}.
        final code = (await store.cloudSync.exportCloudSyncRecoveryCode())!;
        final keyMat = await _keys(code);
        await settings.seedCourse(keyMat, '1:1', _archived, version: 1);
        await settings.seedCourse(
          keyMat,
          '1:1',
          const CourseTermOverride(),
          version: 2,
        );

        // Prepare T1: w1 was hidden locally (clearing local pins={}) and 1:1 was archived locally,
        // with a pending settings outbox trying to revoke w1.
        await store.home.setAssignmentsHidden([w1.id], true);
        await store.courses.setCourseArchiveMode(
          '1:1',
          CourseArchiveMode.archived,
        );
        final prefs = await SharedPreferences.getInstance();
        final rawSettingsMeta =
            jsonDecode(prefs.getString(_settingsMeta)!) as Map<String, Object?>;
        rawSettingsMeta['outbox'] = <String, Object?>{'opId': 'stale-op'};
        final t1Values = <String, Object?>{
          'chaoxing_journal_v2': prefs.getString('chaoxing_journal_v2'),
          _prefsMeta: prefs.getString(_prefsMeta),
          _settingsMeta: jsonEncode(rawSettingsMeta),
          _pinV2: const PinnedAssignments.empty().encode(),
          _pinV1: const <String>[],
          _courses: prefs.getString(_courses),
        };

        // Simulate unclaimed -> A damaged switch.
        await prefs.remove(ownerKey);
        await prefs.setString(
          '$archivePrefix$a',
          jsonEncode({'owner': a, 'trustedProvenance': 1, 'values': t1Values}),
        );
        await prefs.setString('$archivePrefix$b', arc(b, book('only-B')));
        await prefs.setString('notebook_v1', book('unclaimed-mixed'));
        await prefs.setString(_checkpoint, '{damaged-c3');

        final recovered = await openStore(settings: settings);
        // After recovery, user pins p_new, sets 1:1 blockMode=allowed, and manually hides w_user_hide.
        expect(await recovered.home.togglePin(pNew), isTrue);
        await recovered.courses.setCourseBlockMode(
          '1:1',
          CourseBlockMode.allowed,
        );
        expect(
          await recovered.home.setAssignmentsHidden([wUserHide.id], true),
          isTrue,
        );

        expect(
          await recovered.session.clearCloudCheckpointRecoveryBackup(
            recovered.session.accountEpoch,
            recovered.session.cloudCheckpointRecoveryFingerprint!,
          ),
          isTrue,
        );
        final result = await recovered.cloudSync.syncManualEntriesNow();
        expect(result.status, CloudSyncStatus.synced);
        expect(
          recovered.cloudSync.cloudSyncState.settingsStatus,
          CloudSyncStatus.synced,
        );
        // w1 survived on cloud AND was unhidden in memory + disk; p_new was added; w_user_hide stayed hidden!
        expect(
          recovered.home.pinnedAssignments.keys,
          containsAll([
            AssignmentPersonalStateCoordinator.pinKeyOf(w1),
            AssignmentPersonalStateCoordinator.pinKeyOf(pNew),
          ]),
        );
        expect(
          recovered.syncController.hiddenAssignments.map((a) => a.id),
          isNot(contains(w1.id)),
        );
        expect(
          recovered.syncController.hiddenAssignments.map((a) => a.id),
          contains(wUserHide.id),
        );
        // Course 1:1 took cloud auto for archiveMode while preserving user's post-recovery blockMode=allowed!
        final c11 = recovered.personalController.courseTermPreferences.entryFor(
          '1:1',
        );
        expect(c11?.archiveMode, CourseArchiveMode.auto);
        expect(c11?.blockMode, CourseBlockMode.allowed);
      },
    );

    test(
      'C4 (M18): Stage II/III crash finishes unhide on cold restart, and unobserved ended exam pin survives partial refresh until observed',
      () async {
        final settings = SettingsServer();
        final w1 = core.sample('w1');
        final exam1 = Assignment(
          id: 'cx:exam:1:2:e1',
          source: AssignmentSource.exam,
          courseName: '样例课',
          title: '期末考试',
          deadlineAt: _now.subtract(const Duration(hours: 2)),
          deadlineTrusted: true,
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: _now.subtract(const Duration(days: 1)),
          exam: ExamInfo(
            examId: 'e1',
            endAt: _now.subtract(const Duration(hours: 2)),
            endTrusted: true,
            lifecycle: 'ended',
          ),
        );
        final otherWork = core.sample('other_work');

        // Sub-case 1: Stage II/III crash recovery.
        final baseStore = await openStore(settings: settings);
        final baseRepo =
            baseStore.accountSessionRepository as LocalAssignmentRepository;
        await baseRepo.mergeAndSave([w1, exam1, otherWork]);
        await baseStore.syncController.reloadJournal();
        // Pin w1 and exam1 on cloud (seed exam1 pin directly on cloud as if extended in T2).
        expect(await baseStore.home.togglePin(w1), isTrue);
        await baseStore.cloudSync.enableCloudSyncWithNewKey();
        expect(
          (await baseStore.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );
        final code = (await baseStore.cloudSync.exportCloudSyncRecoveryCode())!;
        final keyMat = await _keys(code);
        await settings.seedPins(
          keyMat,
          PinnedAssignments(
            keys: [
              AssignmentPersonalStateCoordinator.pinKeyOf(w1),
              AssignmentPersonalStateCoordinator.pinKeyOf(exam1),
            ],
          ),
          version: 2,
        );

        // Prepare T1 archive where w1 is hidden and exam1 is stale-ended, local pins={}.
        await baseStore.home.setAssignmentsHidden([w1.id], true);
        final prefs = await SharedPreferences.getInstance();
        final t1Values = <String, Object?>{
          'chaoxing_journal_v2': prefs.getString('chaoxing_journal_v2'),
          _prefsMeta: prefs.getString(_prefsMeta),
          _settingsMeta: prefs.getString(_settingsMeta),
          _pinV2: const PinnedAssignments.empty().encode(),
          _pinV1: const <String>[],
        };
        await prefs.setString(
          '$archivePrefix$a',
          jsonEncode({'owner': a, 'trustedProvenance': 1, 'values': t1Values}),
        );
        await prefs.setString('$archivePrefix$b', arc(b, book('only-B')));
        await prefs.setString('notebook_v1', book('polluted-c4'));
        await prefs.setString(_checkpoint, '{damaged-c4');

        // Crash right at Stage III updateCompletionMany(false)!
        final crashingRepo = _FailFirstUnhideRepo();
        final crashedStore = await openStore(
          settings: settings,
          repository: crashingRepo,
        );
        expect(
          await crashedStore.session.clearCloudCheckpointRecoveryBackup(
            crashedStore.session.accountEpoch,
            crashedStore.session.cloudCheckpointRecoveryFingerprint!,
          ),
          isTrue,
        );
        await crashedStore.cloudSync.syncManualEntriesNow();
        expect(crashingRepo.failedOnce, isTrue);

        // Cold restart finishes Stage III BEFORE loading journal -> w1 unhidden, zero revocation!
        final client = _ProgrammableClient();
        final cold = await openStore(settings: settings, client: client);
        expect(
          cold.syncController.hiddenAssignments.map((a) => a.id),
          isNot(contains(w1.id)),
        );
        final batchesBefore = settings.batches.length;
        expect(
          (await cold.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );
        expect(
          cold.cloudSync.cloudSyncState.settingsStatus,
          CloudSyncStatus.synced,
        );
        expect(settings.batches.length, batchesBefore);
        expect(
          cold.home.pinnedAssignments.keys,
          containsAll([
            AssignmentPersonalStateCoordinator.pinKeyOf(w1),
            AssignmentPersonalStateCoordinator.pinKeyOf(exam1),
          ]),
        );

        // Partial sync observing ONLY otherWork must keep exam1 protected from stale isExamEnded!
        client.nextItems = [otherWork];
        await cold.sync.syncAssignments();
        expect(
          cold.home.pinnedAssignments.keys,
          containsAll([
            AssignmentPersonalStateCoordinator.pinKeyOf(w1),
            AssignmentPersonalStateCoordinator.pinKeyOf(exam1),
          ]),
        );

        // Once sync actually observes exam1 as still ended, exam1 is acknowledged & pruned!
        client.nextItems = [exam1, otherWork];
        await cold.sync.syncAssignments();
        expect(
          cold.home.pinnedAssignments.keys,
          contains(AssignmentPersonalStateCoordinator.pinKeyOf(w1)),
        );
        expect(
          cold.home.pinnedAssignments.keys,
          isNot(contains(AssignmentPersonalStateCoordinator.pinKeyOf(exam1))),
        );
      },
    );

    test(
      'R1-05 (P0-05): cold restart after ack before first settings sync does not auto-prune stale T1 ended exam pin; explicit user unpin still syncs',
      () async {
        final settings = SettingsServer();
        final exam1 = Assignment(
          id: 'cx:exam:1:2:e_r105',
          source: AssignmentSource.exam,
          courseName: '样例课',
          title: '待对账期末考试',
          deadlineAt: _now.subtract(const Duration(hours: 2)),
          deadlineTrusted: true,
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: _now.subtract(const Duration(days: 1)),
          exam: ExamInfo(
            examId: 'e_r105',
            endAt: _now.subtract(const Duration(hours: 2)),
            endTrusted: true,
            lifecycle: 'ended',
          ),
        );
        final examPinKey = AssignmentPersonalStateCoordinator.pinKeyOf(exam1);
        final activeWork = core.sample('w_active_r105');
        final activePinKey = AssignmentPersonalStateCoordinator.pinKeyOf(
          activeWork,
        );

        // Setup cloud with exam1 + activeWork pinned and T1 archive ALSO pinning both.
        final baseStore = await openStore(settings: settings);
        final baseRepo =
            baseStore.accountSessionRepository as LocalAssignmentRepository;
        await baseRepo.mergeAndSave([exam1, activeWork]);
        await baseStore.syncController.reloadJournal(updateDependents: false);
        await baseStore.cloudSync.enableCloudSyncWithNewKey();
        final code = (await baseStore.cloudSync.exportCloudSyncRecoveryCode())!;
        final keyMat = await _keys(code);
        await settings.seedPins(
          keyMat,
          PinnedAssignments(keys: [examPinKey, activePinKey]),
          version: 1,
        );

        final prefs = await SharedPreferences.getInstance();
        final t1Values = <String, Object?>{
          'chaoxing_journal_v2': prefs.getString('chaoxing_journal_v2'),
          _prefsMeta: prefs.getString(_prefsMeta),
          _settingsMeta: prefs.getString(_settingsMeta),
          _pinV2: PinnedAssignments(keys: [examPinKey, activePinKey]).encode(),
          _pinV1: <String>[examPinKey, activePinKey],
        };
        await prefs.setString(
          '$archivePrefix$a',
          jsonEncode({'owner': a, 'trustedProvenance': 1, 'values': t1Values}),
        );
        await prefs.setString('$archivePrefix$b', arc(b, book('only-B')));
        await prefs.setString('notebook_v1', book('polluted-r105'));
        await prefs.setString(_checkpoint, '{damaged-r105');

        // Step 1: Recover T1 and acknowledge backup, WITHOUT running settings sync yet.
        final recovered = await openStore(settings: settings);
        expect(
          await recovered.session.clearCloudCheckpointRecoveryBackup(
            recovered.session.accountEpoch,
            recovered.session.cloudCheckpointRecoveryFingerprint!,
          ),
          isTrue,
        );

        // Step 2: Cold restart BEFORE first settings sync -> exam1 must NOT be auto-pruned!
        final restarted = await openStore(settings: settings);
        expect(
          restarted.home.pinnedAssignments.keys,
          containsAll([examPinKey, activePinKey]),
        );

        // Step 3: Run first settings cloud sync -> zero revocation push to cloud, exam1 stays pinned!
        final batchesBefore = settings.batches.length;
        expect(
          (await restarted.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );
        expect(settings.batches.length, batchesBefore);
        expect(
          restarted.home.pinnedAssignments.keys,
          containsAll([examPinKey, activePinKey]),
        );

        // Counter-example: explicit user unpin of activeWork after recovery DOES push revocation to cloud while keeping exam1!
        await prefs.setString(
          '$archivePrefix$a',
          jsonEncode({'owner': a, 'trustedProvenance': 1, 'values': t1Values}),
        );
        await prefs.setString('notebook_v1', book('polluted-r105-b'));
        await prefs.setString(_checkpoint, '{damaged-r105-b');
        final rec2 = await openStore(settings: settings);
        expect(
          await rec2.session.clearCloudCheckpointRecoveryBackup(
            rec2.session.accountEpoch,
            rec2.session.cloudCheckpointRecoveryFingerprint!,
          ),
          isTrue,
        );
        expect(await rec2.home.togglePin(activeWork), isTrue);
        expect(rec2.home.pinnedAssignments.keys, isNot(contains(activePinKey)));
        final batchesBeforeExplicit = settings.batches.length;
        expect(
          (await rec2.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );
        expect(settings.batches.length, greaterThan(batchesBeforeExplicit));
        expect(rec2.home.pinnedAssignments.keys, isNot(contains(activePinKey)));
        expect(rec2.home.pinnedAssignments.keys, contains(examPinKey));
      },
    );

    test(
      'R1-08-e2e (P1-08): logging into verified B with 4 full B slots enters fenced S2 for B, forbids A access, and unfreezes after B dismisses 1 slot',
      () async {
        final native = _TrackingNative();
        final client = _CountingClient();
        final store = await openStore(native: native, client: client);
        await save(store, [_entry('clean-A')]);

        final prefs = await SharedPreferences.getInstance();
        String unverifiedB(String id) => jsonEncode({
          'owner': b,
          'values': {'notebook_v1': book(id)},
        });
        await prefs.setString('$archivePrefix$b', unverifiedB('b-5th'));
        await prefs.setString('$unverifiedPrefix$b', unverifiedB('b0'));
        await prefs.setString(
          'journal_account_unverified_history_$b',
          jsonEncode([unverifiedB('b1'), unverifiedB('b2'), unverifiedB('b3')]),
        );

        // While A is logged in, A has NO access to B's slots.
        expect(store.session.hasUnverifiedCheckpointCopy, isFalse);
        expect(await store.session.readCheckpointRecoveryCopies(), isNull);

        native.updateSettingsCalls = 0;
        client.fetchCalls = 0;
        await login(store, 'B');
        await Future<void>.delayed(Duration.zero);
        await store.operationQueue.enqueue(() async {});

        // Verified B is authenticated in fenced S2, with A's active data cleared and B's 5th archive preserved.
        expect(store.session.operationError, isNull);
        expect(store.session.isAuthenticated, isTrue);
        expect(store.session.account, 'B');
        expect(
          await store.accountSessionRepository.checkActiveScopeFence(),
          isTrue,
        );
        expect(prefs.getString('notebook_v1'), isNull);
        expect(prefs.getString('$archivePrefix$a'), contains('clean-A'));
        expect(prefs.getString('$archivePrefix$b'), contains('b-5th'));
        expect(native.updateSettingsCalls, 0);
        expect(client.fetchCalls, 0);

        // B sees B's 4 unverified copies and dismisses slot 0 -> unfreezes in place!
        expect(store.session.hasUnverifiedCheckpointCopy, isTrue);
        final bundleB = (await store.session.readCheckpointRecoveryCopies())!;
        expect(
          bundleB.copies.where(
            (c) => c.source == CheckpointRecoverySource.unverifiedActive,
          ),
          hasLength(4),
        );
        expect(
          await store.session.dismissUnverifiedRecoveryCopy(
            expectedEpoch: store.session.accountEpoch,
            bundleFingerprint: bundleB.fingerprint,
            slot: 0,
          ),
          isTrue,
        );
        expect(
          await store.accountSessionRepository.checkActiveScopeFence(),
          isFalse,
        );
        expect(prefs.getString('$archivePrefix$b'), isNull);
        expect(
          prefs.getString('journal_account_unverified_history_$b'),
          contains('b-5th'),
        );
      },
    );

    test(
      'R1-09 (P1-09): Stage I abort and Stage II CAS rejection never trigger phantom unhide when peer removes cloud pin',
      () async {
        final settings = SettingsServer();
        final w1 = core.sample('w1_r109');
        final w1PinKey = AssignmentPersonalStateCoordinator.pinKeyOf(w1);

        final baseStore = await openStore(settings: settings);
        final baseRepo =
            baseStore.accountSessionRepository as LocalAssignmentRepository;
        await baseRepo.mergeAndSave([w1]);
        await baseStore.syncController.reloadJournal();
        expect(await baseStore.home.togglePin(w1), isTrue);
        await baseStore.cloudSync.enableCloudSyncWithNewKey();
        expect(
          (await baseStore.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );
        final code = (await baseStore.cloudSync.exportCloudSyncRecoveryCode())!;
        final keyMat = await _keys(code);

        // T1 has w1 hidden & unpinned while cloud v1 still pins w1.
        await baseRepo.updateCompletionMany([w1.id], true);
        final prefs = await SharedPreferences.getInstance();
        final t1Values = <String, Object?>{
          'chaoxing_journal_v2': prefs.getString('chaoxing_journal_v2'),
          _prefsMeta: prefs.getString(_prefsMeta),
          _settingsMeta: prefs.getString(_settingsMeta),
          _pinV2: const PinnedAssignments.empty().encode(),
          _pinV1: const <String>[],
        };
        await prefs.setString(
          '$archivePrefix$a',
          jsonEncode({'owner': a, 'trustedProvenance': 1, 'values': t1Values}),
        );
        await prefs.setString('$archivePrefix$b', arc(b, book('only-B')));
        await prefs.setString('notebook_v1', book('polluted-r109'));
        await prefs.setString(_checkpoint, '{damaged-r109');

        // Case 9a: Crash right after Stage I before Stage II commit succeeds.
        final abortRepo = _FailAfterStageIRepo()..throwOnCommit = true;
        final aborted = await openStore(
          settings: settings,
          repository: abortRepo,
        );
        expect(
          await aborted.session.clearCloudCheckpointRecoveryBackup(
            aborted.session.accountEpoch,
            aborted.session.cloudCheckpointRecoveryFingerprint!,
          ),
          isTrue,
        );
        await aborted.cloudSync.syncManualEntriesNow();
        expect(abortRepo.commitAttempts, 1);

        // Cold restart MUST NOT unhide w1 because Stage II never committed!
        final cold = await openStore(settings: settings);
        expect(
          cold.syncController.hiddenAssignments.map((item) => item.id),
          contains(w1.id),
        );

        // Case 9b: Now peer removes w1 from cloud (v2 empty), and Stage II CAS rejects once then retries.
        final casRepo = _FailAfterStageIRepo()
          ..returnFalseOnce = true
          ..onRejectedOnce = () async {
            await settings.seedPins(
              keyMat,
              const PinnedAssignments.empty(),
              version: 2,
            );
          };
        final casStore = await openStore(
          settings: settings,
          repository: casRepo,
        );
        expect(
          (await casStore.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );
        expect(casRepo.commitAttempts, greaterThanOrEqualTo(2));
        expect(casStore.home.pinnedAssignments.keys, isNot(contains(w1PinKey)));
        expect(
          casStore.syncController.hiddenAssignments.map((item) => item.id),
          contains(w1.id),
        );
      },
    );

    test(
      'R1-10 (P1-10): Stage 8 background settings read failure skips native controls during restore; critical read failure skips post-login network sync',
      () async {
        // Case 10a: ONLY Stage 8 fails while Stage 18 (loadJournal) succeeds.
        final native = _TrackingNative();
        final stage8FailRepo = _FailStage8Repo(native);
        final store = await openStore(
          native: native,
          repository: stage8FailRepo,
        );
        expect(store.session.isAuthenticated, isTrue);
        expect(stage8FailRepo.stage8Failed, isTrue);
        expect(native.updateSettingsCalls, 0);
        expect(native.reconcileDaytimeCalls, 0);

        // Case 10b: Critical read stage fails during unfenced manual login -> zero post-login sync!
        final client = _CountingClient();
        final critRepo = _FailCriticalReadRepo();
        final loginStore = await openStore(
          client: client,
          repository: critRepo,
        );
        critRepo.failLoadNotebook = true;
        client.fetchCalls = 0;
        await login(loginStore, 'A');
        await Future<void>.delayed(Duration.zero);
        await loginStore.operationQueue.enqueue(() async {});
        expect(critRepo.notebookFailed, isTrue);
        expect(client.fetchCalls, 0);
      },
    );

    test(
      'R1-11 (P1-11): repeated restoreSession when readChaoxingAccount throws invalidates previous auth, bumps epoch, and makes zero repo/native calls',
      () async {
        final native = _TrackingNative();
        final session = _FailReadSession()..account = 'A';
        final repo = _CountingActivateRepo(native);
        final store = JournalTestHarness.createControllers(
          repository: repo,
          sessionStore: session,
          notificationService: notifications,
          widgetSnapshotService: core.WidgetService(),
          manualAttachmentService: attachments,
          chaoxingClient: core.Client(),
          cloudSyncTransport: server,
          clock: () => _now,
          nativeReminderDeliveryEnabled: true,
          backgroundReminderGateway: native,
        );
        addTearDown(store.dispose);
        await store.restoreSession();
        expect(store.session.isAuthenticated, isTrue);
        expect(store.session.account, 'A');
        final epochBefore = store.session.accountEpoch;

        repo.activateCalls = 0;
        native.ensureActiveCalls = 0;
        native.updateSettingsCalls = 0;
        session.failNextRead = true;

        await store.restoreSession();
        expect(store.session.isAuthenticated, isFalse);
        expect(store.session.account, isNull);
        expect(store.session.accountEpoch, greaterThan(epochBefore));
        expect(repo.activateCalls, 0);
        expect(native.ensureActiveCalls, 0);
        expect(native.updateSettingsCalls, 0);
      },
    );

    test(
      'R1-12 (P1-12): dismissUnverifiedRecoveryCopy preserves journalRestoreFailed and read warnings when post-unfreeze journal reload fails',
      () async {
        final repo = _CountingActivateRepo();
        final store = await openStore(repository: repo);
        final prefs = await SharedPreferences.getInstance();
        String slot(String id) => jsonEncode({
          'owner': a,
          'values': {'notebook_v1': book(id)},
        });
        await prefs.setString('$archivePrefix$a', arc(a, book('only-A')));
        await prefs.setString('$unverifiedPrefix$a', slot('s0'));
        await prefs.setString(
          'journal_account_unverified_history_$a',
          jsonEncode([slot('s1'), slot('s2'), slot('s3')]),
        );
        await prefs.setString('notebook_v1', book('s4-fifth'));
        await prefs.setString(_checkpoint, '{damaged-r112');

        await store.restoreSession();
        expect(
          await store.accountSessionRepository.checkActiveScopeFence(),
          isTrue,
        );

        final bundle = (await store.session.readCheckpointRecoveryCopies())!;
        repo.failNextLoadAssignments = true;
        final dismissed = await store.session.dismissUnverifiedRecoveryCopy(
          expectedEpoch: store.session.accountEpoch,
          bundleFingerprint: bundle.fingerprint,
          slot: 0,
        );
        expect(dismissed, isTrue);
        expect(
          await store.accountSessionRepository.checkActiveScopeFence(),
          isFalse,
        );
        expect(store.sessionController.journalRestoreFailed, isTrue);
        expect(
          store.sessionController.recoveryWarnings,
          anyElement(contains('作业记录恢复未完成')),
        );
        expect(
          store.sessionController.recoveryWarnings,
          isNot(contains('账号本机记录待恢复或已冻结，请先核对恢复副本后再重试')),
        );
      },
    );

    test(
      'R2-05 (P0-05): T1 coursework both pinned and hidden is protected from pre-reconcile auto-prune while post-recovery new user hide still prunes and revokes',
      () async {
        final settings = SettingsServer();
        final w1 = core.sample('w1_r205');
        final w2 = core.sample('w2_r205');
        final w1PinKey = AssignmentPersonalStateCoordinator.pinKeyOf(w1);
        final w2PinKey = AssignmentPersonalStateCoordinator.pinKeyOf(w2);

        final baseStore = await openStore(settings: settings);
        final baseRepo =
            baseStore.accountSessionRepository as LocalAssignmentRepository;
        await baseRepo.mergeAndSave([w1, w2]);
        await baseStore.syncController.reloadJournal();
        expect(await baseStore.home.togglePin(w1), isTrue);
        expect(await baseStore.home.togglePin(w2), isTrue);
        await baseStore.cloudSync.enableCloudSyncWithNewKey();
        expect(
          (await baseStore.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );

        // In T1, w1 is BOTH pinned AND hidden, while w2 is pinned and NOT hidden.
        await baseRepo.updateCompletionMany([w1.id], true);
        final prefs = await SharedPreferences.getInstance();
        final t1Values = <String, Object?>{
          'chaoxing_journal_v2': prefs.getString('chaoxing_journal_v2'),
          _prefsMeta: prefs.getString(_prefsMeta),
          _settingsMeta: prefs.getString(_settingsMeta),
          _pinV2: PinnedAssignments(keys: [w1PinKey, w2PinKey]).encode(),
          _pinV1: <String>[w1PinKey, w2PinKey]..sort(),
        };
        await prefs.setString(
          '$archivePrefix$a',
          jsonEncode({'owner': a, 'trustedProvenance': 1, 'values': t1Values}),
        );
        await prefs.setString('$archivePrefix$b', arc(b, book('only-B')));
        await prefs.setString('notebook_v1', book('polluted-r205'));
        await prefs.setString(_checkpoint, '{damaged-r205');

        // Recover T1 and clear ack WITHOUT running settings sync yet.
        final recovered = await openStore(settings: settings);
        expect(
          await recovered.session.clearCloudCheckpointRecoveryBackup(
            recovered.session.accountEpoch,
            recovered.session.cloudCheckpointRecoveryFingerprint!,
          ),
          isTrue,
        );

        // Cold restart BEFORE first settings sync -> w1 (T1 hidden+pinned) MUST NOT be auto-pruned!
        final restarted = await openStore(settings: settings);
        expect(
          restarted.home.pinnedAssignments.keys,
          containsAll([w1PinKey, w2PinKey]),
        );

        // First settings sync -> zero revocation batch pushed to cloud, and w1 is unhidden!
        final batchesBefore = settings.batches.length;
        expect(
          (await restarted.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );
        expect(settings.batches.length, batchesBefore);
        expect(
          restarted.home.pinnedAssignments.keys,
          containsAll([w1PinKey, w2PinKey]),
        );
        expect(
          restarted.syncController.hiddenAssignments.map((item) => item.id),
          isNot(contains(w1.id)),
        );

        // Counter-example: user manually hides w2 AFTER recovery (w2 was NOT hidden in T1) -> pruned & revoked!
        await prefs.setString(
          '$archivePrefix$a',
          jsonEncode({'owner': a, 'trustedProvenance': 1, 'values': t1Values}),
        );
        await prefs.setString('notebook_v1', book('polluted-r205-b'));
        await prefs.setString(_checkpoint, '{damaged-r205-b');
        final rec2 = await openStore(settings: settings);
        expect(
          await rec2.session.clearCloudCheckpointRecoveryBackup(
            rec2.session.accountEpoch,
            rec2.session.cloudCheckpointRecoveryFingerprint!,
          ),
          isTrue,
        );
        await (rec2.accountSessionRepository as LocalAssignmentRepository)
            .updateCompletionMany([w2.id], true);
        await rec2.syncController.reloadJournal();
        expect(rec2.home.pinnedAssignments.keys, contains(w1PinKey));
        expect(rec2.home.pinnedAssignments.keys, isNot(contains(w2PinKey)));
        final batchesBeforeHide = settings.batches.length;
        expect(
          (await rec2.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );
        expect(settings.batches.length, greaterThan(batchesBeforeHide));
        expect(rec2.home.pinnedAssignments.keys, contains(w1PinKey));
        expect(rec2.home.pinnedAssignments.keys, isNot(contains(w2PinKey)));
      },
    );

    test(
      'R2-08-e2e (P1-08): crash after saving B credentials while owner=A and blockedSlotOwner=B fences A scope on B cold-start and shows B recovery controls',
      () async {
        final prefs = await SharedPreferences.getInstance();
        String unverifiedB(String id) => jsonEncode({
          'owner': b,
          'values': {'notebook_v1': book(id)},
        });
        await prefs.setString(ownerKey, a);
        await prefs.setString('notebook_v1', book('clean-A'));
        await prefs.setString('$archivePrefix$a', arc(a, book('clean-A')));
        await prefs.setString('$archivePrefix$b', unverifiedB('b-5th'));
        await prefs.setString('$unverifiedPrefix$b', unverifiedB('b0'));
        await prefs.setString(
          'journal_account_unverified_history_$b',
          jsonEncode([unverifiedB('b1'), unverifiedB('b2'), unverifiedB('b3')]),
        );
        await prefs.setString(
          'journal_account_switch_recovery_state_v1',
          jsonEncode({
            'version': 1,
            'nextGen': 0,
            'activeScopeProvenanceOwner': a,
            'blockedSlotOwner': b,
            'pendingOwner': null,
            'pendingGen': null,
            'settledOwner': null,
            'settledGen': null,
            'settledLegacyMarkerOwner': null,
            'rawBackupPendingOwners': const <String>[],
            'accounts': const <String, Object?>{},
          }),
        );

        final sessionB = core.Session()..account = 'B';
        final native = _TrackingNative();
        final repoB = LocalAssignmentRepository(
          backgroundReminderGateway: native,
        );
        final storeB = JournalTestHarness.createControllers(
          repository: repoB,
          sessionStore: sessionB,
          notificationService: notifications,
          widgetSnapshotService: core.WidgetService(),
          manualAttachmentService: attachments,
          chaoxingClient: core.Client(),
          cloudSyncTransport: server,
          clock: () => _now,
          nativeReminderDeliveryEnabled: true,
          backgroundReminderGateway: native,
        );
        addTearDown(storeB.dispose);

        await storeB.restoreSession();
        expect(storeB.session.isAuthenticated, isTrue);
        expect(storeB.session.account, 'B');
        expect(
          await storeB.accountSessionRepository.checkActiveScopeFence(),
          isTrue,
        );
        await expectLater(repoB.loadNotebook(), throwsStateError);
        expect(storeB.session.hasUnverifiedCheckpointCopy, isTrue);
        expect(storeB.session.hasCloudCheckpointRecoveryBackup, isTrue);

        final bundleB = (await storeB.session.readCheckpointRecoveryCopies())!;
        expect(
          await storeB.session.dismissUnverifiedRecoveryCopy(
            expectedEpoch: storeB.session.accountEpoch,
            bundleFingerprint: bundleB.fingerprint,
            slot: 0,
          ),
          isTrue,
        );
        expect(
          await storeB.accountSessionRepository.checkActiveScopeFence(),
          isFalse,
        );
        expect(prefs.getString('$archivePrefix$b'), isNull);
        expect(
          prefs.getString('journal_account_unverified_history_$b'),
          contains('b-5th'),
        );
      },
    );

    test(
      'R2-09 (P1-09): crash between Stage II _switchKey deletion and promoteStagedPinReconcile auto-promotes committed settings digest on offline cold-start',
      () async {
        final settings = SettingsServer();
        final w1 = core.sample('w1_r209');
        final w1PinKey = AssignmentPersonalStateCoordinator.pinKeyOf(w1);

        final baseStore = await openStore(settings: settings);
        final baseRepo =
            baseStore.accountSessionRepository as LocalAssignmentRepository;
        await baseRepo.mergeAndSave([w1]);
        await baseStore.syncController.reloadJournal();
        expect(await baseStore.home.togglePin(w1), isTrue);
        await baseStore.cloudSync.enableCloudSyncWithNewKey();
        expect(
          (await baseStore.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );

        await baseRepo.updateCompletionMany([w1.id], true);
        final prefs = await SharedPreferences.getInstance();
        final t1Values = <String, Object?>{
          'chaoxing_journal_v2': prefs.getString('chaoxing_journal_v2'),
          _prefsMeta: prefs.getString(_prefsMeta),
          _settingsMeta: prefs.getString(_settingsMeta),
          _pinV2: const PinnedAssignments.empty().encode(),
          _pinV1: const <String>[],
        };
        await prefs.setString(
          '$archivePrefix$a',
          jsonEncode({'owner': a, 'trustedProvenance': 1, 'values': t1Values}),
        );
        await prefs.setString('$archivePrefix$b', arc(b, book('only-B')));
        await prefs.setString('notebook_v1', book('polluted-r209'));
        await prefs.setString(_checkpoint, '{damaged-r209');

        final crashAfterStageIIRepo = _FailAfterStageIRepo()
          ..crashAfterCheckpointBeforePromote = true;
        final interrupted = await openStore(
          settings: settings,
          repository: crashAfterStageIIRepo,
        );
        expect(
          await interrupted.session.clearCloudCheckpointRecoveryBackup(
            interrupted.session.accountEpoch,
            interrupted.session.cloudCheckpointRecoveryFingerprint!,
          ),
          isTrue,
        );
        await interrupted.cloudSync.syncManualEntriesNow();
        expect(crashAfterStageIIRepo.commitAttempts, 1);
        expect(prefs.containsKey(_checkpoint), isFalse);

        // Offline cold-start MUST recognize the committed Stage II settings snapshot on disk, promote staged {w1}, and unhide w1!
        final offlineCold = await openStore(settings: settings);
        expect(
          offlineCold.syncController.hiddenAssignments.map((item) => item.id),
          isNot(contains(w1.id)),
        );
        expect(offlineCold.home.pinnedAssignments.keys, contains(w1PinKey));

        // Subsequent sync sends ZERO revocation batch to cloud!
        final batchesBefore = settings.batches.length;
        expect(
          (await offlineCold.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );
        expect(settings.batches.length, batchesBefore);
        expect(offlineCold.home.pinnedAssignments.keys, contains(w1PinKey));
      },
    );

    test(
      'R2-10 (P1-10): Stage 7 reminderSettingsRead failure skips reconcileBackgroundControls on both cold-start and manual login, and healthy restore calls updateSettings once',
      () async {
        final nativeCold = _TrackingNative();
        final stage7RepoCold = _FailStage7Repo(nativeCold);
        final coldStore = await openStore(
          native: nativeCold,
          repository: stage7RepoCold,
        );
        expect(coldStore.session.isAuthenticated, isTrue);
        expect(stage7RepoCold.stage7Failed, isTrue);
        expect(nativeCold.updateSettingsCalls, 0);
        expect(nativeCold.reconcileDaytimeCalls, 0);

        // Manual relogin when Stage 7 fails -> zero native control overwrite!
        nativeCold.updateSettingsCalls = 0;
        nativeCold.reconcileDaytimeCalls = 0;
        stage7RepoCold.stage7Failed = false;
        await login(coldStore, 'A');
        await Future<void>.delayed(Duration.zero);
        await coldStore.operationQueue.enqueue(() async {});
        expect(stage7RepoCold.stage7Failed, isTrue);
        expect(nativeCold.updateSettingsCalls, 0);
        expect(nativeCold.reconcileDaytimeCalls, 0);

        // Healthy restore -> calls native updateSettings exactly ONCE (no duplicate tail call).
        final nativeHealthy = _TrackingNative();
        final healthyRepo = LocalAssignmentRepository(
          backgroundReminderGateway: nativeHealthy,
        );
        await openStore(native: nativeHealthy, repository: healthyRepo);
        expect(nativeHealthy.updateSettingsCalls, 1);
      },
    );

    test(
      'R2-12 (P1-12): recoverable damaged chaoxing_journal_v2 after single-slot dismiss sets journalRestoreFailed and skips empty widget refresh',
      () async {
        final widget = _TrackingWidgetService();
        final store = JournalTestHarness.createControllers(
          repository: LocalAssignmentRepository(),
          sessionStore: core.Session(),
          notificationService: notifications,
          widgetSnapshotService: widget,
          manualAttachmentService: attachments,
          chaoxingClient: core.Client(),
          cloudSyncTransport: server,
          clock: () => _now,
        );
        addTearDown(store.dispose);

        final prefs = await SharedPreferences.getInstance();
        String slot(String id) => jsonEncode({
          'owner': a,
          'values': {'notebook_v1': book(id)},
        });
        await prefs.setString(
          '$archivePrefix$a',
          jsonEncode({
            'owner': a,
            'trustedProvenance': 1,
            'values': {
              'notebook_v1': book('only-A'),
              'chaoxing_journal_v2': '{recoverable-damaged-journal',
            },
          }),
        );
        await prefs.setString('$unverifiedPrefix$a', slot('s0'));
        await prefs.setString(
          'journal_account_unverified_history_$a',
          jsonEncode([slot('s1'), slot('s2'), slot('s3')]),
        );
        await prefs.setString('notebook_v1', book('s4-fifth'));
        await prefs.setString(_checkpoint, '{damaged-r212');

        await store.restoreSession();
        expect(
          await store.accountSessionRepository.checkActiveScopeFence(),
          isTrue,
        );
        widget.totalSaveCalls = 0;

        final bundle = (await store.session.readCheckpointRecoveryCopies())!;
        final dismissed = await store.session.dismissUnverifiedRecoveryCopy(
          expectedEpoch: store.session.accountEpoch,
          bundleFingerprint: bundle.fingerprint,
          slot: 0,
        );
        expect(dismissed, isTrue);
        expect(
          await store.accountSessionRepository.checkActiveScopeFence(),
          isFalse,
        );
        expect(store.sessionController.journalRestoreFailed, isTrue);
        expect(store.accountSessionRepository.recoveryWarning, isNotNull);
        expect(widget.totalSaveCalls, 0);
      },
    );

    for (final physicalArchive in <Object>['{damaged-current', 17]) {
      test(
        'R3c-03 logout protects both copies and isolates the signed-out session (${physicalArchive.runtimeType})',
        () async {
          final originalRepo = LocalAssignmentRepository();
          final session = _OnLogoutSession(
            () => expect(
              originalRepo.hasActiveScopeFence,
              isTrue,
              reason:
                  'the scope must already be fenced when credentials are revoked',
            ),
          );
          final store = await openStore(
            repository: originalRepo,
            sessionStore: session,
          );
          final prefs = await SharedPreferences.getInstance();
          final archive = '$archivePrefix$a';
          final notebook = book('retained-A');
          const offsets = ['45', '15'];
          await prefs.setString('notebook_v1', notebook);
          await prefs.setStringList('reminder_offsets_minutes', offsets);
          if (physicalArchive is int) {
            await prefs.setInt(archive, physicalArchive);
          } else {
            await prefs.setString(archive, physicalArchive as String);
          }

          await store.sessionController.logout();
          expect(store.session.isAuthenticated, isFalse);
          expect(
            await store.sessionController.sessionStore.readChaoxingAccount(),
            isNull,
          );
          final cold = await openStore();
          expect(cold.session.isAuthenticated, isFalse);
          expect(cold.notebook.notebook.entries, isEmpty);
          final repo =
              cold.accountSessionRepository as LocalAssignmentRepository;
          expect(await repo.checkActiveScopeFence(), isTrue);
          await expectLater(repo.loadNotebook(), throwsStateError);
          await expectLater(repo.loadPersonalWorkspace(), throwsStateError);
          expect(prefs.get(archive), physicalArchive);

          if (physicalArchive is String) {
            await login(cold, 'A');
            expect((await repo.loadNotebook()).entries.single.id, 'retained-A');
            await save(cold, [_entry('edited-A')]);
          }
          await login(cold, 'B');
          expect(cold.session.account, 'B');
          expect(cold.notebook.notebook.entries, isEmpty);
          await login(cold, 'A');
          expect(cold.session.account, 'A');
          expect(
            (await repo.loadNotebook()).entries.single.id,
            physicalArchive is String ? 'edited-A' : 'retained-A',
          );
          expect(prefs.getStringList('reminder_offsets_minutes'), offsets);
          expect(prefs.get(archive), physicalArchive);
          if (physicalArchive is int) {
            // A second physical corruption must not consume either original.
            final retainedKey = '${archivePrefix}retained_$a';
            await prefs.setBool(retainedKey, false);
            await cold.sessionController.logout();
            expect(cold.session.isAuthenticated, isFalse);
            expect(prefs.get(archive), physicalArchive);
            expect(prefs.get(retainedKey), isFalse);
            expect(await repo.checkActiveScopeFence(), isTrue);
            expect(prefs.getString('notebook_v1'), contains('retained-A'));
          }
        },
      );
    }

    test(
      'R3-P0-1 (P0-01): manual switch failure on cleanSanitizeSwitch checkpoint delete aligns session and disk scope without cross-account leakage',
      () async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(ownerKey, a);
        await prefs.setString('notebook_v1', book('only-A'));
        await prefs.setString('$archivePrefix$a', arc(a, book('only-A')));
        await prefs.setString(
          '$archivePrefix$b',
          jsonEncode(<String, Object?>{
            'owner': b,
            'trustedProvenance': 1,
            'values': <String, Object?>{'notebook_v1': book('only-B')},
          }),
        );
        await prefs.setString(
          'journal_account_switch_recovery_state_v1',
          jsonEncode(<String, Object?>{
            'version': 1,
            'nextGen': 7,
            'activeScopeProvenanceOwner': a,
            'pendingOwner': null,
            'pendingGen': null,
            'settledOwner': null,
            'settledGen': null,
            'settledLegacyMarkerOwner': null,
            'rawBackupPendingOwners': const <String>[],
            'accounts': <String, Object?>{
              b: <String, Object?>{
                'requiresRecoveryAck': false,
                'pendingSanitizeGen': 7,
              },
            },
          }),
        );
        final original = SharedPreferencesStorePlatform.instance;
        addTearDown(() => SharedPreferencesStorePlatform.instance = original);
        final backend = _PhysicalDeleteNegReceiptStore(await original.getAll());
        SharedPreferencesStorePlatform.instance = backend;

        final store = await openStore(native: _SwitchingNative());
        expect(store.session.isAuthenticated, isTrue);
        expect(store.session.account, 'A');

        backend.armDeleteNegReceiptOnce = true;
        await login(store, 'B');
        expect(store.sessionController.error, isNotNull);

        // Session returned to A -> disk active scope MUST also be A (never B)!
        expect(store.session.isAuthenticated, isTrue);
        expect(store.session.account, 'A');
        final activeBook =
            await (store.accountSessionRepository as LocalAssignmentRepository)
                .loadNotebook();
        expect(activeBook.entries.map((e) => e.id), <String>['only-A']);
        final disk = await backend.getAll();
        expect(disk['flutter.$ownerKey'], a);
      },
    );

    test(
      'R3c-09 observation-only Stage II survives ordinary sync and explicit unpin',
      () async {
        final settings = SettingsServer();
        final w1 = core.sample('r3c-09');
        final pinKey = AssignmentPersonalStateCoordinator.pinKeyOf(w1);
        final base = await openStore(settings: settings);
        final repo = base.accountSessionRepository as LocalAssignmentRepository;
        await repo.mergeAndSave([w1]);
        await base.syncController.reloadJournal();
        expect(await base.home.togglePin(w1), isTrue);
        await base.cloudSync.enableCloudSyncWithNewKey();
        expect(
          (await base.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );

        final prefs = await SharedPreferences.getInstance();
        final t1 = <String, Object?>{
          'chaoxing_journal_v2': prefs.getString('chaoxing_journal_v2'),
          _prefsMeta: prefs.getString(_prefsMeta),
          _settingsMeta: prefs.getString(_settingsMeta),
          _pinV2: const PinnedAssignments.empty().encode(),
          _pinV1: <String>[],
        };
        await prefs.setString(
          '$archivePrefix$a',
          jsonEncode({'owner': a, 'trustedProvenance': 1, 'values': t1}),
        );
        await prefs.setString('$archivePrefix$b', arc(b, book('only-B')));
        await prefs.setString(_checkpoint, '{damaged-r3c09');
        final interruptedRepo = _FailAfterStageIRepo()
          ..crashAfterCheckpointBeforePromote = true;
        final interrupted = await openStore(
          settings: settings,
          repository: interruptedRepo,
        );
        expect(
          await interrupted.session.clearCloudCheckpointRecoveryBackup(
            interrupted.session.accountEpoch,
            interrupted.session.cloudCheckpointRecoveryFingerprint!,
          ),
          isTrue,
        );
        await interrupted.cloudSync.syncManualEntriesNow();
        expect(interruptedRepo.commitAttempts, 1);

        final cold = await openStore(settings: settings);
        final recovered = cold.accountSessionRepository;
        Future<void> expectObservedIntent() async {
          expect(
            await recovered.readPendingSettingsRollbackBaseline('A'),
            isNull,
          );
          final intent = await recovered.readPendingPinReconcileIntent('A');
          expect(intent!.unhidePinKeys, isEmpty);
          expect(intent.awaitingObservationPinKeys, contains(pinKey));
        }

        await expectObservedIntent();
        expect(
          (await cold.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );
        await expectObservedIntent();
        expect(await cold.home.togglePin(w1), isTrue);
        expect(cold.home.pinnedAssignments.keys, isNot(contains(pinKey)));
        expect(
          (await cold.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );
        expect(cold.home.pinnedAssignments.keys, isNot(contains(pinKey)));
        expect(
          await recovered.readPendingSettingsRollbackBaseline('A'),
          isNull,
        );
      },
    );

    test(
      'R3-P1-3 (P1-09): identical-value Stage II commit crash before promote still auto-promotes staged unhide on offline cold-start',
      () async {
        final settings = SettingsServer();
        final w1 = core.sample('r3_p1_3_w1');
        final w1PinKey = AssignmentPersonalStateCoordinator.pinKeyOf(w1);

        final baseStore = await openStore(settings: settings);
        final baseRepo =
            baseStore.accountSessionRepository as LocalAssignmentRepository;
        await baseRepo.mergeAndSave([w1]);
        await baseStore.syncController.reloadJournal();
        expect(await baseStore.home.togglePin(w1), isTrue);
        await baseStore.cloudSync.enableCloudSyncWithNewKey();
        expect(
          (await baseStore.cloudSync.syncManualEntriesNow()).status,
          CloudSyncStatus.synced,
        );

        await baseRepo.updateCompletionMany([w1.id], true);
        final prefs = await SharedPreferences.getInstance();
        // Keep pins, courses, and settingsMeta identical to cloud (only w1 is hidden in T1).
        final t1Values = <String, Object?>{
          'chaoxing_journal_v2': prefs.getString('chaoxing_journal_v2'),
          _prefsMeta: prefs.getString(_prefsMeta),
          _settingsMeta: prefs.getString(_settingsMeta),
          'course_term_preferences_v1': prefs.getString(
            'course_term_preferences_v1',
          ),
          _pinV2: prefs.getString(_pinV2),
          _pinV1: prefs.getStringList(_pinV1),
        };
        await prefs.setString(
          '$archivePrefix$a',
          jsonEncode({'owner': a, 'trustedProvenance': 1, 'values': t1Values}),
        );
        await prefs.setString('$archivePrefix$b', arc(b, book('only-B')));
        await prefs.setString('notebook_v1', book('polluted-r3p13'));
        await prefs.setString(_checkpoint, '{damaged-r3p13');

        final crashAfterStageIIRepo = _FailAfterStageIRepo()
          ..crashAfterCheckpointBeforePromote = true;
        final interrupted = await openStore(
          settings: settings,
          repository: crashAfterStageIIRepo,
        );
        expect(
          await interrupted.session.clearCloudCheckpointRecoveryBackup(
            interrupted.session.accountEpoch,
            interrupted.session.cloudCheckpointRecoveryFingerprint!,
          ),
          isTrue,
        );
        await interrupted.cloudSync.syncManualEntriesNow();
        expect(crashAfterStageIIRepo.commitAttempts, 1);
        expect(prefs.containsKey(_checkpoint), isFalse);

        final offlineCold = await openStore(settings: settings);
        expect(
          offlineCold.syncController.hiddenAssignments.map((item) => item.id),
          isNot(contains(w1.id)),
        );
        expect(offlineCold.home.pinnedAssignments.keys, contains(w1PinKey));
      },
    );

    for (final failedStage in [7, 8]) {
      test(
        'R3c-10 Stage $failedStage preserves the scheduled 02:00 entry through recovery, fetch and retry',
        () async {
          final batches = _NightReminderNotifications();
          notifications = batches;
          final prefs = await SharedPreferences.getInstance();
          final entry = _entry(
            'night-entry',
          ).copyWith(at: DateTime(2026, 12, 3, 2), remind: true);
          final healthy = await openStore();
          await prefs.setBool(
            LocalAssignmentRepository.allowUrgentNightBreakthroughKey,
            true,
          );
          await healthy.restoreSession();
          await save(healthy, [entry]);
          final writes = batches.manualWrites;
          final at = entry.at!.subtract(const Duration(minutes: 30));
          expect(batches.plannedAt, at);

          final native = _TrackingNative();
          final stage7 = _FailStage7Repo(native);
          final stage8 = _FailStage8Repo(native);
          final item = core.sample('after-stage-$failedStage');
          final client = _ProgrammableClient()..nextItems = [item];
          final recovering = await openStore(
            native: native,
            repository: failedStage == 7 ? stage7 : stage8,
            client: client,
          );
          expect(
            failedStage == 7 ? stage7.stage7Failed : stage8.stage8Failed,
            isTrue,
          );
          expect(
            batches.manualWrites,
            writes,
            reason: 'immediate restore must retain the scheduled batch',
          );
          await login(recovering, 'A');
          await recovering.sync.syncAssignments();
          await recovering.operationQueue.enqueue(() async {});
          expect(
            recovering.syncController.assignments.map((a) => a.id),
            contains(item.id),
          );
          expect(batches.manualWrites, writes);
          expect(batches.plannedAt, at);
          expect(batches.allowUrgentNightBreakthrough, isTrue);

          // Account activation now permits only device-global restoration.
          await prefs.setString('$archivePrefix$a', '{damaged');
          await recovering.restoreSession();
          expect(recovering.session.isAuthenticated, isTrue);
          await recovering.reminderController.retryReminderRecovery();
          expect(batches.manualWrites, writes);
          expect(batches.plannedAt, at);
          expect(native.updateSettingsCalls, 0);

          await prefs.remove('$archivePrefix$a');
          stage7.failReads = false;
          stage8.failReads = false;
          await recovering.restoreSession();
          expect(batches.manualWrites, greaterThan(writes));
          expect(batches.plannedAt, at);
          expect(native.updateSettingsCalls, greaterThan(0));
          final restoredWrites = batches.manualWrites;
          await recovering.reminderController.retryReminderRecovery();
          expect(batches.manualWrites, restoredWrites + 1);
          expect(batches.plannedAt, at);
        },
      );
    }

    test(
      'R3-P1-4 (P1-10): Stage 7 reminderSettingsRead failure followed by successful post-login assignment fetch never pushes default reminder settings to native',
      () async {
        final native = _TrackingNative();
        final repo = _FailStage7Repo(native);
        final fetched = core.sample('fetched_after_stage7');
        final client = _ProgrammableClient()..nextItems = [fetched];
        final store = await openStore(
          native: native,
          repository: repo,
          client: client,
        );
        expect(store.session.isAuthenticated, isTrue);
        expect(repo.stage7Failed, isTrue);
        expect(native.updateSettingsCalls, 0);
        expect(native.reconcileDaytimeCalls, 0);

        // Relogin with Stage 7 still failing, then complete real assignment fetch & save.
        repo.stage7Failed = false;
        await login(store, 'A');
        await store.sync.syncAssignments();
        await store.operationQueue.enqueue(() async {});

        expect(repo.stage7Failed, isTrue);
        expect(store.syncController.error, isNull);
        expect(
          store.syncController.assignments.map((item) => item.id),
          contains(fetched.id),
        );
        expect(native.updateSettingsCalls, 0);
        expect(native.reconcileDaytimeCalls, 0);
        expect(native.applyPlanCalls, 0);
      },
    );
  });
}

/// Fires once the settings checkpoint is removed, i.e. right after the
/// settings commit is durable but before the store publishes it in memory.
class _CloudPublicationFailureRepository extends LocalAssignmentRepository {
  Future<void> Function()? afterSettingsProgress;

  @override
  Future<CloudSettingsLocalSnapshot> saveCloudSettingsProgress(
    String account,
    CloudSettingsLocalSnapshot expected,
    String metadata, {
    required Future<bool> Function() canCommit,
  }) async {
    final next = await super.saveCloudSettingsProgress(
      account,
      expected,
      metadata,
      canCommit: canCommit,
    );
    final after = afterSettingsProgress;
    afterSettingsProgress = null;
    await after?.call();
    return next;
  }

  bool rejectPublication = false;
  bool rejectPersonalRead = false;
  void Function()? afterBackupCommit;

  @override
  Future<PersonalWorkspace> loadPersonalWorkspace() async {
    if (rejectPersonalRead) throw StateError('fixture personal read failed');
    return super.loadPersonalWorkspace();
  }

  @override
  Future<bool> restoreBackupSnapshot(
    BackupSnapshot snapshot,
    String account, {
    Future<Set<String>?> Function(Object?)? syncedCourseworkKeys,
    Future<bool> Function()? canCommit,
  }) async {
    final saved = await super.restoreBackupSnapshot(
      snapshot,
      account,
      syncedCourseworkKeys: syncedCourseworkKeys,
      canCommit: canCommit,
    );
    if (saved) afterBackupCommit?.call();
    return saved;
  }

  int publicationAttempts = 0;
  Future<void> Function()? beforePublication;

  @override
  Future<
    ({
      CloudSyncLocalSnapshot cloud,
      PinnedAssignments pins,
      CourseTermPreferences courses,
      LocalCourseworkState coursework,
    })
  >
  loadCloudPublication(
    String account, {
    required Future<bool> Function() canCommit,
  }) async {
    publicationAttempts++;
    final hold = beforePublication;
    beforePublication = null;
    await hold?.call();
    if (rejectPublication) {
      throw const LocalStorageWriteException('read failed');
    }
    return super.loadCloudPublication(account, canCommit: canCommit);
  }
}

class _CommitTailPrefs extends InMemorySharedPreferencesStore {
  _CommitTailPrefs(super.data) : super.withData();
  void Function()? onSettingsCheckpointCleared;
  void Function()? onNotebookCheckpointCleared;
  bool _settingsCheckpointOpen = false;
  bool _notebookCheckpointOpen = false;

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key == 'flutter.$_checkpoint' &&
        value is String &&
        value.contains('"notebookTransaction":true')) {
      _settingsCheckpointOpen = value.contains('"settingsTransaction":true');
      _notebookCheckpointOpen = !_settingsCheckpointOpen;
    }
    return super.setValue(type, key, value);
  }

  @override
  Future<bool> remove(String key) async {
    final removed = await super.remove(key);
    if (key == 'flutter.$_checkpoint' && _settingsCheckpointOpen) {
      _settingsCheckpointOpen = false;
      onSettingsCheckpointCleared?.call();
    } else if (key == 'flutter.$_checkpoint' && _notebookCheckpointOpen) {
      _notebookCheckpointOpen = false;
      onNotebookCheckpointCleared?.call();
    }
    return removed;
  }
}

/// Invalidates the session as the client reads the already returned ACKs.
class _SettingsReceipt extends CloudSyncPushResult {
  _SettingsReceipt(CloudSyncPushResult result, this.onRead)
    : super(applied: result.applied, conflicts: result.conflicts);

  final void Function() onRead;

  @override
  List<CloudSyncPushAck> get applied {
    onRead();
    return super.applied;
  }
}

class _SettingsPrefs extends InMemorySharedPreferencesStore {
  _SettingsPrefs(super.data, this.failing, {this.failAlways = false})
    : super.withData();
  final String failing;
  final bool failAlways;
  bool didFail = false;

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key == 'flutter.$failing' && (!didFail || failAlways)) {
      didFail = true;
      return false;
    }
    return super.setValue(type, key, value);
  }
}

class _AndroidKeys {
  _AndroidKeys() {
    PigeonMockRegistry.mockCloudSyncKeys((method, args) async {
      switch (method) {
        case 'read':
          final slot = args[0]! as String;
          beforeRead?.call(slot);
          return slots[slot];
        case 'write':
          final slot = args[0]! as String;
          if (!await (beforeWrite?.call() ?? Future.value(true))) return false;
          slots[slot] = args[1]! as Uint8List;
          return true;
        case 'delete':
          final slot = args[0]! as String;
          beforeDelete?.call(slot);
          slots.remove(slot);
          return true;
        case 'clear':
          clearCalls++;
          beforeClear?.call();
          slots.clear();
          return true;
        default:
          throw MissingPluginException();
      }
    });
    addTearDown(() => PigeonMockRegistry.mockCloudSyncKeys(null));
  }

  final slots = <String, Uint8List>{};
  Future<bool> Function()? beforeWrite;
  void Function(String)? beforeRead;
  void Function(String)? beforeDelete;
  void Function()? beforeClear;
  int clearCalls = 0;
}

class _Block {
  final entered = Completer<void>();
  final release = Completer<void>();

  Future<void> pause() async {
    if (!entered.isCompleted) entered.complete();
    await release.future;
  }
}

class _Server extends FakeCloudSyncServer {
  Future<void> Function()? beforePull;

  @override
  Future<CloudSyncPullPage> pull({
    required CloudSyncKeyMaterial keys,
    required int sinceSeq,
    required int limit,
  }) async {
    await beforePull?.call();
    return super.pull(keys: keys, sinceSeq: sinceSeq, limit: limit);
  }
}

class _Remote {
  _Remote(CloudSyncTransport transport, this.keys)
    : engine = ManualCloudSyncEngine(transport: transport, clock: () => _now);

  final ManualCloudSyncEngine engine;
  final CloudSyncKeyMaterial keys;
  var notebook = StudyNotebook();
  var metadata = CloudSyncMetadata(enabled: true).withLocalWriter();

  Future<void> sync() async {
    final result = await engine.sync(
      notebook: notebook,
      metadata: metadata,
      keys: keys,
      ownsSession: () => true,
      commit: (next, state) async {
        notebook = next;
        metadata = state;
      },
    );
    expect(result.status, CloudSyncStatus.synced);
  }

  Future<void> edit(ManualEntry entry, {String? writerSeed}) async {
    if (writerSeed != null) {
      metadata = metadata.copyWith(localWriterSeed: writerSeed);
    }
    await sync();
    notebook = notebook.withEntries([
      ...notebook.entries.where((e) => e.id != entry.id),
      entry,
    ]);
    metadata = metadata.copyWith(dirtyEntryIds: {entry.id});
    await sync();
  }

  Future<void> delete(String id) async {
    await sync();
    notebook = notebook.withEntries(
      notebook.entries.where((e) => e.id != id).toList(),
    );
    metadata = metadata.copyWith(
      dirtyEntryIds: {id},
      tombstones: {...metadata.tombstones, id: _now},
    );
    await sync();
  }
}

class _PreferencesFailure extends InMemorySharedPreferencesStore {
  _PreferencesFailure(super.data, {this.afterNotebookWrite}) : super.withData();
  Future<void> Function()? afterNotebookWrite;
  bool _failMeta = true;

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (_failMeta &&
        afterNotebookWrite == null &&
        key == 'flutter.$_prefsMeta') {
      _failMeta = false;
      return false;
    }
    final result = await super.setValue(type, key, value);
    final pause = afterNotebookWrite;
    if (key == 'flutter.notebook_v1' && pause != null) {
      _failMeta = false;
      afterNotebookWrite = null;
      await pause();
    }
    return result;
  }
}

class _NativeSession extends BackgroundReminderGateway {
  var epoch = 1;
  var denyLease = false;
  var failRelease = false;
  var locked = false;
  var checkedWhileLocked = false;
  void Function()? onWriteRelease;
  Future<void> Function()? beforeWriteLease;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<int> ensureActiveAccount(String accountHash) async => epoch;

  @override
  Future<void> cancelAssignmentDeliveryKeepEvents(
    String accountHash, {
    required String? activeHash,
    required int activeEpoch,
    required bool clearOldAccount,
  }) async {}

  @override
  Future<bool> acquireWriteLease(String owner) async {
    if (denyLease) return false;
    expect(locked, isFalse);
    locked = true;
    final before = beforeWriteLease;
    beforeWriteLease = null;
    await before?.call();
    return true;
  }

  @override
  Future<void> releaseWriteLease(String owner) async {
    expect(locked, isTrue);
    locked = false;
    final onRelease = onWriteRelease;
    onWriteRelease = null;
    onRelease?.call();
    if (failRelease) {
      failRelease = false;
      throw StateError('fixture lease release failed');
    }
  }

  @override
  Future<bool> isSessionCurrent(String accountHash, int sessionEpoch) async {
    expect(accountHash, AccountIdentity.hash(_account));
    if (locked && sessionEpoch != epoch) checkedWhileLocked = true;
    return sessionEpoch == epoch;
  }
}

class _Notifications extends core.Notifications {
  var reschedules = 0;
  List<String> lastManual = [];
  bool failAssignments = false;
  bool approximateAssignments = false;

  @override
  Future<void> rescheduleAssignments(
    List<Assignment> items, {
    List<int>? offsetsMinutes,
  }) async {
    if (failAssignments) throw StateError('fixture assignment schedule failed');
    await super.rescheduleAssignments(items, offsetsMinutes: offsetsMinutes);
    lastWarning = approximateAssignments ? '未开启精确闹钟，已安排近似提醒' : null;
  }

  @override
  Future<void> rescheduleManual(List<ManualEntry> items) async {
    reschedules++;
    lastManual = [for (final item in items) item.id];
  }
}

class _Attachments extends ManualAttachmentService {
  final deleted = <String>[];
  void Function()? beforeDelete;

  @override
  Future<int> deleteFiles(Iterable<String> paths) async {
    beforeDelete?.call();
    deleted.addAll(paths);
    return paths.length;
  }

  @override
  Future<bool> deleteAllAttachments() async => true;
}

class _ReviewHooks extends LocalAssignmentRepository {
  _ReviewHooks([
    BackgroundReminderGateway native = const BackgroundReminderGateway(),
  ]) : super(backgroundReminderGateway: native);
  bool rejectPinLoad = false;
  void Function()? afterImport;
  void Function()? armDuringProgress;
  @override
  Future<PinnedAssignments> loadPinnedAssignments(String account) async {
    if (rejectPinLoad) throw StateError('controlled read error');
    return super.loadPinnedAssignments(account);
  }

  @override
  Future<bool> restoreBackupSnapshot(
    BackupSnapshot snapshot,
    String account, {
    Future<Set<String>?> Function(Object?)? syncedCourseworkKeys,
    Future<bool> Function()? canCommit,
  }) async {
    final ok = await super.restoreBackupSnapshot(
      snapshot,
      account,
      syncedCourseworkKeys: syncedCourseworkKeys,
      canCommit: canCommit,
    );
    if (ok) afterImport?.call();
    return ok;
  }

  @override
  Future<CloudSettingsLocalSnapshot> saveCloudSettingsProgress(
    String account,
    CloudSettingsLocalSnapshot expected,
    String metadata, {
    required Future<bool> Function() canCommit,
  }) async {
    final saved = await super.saveCloudSettingsProgress(
      account,
      expected,
      metadata,
      canCommit: canCommit,
    );
    armDuringProgress?.call();
    armDuringProgress = null;
    return saved;
  }
}

class _PeerRelease extends _NativeSession {
  Future<void> Function()? afterUnlock;
  @override
  Future<void> releaseWriteLease(String owner) async {
    await super.releaseWriteLease(owner);
    final interleave = afterUnlock;
    afterUnlock = null;
    await interleave?.call();
  }
}

class _ArmLastCheck extends LocalAssignmentRepository {
  _ArmLastCheck(_PeerRelease native) : super(backgroundReminderGateway: native);
  void Function()? arm;
  @override
  Future<bool> cloudPushIsAllowed(
    String account, {
    required Future<bool> Function() canCommit,
  }) {
    final next = arm;
    arm = null;
    next?.call();
    return super.cloudPushIsAllowed(account, canCommit: canCommit);
  }
}

class _ReviewFailure extends InMemorySharedPreferencesStore {
  _ReviewFailure(super.data) : super.withData();
  static const _marker = 'flutter.journal_account_switch_recovery_owner';
  String? rejectCopyOnce;
  bool rejectMarkerWrite = false;
  bool rejectMarkerRemoval = false;
  int markerRemovals = 0;

  @override
  Future<bool> setValue(String kind, String key, Object value) async {
    if (key == rejectCopyOnce) {
      rejectCopyOnce = null;
      return false;
    }
    if (key == _marker && rejectMarkerWrite) return false;
    return super.setValue(kind, key, value);
  }

  @override
  Future<bool> remove(String key) async {
    if (key == _marker) {
      markerRemovals++;
      if (rejectMarkerRemoval) return false;
    }
    return super.remove(key);
  }
}

class _SwitchingNative extends _NativeSession {
  String? active;
  @override
  Future<int> ensureActiveAccount(String accountHash) async {
    active = accountHash;
    return epoch;
  }

  @override
  Future<int> switchAccount({
    required String? previousAccountHash,
    required String accountHash,
  }) async {
    active = accountHash;
    return ++epoch;
  }

  @override
  Future<int> rotateSessionEpoch(String accountHash) async {
    active = accountHash;
    return ++epoch;
  }

  @override
  Future<bool> isSessionCurrent(String accountHash, int sessionEpoch) async =>
      accountHash == active && sessionEpoch == epoch;

  @override
  Future<SyncLeaseResult> acquireSyncLease({
    required String accountHash,
    required String requestId,
    required DateTime requestedAt,
  }) async => const SyncLeaseResult(
    acquired: false,
    waited: false,
    lastAttemptAt: null,
    lastFullSuccessAt: null,
  );
}

class _ReadWriteRace extends InMemorySharedPreferencesStore {
  _ReadWriteRace(super.data) : super.withData();
  bool capture = false;
  String watched = 'flutter.home_filters_v1';
  final gotRead = Completer<void>(),
      replyRead = Completer<void>(),
      issuingWrite = Completer<void>(),
      replyWrite = Completer<void>();

  @override
  Future<Map<String, Object>> getAll() async {
    final snapshot = await super.getAll();
    if (capture) {
      capture = false;
      gotRead.complete();
      await replyRead.future;
    }
    return snapshot;
  }

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key == watched && !issuingWrite.isCompleted) {
      issuingWrite.complete();
      await replyWrite.future;
    }
    return super.setValue(type, key, value);
  }
}

class _TrackingNative extends _SwitchingNative {
  int ensureActiveCalls = 0;
  int updateSettingsCalls = 0;
  int reconcileDaytimeCalls = 0;
  int applyPlanCalls = 0;
  int syncLeaseCalls = 0;
  final appliedPlans = <AssignmentReminderPlan>[];

  @override
  Future<void> releaseSyncLease({
    required String accountHash,
    required String requestId,
  }) async {}

  @override
  Future<void> markPendingUpdate({
    required String accountHash,
    required int sessionEpoch,
  }) async {}

  @override
  Future<ReminderPlanState> loadPlanState({
    required String accountHash,
    required int sessionEpoch,
  }) async => ReminderPlanState(
    accountHash: accountHash,
    sessionEpoch: sessionEpoch,
    baselineCompleted: true,
    baselinedSources: null,
    knownAssignmentIds: const <String>{},
    sentNewAssignmentIds: const <String>{},
    lastAttemptAt: null,
    lastFullSuccessAt: null,
    pendingUpdate: false,
    mutationVersion: 1,
  );

  @override
  Future<ReminderPlanApplyResult> applyPlan({
    required String accountHash,
    required int sessionEpoch,
    required AssignmentReminderPlan plan,
    required DateTime completedAt,
    required String? failure,
    required bool syncCompleted,
    required int expectedMutationVersion,
  }) async {
    applyPlanCalls++;
    appliedPlans.add(plan);
    return const ReminderPlanApplyResult(
      scheduledDeadlineCount: 0,
      pendingNewCount: 0,
      warning: null,
    );
  }

  @override
  Future<int> ensureActiveAccount(String accountHash) async {
    ensureActiveCalls++;
    return super.ensureActiveAccount(accountHash);
  }

  @override
  Future<SyncLeaseResult> acquireSyncLease({
    required String accountHash,
    required String requestId,
    required DateTime requestedAt,
  }) async {
    syncLeaseCalls++;
    return const SyncLeaseResult(
      acquired: true,
      waited: false,
      lastAttemptAt: null,
      lastFullSuccessAt: null,
    );
  }

  @override
  Future<void> updateSettings(
    String accountHash,
    int sessionEpoch,
    BackgroundCheckSettings settings, {
    bool allowUrgentNightBreakthrough = false,
    String? deadlineChannelId,
    bool reconcileSchedules = true,
    required bool showDetails,
  }) async {
    updateSettingsCalls++;
  }

  @override
  Future<void> reconcileDaytimeSchedule({
    required DateTime? targetAt,
    required bool enabled,
    required int intervalMinutes,
  }) async {
    reconcileDaytimeCalls++;
  }

  @override
  Future<BackgroundReminderHealth> inspectHealth({
    String? accountHash,
    int? sessionEpoch,
  }) async => const BackgroundReminderHealth(
    backgroundEnabled: true,
    intervalMinutes: 30,
    newAssignmentReminderEnabled: true,
    notificationListenerEnabled: false,
    notificationListenerGranted: false,
    nextCheckAt: null,
    pendingNewCount: 0,
    pendingDeadlineCount: 0,
    baselineCompleted: true,
    pendingSignalCount: 0,
    migrationPending: false,
    lastFailure: null,
  );
}

class _WaitingUpgradeNative extends _TrackingNative {
  final contended = Completer<void>();
  Completer<void>? _released;

  @override
  Future<bool> acquireWriteLease(String owner) async {
    while (_released != null) {
      if (!contended.isCompleted) contended.complete();
      await _released!.future;
    }
    _released = Completer<void>();
    return super.acquireWriteLease(owner);
  }

  @override
  Future<void> releaseWriteLease(String owner) async {
    await super.releaseWriteLease(owner);
    final release = _released!;
    _released = null;
    release.complete();
  }
}

class _TrackingWidgetService extends core.WidgetService {
  int unauthenticatedEmptyWipes = 0;
  int totalSaveCalls = 0;

  @override
  Future<void> saveAssignmentsForContext(
    List<Assignment> assignments, {
    bool authenticated = true,
    WidgetRange range = WidgetRange.all,
  }) async {
    totalSaveCalls++;
    if (!authenticated && assignments.isEmpty) {
      unauthenticatedEmptyWipes++;
    }
  }
}

class _NightReminderNotifications extends _Notifications {
  int manualWrites = 0;
  DateTime? plannedAt;

  @override
  Future<void> recoverPendingSchedules() async {}

  @override
  Future<void> rescheduleManual(List<ManualEntry> items) async {
    manualWrites++;
    final at = items
        .where((entry) => entry.id == 'night-entry')
        .firstOrNull
        ?.at;
    plannedAt = at == null
        ? null
        : DeadlineQuietHoursPolicy.adjustManualCandidate(
            candidateAt: at.subtract(const Duration(minutes: 30)),
            eventAt: at,
            now: _now,
            allowUrgentNightBreakthrough: allowUrgentNightBreakthrough,
          );
  }
}

class _TrackingNotifications extends _Notifications {
  int cancelPrivateCalls = 0;

  @override
  Future<void> cancelPrivateSchedules() async {
    cancelPrivateCalls++;
  }
}

class _CountingClient extends core.Client {
  int fetchCalls = 0;

  @override
  Future<List<Assignment>> fetchAssignments() async {
    fetchCalls++;
    return super.fetchAssignments();
  }
}

class _ProgrammableClient extends core.Client {
  List<Assignment> nextItems = const [];

  @override
  Future<List<Assignment>> fetchAssignments() async => nextItems;

  @override
  Future<List<Assignment>> fetchAssignmentsWithOptions({
    bool collectCourseNotices = false,
    bool enableTaskEngineProbe = false,
    bool preferIncrementalDetails = false,
    SyncWatermarkState watermarks = const SyncWatermarkState.empty(),
  }) async => nextItems;
}

class _FailFirstUnhideRepo extends LocalAssignmentRepository {
  bool failedOnce = false;

  @override
  Future<List<Assignment>> updateCompletionMany(
    Iterable<String> ids,
    bool hidden, {
    Future<bool> Function()? canCommit,
  }) async {
    if (!hidden && !failedOnce) {
      failedOnce = true;
      throw const LocalStorageWriteException('synthetic stage III crash');
    }
    return super.updateCompletionMany(ids, hidden, canCommit: canCommit);
  }
}

class _FailAfterStageIRepo extends LocalAssignmentRepository {
  bool throwOnCommit = false;
  bool returnFalseOnce = false;
  bool crashAfterCheckpointBeforePromote = false;
  int commitAttempts = 0;
  Future<void> Function()? onRejectedOnce;

  @override
  Future<bool> commitCloudSettingsSnapshot(
    String account,
    CloudSettingsLocalSnapshot expected,
    PinnedAssignments pins,
    CourseTermPreferences courses,
    String metadata, {
    required Future<bool> Function() canCommit,
    Map<String, CourseworkSyncChange> courseworkChanges = const {},
    void Function(LocalCourseworkState)? didCommit,
    bool promoteStagedPinReconcile = false,
  }) async {
    commitAttempts++;
    if (throwOnCommit) {
      throw const LocalStorageWriteException('synthetic abort after Stage I');
    }
    if (returnFalseOnce) {
      returnFalseOnce = false;
      final hook = onRejectedOnce;
      onRejectedOnce = null;
      await hook?.call();
      return false;
    }
    if (crashAfterCheckpointBeforePromote) {
      crashAfterCheckpointBeforePromote = false;
      await super.commitCloudSettingsSnapshot(
        account,
        expected,
        pins,
        courses,
        metadata,
        canCommit: canCommit,
        courseworkChanges: courseworkChanges,
        didCommit: didCommit,
        promoteStagedPinReconcile: false,
      );
      throw const LocalStorageWriteException(
        'synthetic crash after Stage II _switchKey deletion before promote',
      );
    }
    return super.commitCloudSettingsSnapshot(
      account,
      expected,
      pins,
      courses,
      metadata,
      canCommit: canCommit,
      courseworkChanges: courseworkChanges,
      didCommit: didCommit,
      promoteStagedPinReconcile: promoteStagedPinReconcile,
    );
  }
}

class _PhysicalDeleteNegReceiptStore extends InMemorySharedPreferencesStore {
  _PhysicalDeleteNegReceiptStore(super.data) : super.withData();

  bool armDeleteNegReceiptOnce = false;
  bool failNextGetAll = false;

  @override
  Future<bool> remove(String key) async {
    if (armDeleteNegReceiptOnce && key == 'flutter.journal_account_switch') {
      armDeleteNegReceiptOnce = false;
      failNextGetAll = true;
      await super.remove(key);
      return false;
    }
    return super.remove(key);
  }

  @override
  Future<Map<String, Object>> getAll() async {
    if (failNextGetAll) {
      failNextGetAll = false;
      throw StateError('synthetic prefs cache refresh failure');
    }
    return super.getAll();
  }

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) async {
    if (failNextGetAll) {
      failNextGetAll = false;
      throw StateError('synthetic prefs cache refresh failure');
    }
    return super.getAllWithParameters(parameters);
  }
}

class _FailStage7Repo extends LocalAssignmentRepository {
  _FailStage7Repo([
    BackgroundReminderGateway native = const BackgroundReminderGateway(),
  ]) : super(backgroundReminderGateway: native);
  bool failReads = true;
  bool stage7Failed = false;

  @override
  Future<bool> loadAllowUrgentNightBreakthrough(String account) async {
    if (!failReads) return super.loadAllowUrgentNightBreakthrough(account);
    stage7Failed = true;
    throw StateError('synthetic stage 7 reminder settings read failure');
  }
}

class _FailStage8Repo extends LocalAssignmentRepository {
  _FailStage8Repo([
    BackgroundReminderGateway native = const BackgroundReminderGateway(),
  ]) : super(backgroundReminderGateway: native);
  bool failReads = true;
  bool stage8Failed = false;

  @override
  Future<T> runScopedWrite<T>(
    Future<T> Function(SharedPreferences prefs) action, {
    String? account,
    Future<bool> Function()? canCommit,
    String rejectedMessage = '账号会话已变化，旧写入已拒绝提交',
  }) async {
    if (failReads && T == BackgroundCheckSettings) {
      stage8Failed = true;
      throw StateError('synthetic stage 8 read failure');
    }
    return super.runScopedWrite<T>(
      action,
      account: account,
      canCommit: canCommit,
      rejectedMessage: rejectedMessage,
    );
  }
}

class _FailCriticalReadRepo extends LocalAssignmentRepository {
  bool failLoadNotebook = false;
  bool notebookFailed = false;

  @override
  Future<StudyNotebook> loadNotebook() async {
    if (failLoadNotebook) {
      notebookFailed = true;
      throw StateError('synthetic critical notebook read failure');
    }
    return super.loadNotebook();
  }
}

class _OnLogoutSession extends SecureSessionStore {
  _OnLogoutSession(this.onClear);
  final void Function() onClear;

  @override
  Future<void> clear() async {
    onClear();
    await super.clear();
  }
}

class _FailReadSession extends core.Session {
  bool failNextRead = false;

  @override
  Future<String?> readChaoxingAccount() async {
    if (failNextRead) {
      failNextRead = false;
      throw StateError('synthetic credential read failure');
    }
    return super.readChaoxingAccount();
  }
}

class _CountingActivateRepo extends LocalAssignmentRepository {
  _CountingActivateRepo([
    BackgroundReminderGateway native = const BackgroundReminderGateway(),
  ]) : super(backgroundReminderGateway: native);
  int activateCalls = 0;
  bool failNextLoadAssignments = false;

  @override
  Future<void> activateAccount(
    String account, {
    String? previousAccount,
  }) async {
    activateCalls++;
    return super.activateAccount(account, previousAccount: previousAccount);
  }

  @override
  Future<List<Assignment>> loadJournal() async {
    if (failNextLoadAssignments) {
      failNextLoadAssignments = false;
      throw StateError('synthetic post-unfreeze journal load failure');
    }
    return super.loadJournal();
  }
}

class _AfterCloudPushCheck extends LocalAssignmentRepository {
  void Function()? afterCheck;
  @override
  Future<bool> cloudPushIsAllowed(
    String account, {
    required Future<bool> Function() canCommit,
  }) async {
    final allowed = await super.cloudPushIsAllowed(
      account,
      canCommit: canCommit,
    );
    final check = afterCheck;
    afterCheck = null;
    check?.call();
    return allowed;
  }
}
