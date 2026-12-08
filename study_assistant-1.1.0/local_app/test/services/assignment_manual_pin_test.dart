import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Failure injection at the real legacy mirror write.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';

import '../support/core_test_fakes.dart' as core;

import '../support/test_assembler.dart';

final _now = DateTime.utc(2026, 11, 23, 6); // Beijing 14:00

ManualEntry _manual(String id, {bool done = false}) => ManualEntry(
  id: id,
  title: '手动 $id',
  kind: 'todo',
  course: '个人',
  at: _now.add(const Duration(hours: 2)),
  done: done,
);

LocalJournalAssembly _fixedAssembly({
  core.Session? session,
  LocalAssignmentRepository? repository,
  DateTime Function()? clock,
  core.Client? client,
  bool manageBackgroundSchedule = true,
  LocalNotificationService? notifications,
}) => JournalTestHarness.assembleControllers(
  sessionStore: session ?? core.Session(),
  repository: repository,
  notificationService: notifications ?? core.Notifications(),
  widgetSnapshotService: core.WidgetService(),
  chaoxingClient: client ?? core.Client(),
  clock: clock ?? (() => _now),
  manageBackgroundSchedule: manageBackgroundSchedule,
);

JournalControllers _fixedControllers({
  core.Session? session,
  LocalAssignmentRepository? repository,
  DateTime Function()? clock,
  core.Client? client,
  bool manageBackgroundSchedule = true,
  LocalNotificationService? notifications,
}) => _fixedAssembly(
  session: session,
  repository: repository,
  clock: clock,
  client: client,
  manageBackgroundSchedule: manageBackgroundSchedule,
  notifications: notifications,
).controllers;

class _TrackingNotifications extends core.Notifications {
  final manualCalls = <List<ManualEntry>>[];

  @override
  Future<void> rescheduleManual(List<ManualEntry> items) async {
    manualCalls.add(items);
  }
}

class _PinSaveRepository extends LocalAssignmentRepository {
  _PinSaveRepository(this.onSaved);

  final void Function() onSaved;

  @override
  Future<void> savePinnedAssignments(
    PinnedAssignments pins,
    String account, {
    Future<bool> Function()? canCommit,
  }) async {
    await super.savePinnedAssignments(pins, account, canCommit: canCommit);
    onSaved();
  }
}

class _ControllablePinRepository extends LocalAssignmentRepository {
  bool throwStaleOnSave = false;
  Completer<void>? saveStarted;
  Completer<void>? saveGate;
  Object? gateError;
  void Function()? onSaved;
  int saveCalls = 0;
  Completer<void>? notebookStarted;
  Completer<void>? notebookGate;
  int notebookSaveCalls = 0;

  @override
  Future<(StudyNotebook, CloudSyncSettings)> saveTrackedNotebook(
    String account,
    StudyNotebook Function(StudyNotebook) update, {
    required DateTime now,
    required Future<bool> Function() canCommit,
  }) async {
    notebookSaveCalls++;
    final started = notebookStarted;
    if (started != null && !started.isCompleted) started.complete();
    final gate = notebookGate;
    if (gate != null) {
      notebookGate = null;
      await gate.future;
    }
    return super.saveTrackedNotebook(
      account,
      update,
      now: now,
      canCommit: canCommit,
    );
  }

  @override
  Future<void> savePinnedAssignments(
    PinnedAssignments pins,
    String account, {
    Future<bool> Function()? canCommit,
  }) async {
    saveCalls++;
    final started = saveStarted;
    if (started != null && !started.isCompleted) started.complete();
    final gate = saveGate;
    if (gate != null) {
      saveGate = null;
      await gate.future;
      final error = gateError;
      if (error != null) {
        gateError = null;
        throw error;
      }
    }
    if (throwStaleOnSave) {
      throw StaleSessionWriteException('simulated stale pin write');
    }
    await super.savePinnedAssignments(pins, account, canCommit: canCommit);
    onSaved?.call();
  }
}

class _FailedPinMirror extends InMemorySharedPreferencesStore {
  _FailedPinMirror(super.data) : super.withData();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.pinned_assignment_ids_v1') return false;
    return super.setValue(valueType, key, value);
  }
}

Future<LocalJournalAssembly> _assembly() async {
  final assembly = _fixedAssembly();
  addTearDown(assembly.controllers.dispose);
  await assembly.controllers.restoreSession();
  return assembly;
}

Future<JournalControllers> _store() async => (await _assembly()).controllers;

