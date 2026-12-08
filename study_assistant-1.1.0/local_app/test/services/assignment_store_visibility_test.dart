import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/test_assembler.dart';

void main() {
  test('visibleAssignments only contains unfinished assignments', () {
    final store = JournalTestHarness.createControllers(
      sessionStore: SecureSessionStore(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    store.replaceAssignmentsForTest([
      _assignment(id: 'pending', status: 'pending'),
      _assignment(id: 'overdue', status: 'overdue'),
      _assignment(id: 'completed', status: 'completed'),
    ]);

    expect(store.home.visibleAssignments.map((item) => item.id), [
      'cx:work:1:2:pending',
      'cx:work:1:2:overdue',
    ]);
    expect(
      store.home.findAssignment('cx:work:1:2:completed')?.id,
      'cx:work:1:2:completed',
    );
  });

  test(
    'Phase 2C locallyCompleted hides from visible todo, prunes pin, keeps official status untouched, and official completed wins',
    () async {
      TestStorageSeeder.empty();
      const account = 'vis-2c-student';
      final session = _VisSession(account);
      final repo = LocalAssignmentRepository();
      await repo.activateAccount(account);
      final pending = _assignment(id: 'local-done', status: 'pending');
      final officialDone = _assignment(
        id: 'official-done',
        status: 'submitted',
      );
      await repo.mergeAndSave([pending, officialDone], completeSync: true);

      final store = JournalTestHarness.createControllers(
        sessionStore: session,
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        repository: repo,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      expect(await store.home.togglePin(pending), isTrue);
      expect(store.home.isPinned(pending), isTrue);

      expect(await store.home.setLocallyCompleted(pending, true), isTrue);
      expect(store.home.isLocallyCompleted(pending), isTrue);
      expect(store.home.isEffectivelyCompleted(pending), isTrue);
      expect(store.home.isPinned(pending), isFalse);
      expect(store.home.findAssignment(pending.id)!.isCompleted, isFalse);
      expect(store.home.hiddenCourseworkGroups, isEmpty);
      expect(
        store.home.visibleAssignments.map((a) => a.id),
        isNot(contains(pending.id)),
      );

      // Undo restores to visible todo.
      expect(await store.home.setLocallyCompleted(pending, false), isTrue);
      expect(
        store.home.visibleAssignments.map((a) => a.id),
        contains(pending.id),
      );

      // When official status is already completed, official priority holds even if local bit is set & undone.
      expect(await store.home.setLocallyCompleted(officialDone, true), isTrue);
      expect(store.home.isLocallyCompleted(officialDone), isFalse);
      expect(store.home.isEffectivelyCompleted(officialDone), isTrue);
      expect(await store.home.setLocallyCompleted(officialDone, false), isTrue);
      expect(store.home.isEffectivelyCompleted(officialDone), isTrue);
    },
  );
}

Assignment _assignment({required String id, required String status}) {
  return Assignment(
    id: 'cx:work:1:2:$id',
    courseName: '大学英语',
    title: id,
    deadlineAt: DateTime.now().add(const Duration(days: 3)),
    requirementsText: '完成后提交',
    status: status,
    lastSyncedAt: DateTime.now(),
  );
}

class _VisSession extends SecureSessionStore {
  _VisSession(this.account);
  final String? account;
  @override
  Future<String?> readChaoxingAccount() async => account;
  @override
  Future<String?> readChaoxingPassword() async => 'pw';
  @override
  Future<String?> readChaoxingDisplayName() async => null;
  @override
  Future<String?> readChaoxingAvatarUrl() async => null;
}
