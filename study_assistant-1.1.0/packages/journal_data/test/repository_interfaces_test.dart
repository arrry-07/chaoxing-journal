import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:journal_data/testing.dart';
import 'package:test/test.dart';

void main() {
  test('NotificationScheduleJournal serializes v2 and legacy v1 shapes', () {
    const v2 = NotificationScheduleJournal(
      version: 2,
      category: 'manual',
      phase: 'staging',
      oldIds: <int>[10],
      newIds: <int>[2000000001],
    );
    expect(v2.toJson(), <String, Object>{
      'version': 2,
      'category': 'manual',
      'phase': 'staging',
      'oldIds': <int>[10],
      'newIds': <int>[2000000001],
    });

    const v1 = NotificationScheduleJournal(
      version: 1,
      phase: 'committed',
      oldIds: <int>[1],
      newIds: <int>[2],
    );
    expect(v1.toJson().containsKey('category'), isFalse);
  });

  test(
    'CampusLocalSnapshot preserves immutable defaults and explicit fields',
    () {
      const empty = CampusLocalSnapshot(
        epoch: 0,
        owner: null,
        unbindingPending: false,
        showSchedule: true,
      );
      expect(empty.datasets, isEmpty);
      expect(empty.corruptedSources, isEmpty);
      expect(empty.gradeDetails, isEmpty);
      expect(empty.dorm, isNull);

      const header = CampusBindingHeader(
        epoch: 3,
        owner: 'hash-0',
        unbindingPending: false,
        showSchedule: true,
      );
      final sameHeader = CampusBindingHeader(
        epoch: int.parse('3'),
        owner: 'hash-${0}',
        unbindingPending: false,
        showSchedule: true,
      );
      expect(header.epoch, 3);
      expect(header.owner, 'hash-0');
      expect(header, equals(sameHeader));
      expect(header.hashCode, equals(sameHeader.hashCode));

      const dataset = CampusDataset(entries: <CampusEntry>[]);
      final now = DateTime.utc(2026, 12, 7);
      final snap = CampusLocalSnapshot(
        epoch: 2,
        owner: 'hash-1',
        unbindingPending: true,
        showSchedule: false,
        datasets: <CampusSource, ({DateTime at, CampusDataset data})>{
          CampusSource.exams: (at: now, data: dataset),
        },
        corruptedSources: const <CampusSource>{CampusSource.grades},
      );
      expect(snap.epoch, 2);
      expect(snap.unbindingPending, isTrue);
      expect(snap.datasets[CampusSource.exams]?.data, same(dataset));
      expect(snap.corruptedSources, contains(CampusSource.grades));
    },
  );

  test('testing contract enums enumerate exact behavioral harness surface', () {
    expect(LogicalStorageSlot.values, <LogicalStorageSlot>[
      LogicalStorageSlot.notebook,
      LogicalStorageSlot.syncCheckpoint,
      LogicalStorageSlot.unfollowedCourses,
      LogicalStorageSlot.reminderOffsets,
    ]);
    expect(LogicalWriteStep.values, <LogicalWriteStep>[
      LogicalWriteStep.notebookRecoveryBackupWrite,
      LogicalWriteStep.pinnedLegacyMirrorWrite,
      LogicalWriteStep.notebookSyncMetadataWrite,
      LogicalWriteStep.cloudSettingsCourseworkWrite,
      LogicalWriteStep.backupCourseTermWrite,
    ]);
    expect(NotificationCommitWriteFault.values.length, 4);
  });

  test(
    'registerRepositoryContractSuite registers exact authoritative case list',
    () {
      final captured = <String>[];
      final returned = registerRepositoryContractSuite(
        register: (String description, Future<void> Function() body) {
          captured.add(description);
        },
        createHarness: () => throw UnimplementedError(),
      );
      expect(repositoryContractCaseNames, isNotEmpty);
      expect(
        repositoryContractCaseNames.toSet().length,
        repositoryContractCaseNames.length,
      );
      expect(captured, repositoryContractCaseNames);
      expect(returned, repositoryContractCaseNames);
    },
  );
}