Future<JournalControllers> _pinStore(
  LocalAssignmentRepository repository, {
  DateTime Function()? clock,
  core.Client? client,
}) async {
  final store = _fixedControllers(
    repository: repository,
    clock: clock,
    client: client,
  );
  addTearDown(store.dispose);
  await store.restoreSession();
  return store;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestStorageSeeder.empty());

  test(
    'legacy mirror failure retains the verified pin in memory and on disk',
    () async {
      final store = await _store();
      final entry = _manual('mirror');
      expect(
        await store.notebook.saveNotebook(
          (_) => StudyNotebook(entries: [entry]),
          store.session.accountEpoch,
        ),
        isTrue,
      );
      final prefs = await SharedPreferences.getInstance();
      final original = SharedPreferencesStorePlatform.instance;
      addTearDown(() => SharedPreferencesStorePlatform.instance = original);
      SharedPreferencesStorePlatform.instance = _FailedPinMirror({
        for (final key in prefs.getKeys()) 'flutter.$key': prefs.get(key)!,
      });
      expect(await store.home.toggleManualPin(entry), isTrue);
      expect(store.home.isManualPinned(entry), isTrue);
      expect(store.session.error, contains('置顶已保存，旧版兼容记录暂未更新'));
      await store.restoreSession();
      expect(store.home.isManualPinned(entry), isTrue);
    },
  );

  test(
    'pin edits are immediate without loading and rebase after failure',
    () async {
      final repo = _ControllablePinRepository();
      final store = await _pinStore(repo);
      final a = _manual('a');
      final b = _manual('b');
      final c = _manual('c');
      final d = _manual('d');
      await store.notebook.saveNotebook(
        (_) => StudyNotebook(entries: [a, b, c, d]),
        store.session.accountEpoch,
      );
      for (final entry in [a, b, c]) {
        expect(await store.home.toggleManualPin(entry), isTrue);
      }
      final [aKey, bKey, cKey] = store.home.pinnedKeys;
      final loading = <bool>[];
      store.home.listenable.addListener(
        () => loading.add(store.home.isLoading),
      );
      final gate = repo.saveGate = Completer<void>();
      final started = repo.saveStarted = Completer<void>();
      repo.gateError = StateError('simulated write failure');
      final first = store.home.reorderPinned([cKey, bKey, aKey]);
      final immediate = store.home.pinnedKeys;
      await started.future;
      final second = store.home.reorderPinned([bKey, aKey, cKey]);
      gate.complete();
      expect(await first, isFalse);
      expect(await second, isTrue);
      expect(immediate, [cKey, bKey, aKey]);
      expect(store.home.pinnedKeys, [bKey, aKey, cKey]);
      expect(
        (await repo.loadPinnedAssignments('A')).keys,
        store.home.pinnedKeys,
      );

      final failedGate = repo.saveGate = Completer<void>();
      final failedStarted = repo.saveStarted = Completer<void>();
      repo.gateError = StateError('simulated unpin failure');
      final unpin = store.home.toggleManualPin(a);
      expect(store.home.isManualPinned(a), isFalse);
      await failedStarted.future;
      final pin = store.home.toggleManualPin(d);
      expect(store.home.isManualPinned(d), isTrue);
      failedGate.complete();
      expect(await unpin, isFalse);
      expect(await pin, isTrue);
      expect(store.home.isManualPinned(a), isTrue);
      expect(store.home.isManualPinned(d), isTrue);
      expect(
        (await repo.loadPinnedAssignments('A')).keys,
        store.home.pinnedKeys,
      );
      expect(store.home.pinSaveError, contains('置顶'));
      expect(store.session.operationError, isNull);
      expect(loading, isNotEmpty);
      expect(loading, everyElement(isFalse));
    },
  );

  test(
    'manual pin mixes with coursework reorder and prunes on completion',
    () async {
      final assignment = core.sample('pin-a');
      final assembly = await _assembly();
      final store = assembly.controllers;
      await assembly.repository.mergeAndSave([assignment]);
      await store.restoreSession();

      final first = _manual('m1');
      expect(
        await store.notebook.saveNotebook(
          (_) => StudyNotebook(entries: [first]),
          store.session.accountEpoch,
        ),
        isTrue,
      );
      expect(store.home.canToggleManualPin(first), isTrue);
      expect(await store.home.toggleManualPin(first), isTrue);
      expect(store.home.isManualPinned(first), isTrue);

      expect(store.home.canTogglePin(assignment), isTrue);
      expect(await store.home.togglePin(assignment), isTrue);
      expect(
        store.home.pinnedKeys,
        containsAll(<String>[
          HomeCourseworkFeed.manualPinKeyOf(first),
          HomeCourseworkFeed.pinKeyOf(assignment),
        ]),
      );

      expect(
        await store.home.reorderPinned([
          HomeCourseworkFeed.manualPinKeyOf(first),
          HomeCourseworkFeed.pinKeyOf(assignment),
        ]),
        isTrue,
      );
      expect(store.home.pinnedKeys.take(2), [
        HomeCourseworkFeed.manualPinKeyOf(first),
        HomeCourseworkFeed.pinKeyOf(assignment),
      ]);

      expect(
        await store.notebook.saveNotebook(
          (n) => n.withEntries([
            for (final entry in n.entries)
              entry.id == first.id ? entry.completed(true) : entry,
          ]),
          store.session.accountEpoch,
        ),
        isTrue,
      );
      expect(store.home.isManualPinned(first), isFalse);
      expect(
        store.home.pinnedKeys,
        isNot(contains(HomeCourseworkFeed.manualPinKeyOf(first))),
      );
    },
  );

  test(
    'deleting a manual entry clears its pin and logout isolates account',
    () async {
      final session = core.Session();
      final store = _fixedControllers(session: session);
      addTearDown(store.dispose);
      await store.restoreSession();
      final entry = _manual('m2');
      expect(
        await store.notebook.saveNotebook(
          (_) => StudyNotebook(entries: [entry]),
          store.session.accountEpoch,
        ),
        isTrue,
      );
      expect(await store.home.toggleManualPin(entry), isTrue);
      expect(store.home.isManualPinned(entry), isTrue);

      expect(
        await store.notebook.saveNotebook(
          (_) => StudyNotebook(),
          store.session.accountEpoch,
        ),
        isTrue,
      );
      expect(store.home.pinnedKeys, isEmpty);

      expect(
        await store.notebook.saveNotebook(
          (_) => StudyNotebook(entries: [entry]),
          store.session.accountEpoch,
        ),
        isTrue,
      );
      expect(await store.home.toggleManualPin(entry), isTrue);
      await store.session.logout();
      expect(store.home.pinnedKeys, isEmpty);
      session.account = 'B';
      await store.restoreSession();
      expect(store.session.isAuthenticated, isTrue);
      expect(store.session.account, 'B');
      expect(store.notebook.notebook.entries, isEmpty);
      expect(store.home.isManualPinned(entry), isFalse);
    },
  );

  test(
    'an exam ending during pin save keeps stored and active pins in sync',
    () async {
      final end = _now.add(const Duration(minutes: 1));
      final exam = Assignment(
        id: 'cx:exam:1:2:pin-boundary',
        courseName: '测试课程',
        title: '即将结束的考试',
        deadlineAt: null,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: _now,
        source: AssignmentSource.exam,
        exam: ExamInfo(
          examId: 'pin-boundary',
          courseId: '1',
          clazzId: '2',
          endAt: end,
          endTrusted: true,
          lifecycle: 'scheduled',
        ),
      );
      var clock = _now;
      final repository = _PinSaveRepository(() => clock = end);
      final store = _fixedControllers(
        repository: repository,
        clock: () => clock,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      await repository.mergeAndSave([exam]);
      await store.restoreSession();

      expect(store.home.canTogglePin(exam), isTrue);
      expect(await store.home.togglePin(exam), isTrue);
      expect(store.home.canTogglePin(exam), isFalse);
      expect(
        await repository.loadPinnedIds('A'),
        contains(HomeCourseworkFeed.pinKeyOf(exam)),
      );
      expect(store.home.isPinned(exam), isTrue);
    },
  );

  test(
    'reorderPinned accepts a filtered subset and rejects bad keys',
    () async {
      final assignment = core.sample('pin-c');
      final assembly = await _assembly();
      final store = assembly.controllers;
      await assembly.repository.mergeAndSave([assignment]);
      await store.restoreSession();
      final first = _manual('m-first');
      final second = _manual('m-second');
      expect(
        await store.notebook.saveNotebook(
          (_) => StudyNotebook(entries: [first, second]),
          store.session.accountEpoch,
        ),
        isTrue,
      );
      expect(await store.home.togglePin(assignment), isTrue);
      expect(await store.home.toggleManualPin(first), isTrue);
      expect(await store.home.toggleManualPin(second), isTrue);
      final pinned = store.home.pinnedKeys.take(3).toList();
      expect(pinned, hasLength(3));

      // A course/type filter can show only part of the pinned block.
      expect(await store.home.reorderPinned([pinned[1]]), isTrue);
      expect(await store.home.reorderPinned([pinned[1], pinned[0]]), isTrue);
      expect(store.home.pinnedKeys.take(2), [pinned[1], pinned[0]]);

      expect(await store.home.reorderPinned([pinned[0], pinned[0]]), isFalse);
      expect(await store.home.reorderPinned(['manual:missing']), isFalse);
      expect(await store.home.reorderPinned([]), isFalse);
    },
  );

  test('togglePin and toggleManualPin return false and keep memory unchanged '
      'on StaleSessionWriteException', () async {
    final work = core.sample('pin-stale');
    final manual = _manual('m-stale');
    final repo = _ControllablePinRepository();
    final store = await _pinStore(repo);
    await repo.mergeAndSave([work]);
    await store.restoreSession();
    expect(
      await store.notebook.saveNotebook(
        (_) => StudyNotebook(entries: [manual]),
        store.session.accountEpoch,
      ),
      isTrue,
    );

    // 1a: a rejected first pin must not claim success or memory ownership.
    repo.throwStaleOnSave = true;
    expect(await store.home.togglePin(work), isFalse);
    expect(store.home.isPinned(work), isFalse);
    expect(store.home.pinnedKeys, isEmpty);
    expect(store.session.error, isNull);
    expect(await repo.loadPinnedIds('A'), isEmpty);

    expect(await store.home.toggleManualPin(manual), isFalse);
    expect(store.home.isManualPinned(manual), isFalse);
    expect(store.home.pinnedKeys, isEmpty);
    expect(store.session.error, isNull);

    // 1b: a rejected unpin must keep the stored and active pins.
    repo.throwStaleOnSave = false;
    expect(await store.home.togglePin(work), isTrue);
    expect(await store.home.toggleManualPin(manual), isTrue);
    repo.throwStaleOnSave = true;
    expect(await store.home.togglePin(work), isFalse);
    expect(store.home.isPinned(work), isTrue);
    expect(await store.home.toggleManualPin(manual), isFalse);
    expect(store.home.isManualPinned(manual), isTrue);
    expect(store.home.pinnedKeys.toSet(), <String>{
      HomeCourseworkFeed.pinKeyOf(work),
      HomeCourseworkFeed.manualPinKeyOf(manual),
    });
    expect(await repo.loadPinnedIds('A'), <String>{
      HomeCourseworkFeed.pinKeyOf(work),
      HomeCourseworkFeed.manualPinKeyOf(manual),
    });
    expect(store.session.error, isNull);

    // 1c: the real repository owner guard rejects the same way.
    repo.throwStaleOnSave = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('journal_account_owner', AccountIdentity.hash('B'));
    expect(await store.home.togglePin(work), isFalse);
    expect(store.home.isPinned(work), isTrue);
    expect(await store.home.toggleManualPin(manual), isFalse);
    expect(store.home.isManualPinned(manual), isTrue);
    expect(store.session.error, isNull);
    expect((store.session.error ?? '').contains('备份'), isFalse);
  });

  test('reorderPinned returns false and keeps order unchanged on '
      'StaleSessionWriteException', () async {
    final work = core.sample('pin-order');
    final manual = _manual('m-order');
    final repo = _ControllablePinRepository();
    final store = await _pinStore(repo);
    await repo.mergeAndSave([work]);
    await store.restoreSession();
    expect(
      await store.notebook.saveNotebook(
        (_) => StudyNotebook(entries: [manual]),
        store.session.accountEpoch,
      ),
      isTrue,
    );
    expect(await store.home.togglePin(work), isTrue);
    expect(await store.home.toggleManualPin(manual), isTrue);
    final workKey = HomeCourseworkFeed.pinKeyOf(work);
    final manualKey = HomeCourseworkFeed.manualPinKeyOf(manual);
    final before = <String>[workKey, manualKey];
    expect(store.home.pinnedKeys.take(2), before);
    expect(store.home.hasManualPinOrder, isFalse);

    // 2a: a rejected save must not reorder memory or claim manual order.
    repo.throwStaleOnSave = true;
    expect(await store.home.reorderPinned([manualKey, workKey]), isFalse);
    expect(store.home.pinnedKeys.take(2), before);
    expect(store.home.hasManualPinOrder, isFalse);
    expect(store.session.error, isNull);
    final stored = await repo.loadPinnedAssignments('A');
    expect(stored.keys, before);
    expect(stored.manuallyOrdered, isFalse);

    // 2b: the real repository owner guard rejects the same way.
    repo.throwStaleOnSave = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('journal_account_owner', AccountIdentity.hash('B'));
    expect(await store.home.reorderPinned([manualKey, workKey]), isFalse);
    expect(store.home.pinnedKeys.take(2), before);
    expect(store.home.hasManualPinOrder, isFalse);
    expect(store.session.error, isNull);
  });

  test('reorderPinned syncs memory when an exam ends during a committed '
      'pin save', () async {
    final end = _now.add(const Duration(minutes: 1));
    final exam = Assignment(
      id: 'cx:exam:1:2:pin-reorder-boundary',
      courseName: '测试课程',
      title: '即将结束的考试',
      deadlineAt: null,
      requirementsText: '',
      status: 'pending',
      lastSyncedAt: _now,
      source: AssignmentSource.exam,
      exam: ExamInfo(
        examId: 'pin-reorder-boundary',
        courseId: '1',
        clazzId: '2',
        endAt: end,
        endTrusted: true,
        lifecycle: 'scheduled',
      ),
    );
    final work = core.sample('pin-reorder-work');
    var clock = _now;
    final repo = _ControllablePinRepository();
    final store = await _pinStore(repo, clock: () => clock);
    await repo.mergeAndSave([exam, work]);
    await store.restoreSession();
    expect(await store.home.togglePin(exam), isTrue);
    expect(await store.home.togglePin(work), isTrue);
    final examKey = HomeCourseworkFeed.pinKeyOf(exam);
    final workKey = HomeCourseworkFeed.pinKeyOf(work);
    expect(store.home.pinnedKeys.take(2), <String>[examKey, workKey]);

    repo.onSaved = () => clock = end;
    expect(await store.home.reorderPinned([workKey, examKey]), isTrue);
    expect(store.home.canTogglePin(exam), isFalse);
    expect(store.home.pinnedKeys.take(2), <String>[workKey, examKey]);
    expect(store.home.hasManualPinOrder, isTrue);
    final stored = await repo.loadPinnedAssignments('A');
    expect(stored.keys, <String>[workKey, examKey]);
  });

  test('togglePin and reorderPinned drop in-flight commit when logout or '
      'account switch occurs during save', () async {
    final work = core.sample('pin-flight-a');
    final work2 = core.sample('pin-flight-b');
    final session = core.Session();
    final repo = _ControllablePinRepository();
    final store = _fixedControllers(session: session, repository: repo);
    addTearDown(store.dispose);
    await store.restoreSession();

    Future<void> seed() async {
      session.account = 'A';
      await store.restoreSession();
      await repo.mergeAndSave([work, work2]);
      await store.restoreSession();
      expect(store.session.account, 'A');
    }

    // 4a: logout during a togglePin save.
    await seed();
    final toggleStarted = Completer<void>();
    final toggleGate = Completer<void>();
    repo.saveStarted = toggleStarted;
    repo.saveGate = toggleGate;
    final pendingToggle = store.home.togglePin(work);
    await toggleStarted.future;
    final logoutFuture = store.session.logout();
    toggleGate.complete();
    expect(await pendingToggle, isFalse);
    await logoutFuture;
    expect(store.session.isAuthenticated, isFalse);
    expect(store.home.pinnedKeys, isEmpty);
    expect(store.session.error, isNull);

    // 4b: logout during a reorderPinned save.
    await seed();
    expect(await store.home.togglePin(work), isTrue);
    expect(await store.home.togglePin(work2), isTrue);
    final workKey = HomeCourseworkFeed.pinKeyOf(work);
    final secondKey = HomeCourseworkFeed.pinKeyOf(work2);
    expect(store.home.pinnedKeys.take(2), <String>[workKey, secondKey]);
    final reorderStarted = Completer<void>();
    final reorderGate = Completer<void>();
    repo.saveStarted = reorderStarted;
    repo.saveGate = reorderGate;
    final pendingReorder = store.home.reorderPinned([secondKey, workKey]);
    await reorderStarted.future;
    final reorderLogout = store.session.logout();
    reorderGate.complete();
    expect(await pendingReorder, isFalse);
    await reorderLogout;
    expect(store.session.isAuthenticated, isFalse);
    expect(store.home.pinnedKeys, isEmpty);

    // 4c: account switch while the reorder save is still held.
    await seed();
    expect(await store.home.togglePin(work), isTrue);
    expect(await store.home.togglePin(work2), isTrue);
    final switchStarted = Completer<void>();
    final switchGate = Completer<void>();
    repo.saveStarted = switchStarted;
    repo.saveGate = switchGate;
    final switchPending = store.home.reorderPinned([secondKey, workKey]);
    await switchStarted.future;
    final switchFuture = store.session.loginChaoxing(
      account: 'B',
      password: 'pw',
      agreementAccepted: true,
    );
    switchGate.complete();
    expect(await switchPending, isFalse);
    await switchFuture;
    expect(store.session.account, 'B');
    expect(store.home.pinnedKeys, isEmpty);
    expect(await repo.loadPinnedIds('B'), isEmpty);

    // 4d: the account switch makes the in-flight write report itself stale.
    if (store.session.isAuthenticated) await store.session.logout();
    await seed();
    expect(await store.home.togglePin(work), isTrue);
    expect(await store.home.togglePin(work2), isTrue);
    final staleStarted = Completer<void>();
    final staleGate = Completer<void>();
    repo.saveStarted = staleStarted;
    repo.saveGate = staleGate;
    repo.gateError = StaleSessionWriteException('switched');
    final stalePending = store.home.reorderPinned([secondKey, workKey]);
    await staleStarted.future;
    final staleSwitch = store.session.loginChaoxing(
      account: 'B',
      password: 'pw',
      agreementAccepted: true,
    );
    staleGate.complete();
    expect(await stalePending, isFalse);
    await staleSwitch;
    expect(store.session.account, 'B');
    expect(store.home.pinnedKeys, isEmpty);
    expect(await repo.loadPinnedIds('B'), isEmpty);
    expect(store.session.error, isNull);
  });

  test(
    '_prunePins preserves pending save retry across '
    'StaleSessionWriteException for refreshAssignments and saveNotebook',
    () async {
      // 5a: journal refresh prunes memory, then retries the disk write.
      final work = core.sample('pin-prune-refresh');
      final manual = _manual('m-prune');
      final repo = _ControllablePinRepository();
      final store = await _pinStore(repo);
      await repo.mergeAndSave([work]);
      await store.restoreSession();
      expect(
        await store.notebook.saveNotebook(
          (_) => StudyNotebook(entries: [manual]),
          store.session.accountEpoch,
        ),
        isTrue,
      );
      expect(await store.home.togglePin(work), isTrue);
      expect(await store.home.toggleManualPin(manual), isTrue);
      final workKey = HomeCourseworkFeed.pinKeyOf(work);
      final manualKey = HomeCourseworkFeed.manualPinKeyOf(manual);

      await repo.mergeAndSave([
        core.sample('pin-prune-refresh', status: 'submitted'),
      ]);
      repo.throwStaleOnSave = true;
      await store.refreshAssignments();
      expect(store.home.isPinned(work), isFalse);
      expect((await repo.loadPinnedAssignments('A')).keys, contains(workKey));

      repo.throwStaleOnSave = false;
      await store.refreshAssignments();
      final stored = await repo.loadPinnedAssignments('A');
      expect(stored.keys, isNot(contains(workKey)));
      expect(stored.keys, contains(manualKey));

      // 5b: the last manual pin removed from memory retries via saveNotebook.
      TestStorageSeeder.empty();
      final repo2 = _ControllablePinRepository();
      final store2 = await _pinStore(repo2);
      final first = _manual('m-prune-notebook');
      expect(
        await store2.notebook.saveNotebook(
          (_) => StudyNotebook(entries: [first]),
          store2.session.accountEpoch,
        ),
        isTrue,
      );
      expect(await store2.home.toggleManualPin(first), isTrue);
      final firstKey = HomeCourseworkFeed.manualPinKeyOf(first);
      expect((await repo2.loadPinnedAssignments('A')).keys, contains(firstKey));

      repo2.throwStaleOnSave = true;
      expect(
        await store2.notebook.saveNotebook(
          (n) => n.withEntries([
            for (final entry in n.entries)
              entry.id == first.id ? entry.completed(true) : entry,
          ]),
          store2.session.accountEpoch,
        ),
        isTrue,
      );
      expect(store2.home.pinnedKeys, isEmpty);
      expect((await repo2.loadPinnedAssignments('A')).keys, contains(firstKey));

      repo2.throwStaleOnSave = false;
      final second = _manual('m-prune-unrelated');
      expect(
        await store2.notebook.saveNotebook(
          (n) => n.withEntries([...n.entries, second]),
          store2.session.accountEpoch,
        ),
        isTrue,
      );
      expect((await repo2.loadPinnedAssignments('A')).keys, isEmpty);
    },
  );

  test('stale togglePin or reorderPinned does not clear pending prune save '
      'flag', () async {
    final work1 = core.sample('pin-pending-1');
    final work2 = core.sample('pin-pending-2');
    final manual = _manual('m-pending');
    final repo = _ControllablePinRepository();
    final store = await _pinStore(repo);
    await repo.mergeAndSave([work1, work2]);
    await store.restoreSession();
    expect(
      await store.notebook.saveNotebook(
        (_) => StudyNotebook(entries: [manual]),
        store.session.accountEpoch,
      ),
      isTrue,
    );
    expect(await store.home.togglePin(work1), isTrue);
    expect(await store.home.togglePin(work2), isTrue);
    expect(await store.home.toggleManualPin(manual), isTrue);
    final firstKey = HomeCourseworkFeed.pinKeyOf(work1);
    final secondKey = HomeCourseworkFeed.pinKeyOf(work2);
    final manualKey = HomeCourseworkFeed.manualPinKeyOf(manual);

    await repo.mergeAndSave([
      core.sample('pin-pending-1', status: 'submitted'),
    ]);
    repo.throwStaleOnSave = true;
    await store.refreshAssignments();
    expect(store.home.isPinned(work1), isFalse);
    expect(store.home.pinnedKeys.take(2), <String>[secondKey, manualKey]);

    expect(await store.home.togglePin(work2), isFalse);
    expect(await store.home.reorderPinned([manualKey, secondKey]), isFalse);
    expect(store.home.pinnedKeys.take(2), <String>[secondKey, manualKey]);
    expect(store.home.hasManualPinOrder, isFalse);
    expect(store.session.error, isNull);

    repo.throwStaleOnSave = false;
    await store.refreshAssignments();
    final stored = await repo.loadPinnedAssignments('A');
    expect(stored.keys, isNot(contains(firstKey)));
    expect(stored.keys, containsAll(<String>[secondKey, manualKey]));
  });

  test(
    'dispose during in-flight pin and notebook writes drops commits silently',
    () async {
      final work = core.sample('pin-dispose-a');
      final work2 = core.sample('pin-dispose-b');
      final workKey = HomeCourseworkFeed.pinKeyOf(work);
      final secondKey = HomeCourseworkFeed.pinKeyOf(work2);

      // 1a: dispose while a togglePin save is held.
      final toggleRepo = _ControllablePinRepository();
      final toggleStore = _fixedControllers(repository: toggleRepo);
      await toggleStore.restoreSession();
      await toggleRepo.mergeAndSave([work]);
      await toggleStore.restoreSession();
      final toggleStarted = Completer<void>();
      final toggleGate = Completer<void>();
      toggleRepo.saveStarted = toggleStarted;
      toggleRepo.saveGate = toggleGate;
      toggleRepo.gateError = LocalStorageLeaseReleaseException(
        'unconfirmed lease',
      );
      final pendingToggle = toggleStore.home.togglePin(work);
      await toggleStarted.future;
      toggleStore.dispose();
      toggleGate.complete();
      expect(await pendingToggle, isFalse);
      expect(toggleStore.session.error, isNull);
      expect(toggleStore.sync.serviceWarnings, isEmpty);

      // 1b: dispose while a reorderPinned save is held.
      final reorderRepo = _ControllablePinRepository();
      final reorderStore = _fixedControllers(repository: reorderRepo);
      await reorderStore.restoreSession();
      await reorderRepo.mergeAndSave([work, work2]);
      await reorderStore.restoreSession();
      expect(await reorderStore.home.togglePin(work), isTrue);
      expect(await reorderStore.home.togglePin(work2), isTrue);
      final reorderStarted = Completer<void>();
      final reorderGate = Completer<void>();
      reorderRepo.saveStarted = reorderStarted;
      reorderRepo.saveGate = reorderGate;
      final pendingReorder = reorderStore.home.reorderPinned([
        secondKey,
        workKey,
      ]);
      await reorderStarted.future;
      reorderStore.dispose();
      reorderGate.complete();
      expect(await pendingReorder, isFalse);

      // 1c: dispose after saveNotebook commits and enters _prunePins.
      final notebookRepo = _ControllablePinRepository();
      final notifications = _TrackingNotifications();
      final notebookStore = _fixedControllers(
        repository: notebookRepo,
        notifications: notifications,
      );
      await notebookStore.restoreSession();
      final manual = _manual('m-dispose');
      expect(
        await notebookStore.notebook.saveNotebook(
          (_) => StudyNotebook(entries: [manual]),
          notebookStore.session.accountEpoch,
        ),
        isTrue,
      );
      expect(await notebookStore.home.toggleManualPin(manual), isTrue);
      notifications.manualCalls.clear();
      final pruneStarted = Completer<void>();
      final pruneGate = Completer<void>();
      notebookRepo.saveStarted = pruneStarted;
      notebookRepo.saveGate = pruneGate;
      final pendingNotebook = notebookStore.notebook.saveNotebook(
        (n) => n.withEntries([
          for (final entry in n.entries)
            entry.id == manual.id ? entry.completed(true) : entry,
        ]),
        notebookStore.session.accountEpoch,
      );
      await pruneStarted.future;
      notebookStore.dispose();
      pruneGate.complete();
      expect(await pendingNotebook, isTrue);
      expect(notebookRepo.notebookSaveCalls, 2);
      expect(notifications.manualCalls, isEmpty);
    },
  );

  test('LocalStorageLeaseReleaseException after logout or account switch '
      'does not leak warning into new session', () async {
    final work = core.sample('pin-lease-a');
    final session = core.Session();
    final client = core.Client();
    final repo = _ControllablePinRepository();
    final store = _fixedControllers(
      session: session,
      repository: repo,
      client: client,
    );
    addTearDown(store.dispose);
    await store.restoreSession();

    Future<void> seed() async {
      session.account = 'A';
      await store.restoreSession();
      await repo.mergeAndSave([work]);
      await store.restoreSession();
      expect(store.session.account, 'A');
      expect(store.home.isPinned(work), isFalse);
    }

    // 2a: logout during a lease-release failure must not warn the new session.
    await seed();
    final logoutStarted = Completer<void>();
    final logoutGate = Completer<void>();
    repo.saveStarted = logoutStarted;
    repo.saveGate = logoutGate;
    repo.gateError = LocalStorageLeaseReleaseException('unconfirmed lease');
    final clearStarted = Completer<void>();
    final clearGate = Completer<void>();
    session.clearStarted = clearStarted;
    session.clearGate = clearGate;
    final pendingLogoutToggle = store.home.togglePin(work);
    await logoutStarted.future;
    final logoutFuture = store.session.logout();
    logoutGate.complete();
    expect(await pendingLogoutToggle, isFalse);
    await clearStarted.future;
    expect(
      store.sync.serviceWarnings.where(
        (warning) => warning.contains('置顶状态已保存'),
      ),
      isEmpty,
    );
    clearGate.complete();
    await logoutFuture;
    expect(store.session.isAuthenticated, isFalse);
    expect(store.session.error, isNull);
    expect((store.session.error ?? '').contains('置顶状态已保存'), isFalse);
    expect(
      store.sync.serviceWarnings.where(
        (warning) => warning.contains('置顶状态已保存'),
      ),
      isEmpty,
    );

    // 2b: switching accounts must isolate the warning from the new session.
    await seed();
    final switchStarted = Completer<void>();
    final switchGate = Completer<void>();
    repo.saveStarted = switchStarted;
    repo.saveGate = switchGate;
    repo.gateError = LocalStorageLeaseReleaseException('unconfirmed lease');
    final loginStarted = Completer<void>();
    final loginGate = Completer<void>();
    client.loginStarted = loginStarted;
    client.loginGate = loginGate;
    final pendingSwitchToggle = store.home.togglePin(work);
    await switchStarted.future;
    final switchFuture = store.session.loginChaoxing(
      account: 'B',
      password: 'pw',
      agreementAccepted: true,
    );
    switchGate.complete();
    expect(await pendingSwitchToggle, isFalse);
    await loginStarted.future;
    expect(
      store.sync.serviceWarnings.where(
        (warning) => warning.contains('置顶状态已保存'),
      ),
      isEmpty,
    );
    loginGate.complete();
    await switchFuture;
    expect(store.session.account, 'B');
    expect(store.home.pinnedKeys, isEmpty);
    expect(await repo.loadPinnedIds('B'), isEmpty);
    expect(store.session.error, isNull);
    expect((store.session.error ?? '').contains('置顶状态已保存'), isFalse);
    expect(
      store.sync.serviceWarnings.where(
        (warning) => warning.contains('置顶状态已保存'),
      ),
      isEmpty,
    );
  });

  test('reorderPinned rejects calls on background store when '
      'manageBackgroundSchedule is false', () async {
    final work = core.sample('pin-background-a');
    final work2 = core.sample('pin-background-b');
    final firstKey = HomeCourseworkFeed.pinKeyOf(work);
    final secondKey = HomeCourseworkFeed.pinKeyOf(work2);
    final repo = _ControllablePinRepository();
    final store = _fixedControllers(
      repository: repo,
      manageBackgroundSchedule: false,
    );
    addTearDown(store.dispose);
    await repo.mergeAndSave([work, work2]);
    await repo.activateAccount('A');
    await repo.savePinnedAssignments(
      PinnedAssignments(keys: [firstKey, secondKey], manuallyOrdered: true),
      'A',
    );
    await store.restoreSession();
    repo.saveCalls = 0;

    expect(await store.home.reorderPinned([secondKey, firstKey]), isFalse);
    expect(repo.saveCalls, 0);
    expect(store.home.pinnedKeys, isEmpty);
  });
}
