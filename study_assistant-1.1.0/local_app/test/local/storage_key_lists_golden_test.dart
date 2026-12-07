import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';

/// Golden tests pinning the five baseline storage key inventories on
/// [LocalAssignmentRepository] (ruling P2-1: exact sizes 57, 2, 4, 6, 10).
///
/// Expected literals are hardcoded independently of production constants:
/// - First three lists (`scopedKeys`, `notebookCheckpointKeys`,
///   `settingsCheckpointKeys`) have runtime ordering semantics (archive JSON
///   equality comparison, key-by-key switch/backup restore order, and
///   authority-before-mirror writes), so they are asserted as ordered [List]s.
/// - Last two sets (`publicationKeys`, `accountReloadKeys`) are membership
///   fences only, so they are asserted as exact [Set]s.
void main() {
  group('LocalAssignmentRepository five storage key lists golden', () {
    test('scopedKeys matches all 57 keys in exact baseline order', () {
      const expected = <String>[
        'chaoxing_journal_v2',
        'local_assignments',
        'local_last_sync_at',
        'local_hidden_completed_assignment_ids',
        'course_refs',
        'unfollowed_courses',
        'reminder_offsets_minutes',
        'auto_sync_interval_minutes',
        'background_check_enabled_v1',
        'background_check_interval_minutes_v1',
        'notification_listener_enabled_v1',
        'new_assignment_reminder_enabled_v1',
        'background_check_legacy_migration_v1',
        'background_server_backoff_until_v1',
        'sync_attempt_at',
        'sync_data_at',
        'sync_report_v1',
        'assignment_changes_v1',
        'personal_workspace_v1',
        'notebook_v1',
        'cloud_sync_meta_v1',
        'cloud_sync_settings_meta_v1',
        'home_filters_v1',
        'pinned_assignment_ids_v1',
        'pinned_assignments_v2',
        'local_coursework_state_v1',
        'course_notices_v1',
        'course_chapters_v1',
        'chaoxing_journal_v2_recovery_backup',
        'chaoxing_journal_v2_recovery_backups',
        'course_refs_recovery_backup',
        'personal_workspace_v1_recovery_backup',
        'personal_workspace_v1_recovery_backups',
        'notebook_v1_recovery_backup',
        'notebook_v1_recovery_backups',
        'pinned_assignments_v2_recovery_backup',
        'pinned_assignments_v2_recovery_backups',
        'local_coursework_state_v1_recovery_backup',
        'local_coursework_state_v1_recovery_backups',
        'course_term_preferences_v1',
        'course_term_preferences_v1_recovery_backup',
        'course_term_preferences_v1_recovery_backups',
        'sync_watermarks_v1',
        'historical_sweep_state_v1',
        'historical_sweep_state_v1_recovery_backup',
        'historical_sweep_state_v1_recovery_backups',
        'acknowledged_deadline_changes_v1',
        'acknowledged_deadline_changes_v1_recovery_backup',
        'acknowledged_deadline_changes_v1_recovery_backups',
        'allow_urgent_deadline_night_breakthrough_v1',
        'deadline_notification_channel_v1',
        'deadline_channel_v2_auto_migrated_v1',
        'deadline_channel_v3_auto_migrated_v1',
        'course_notices_v1_recovery_backup',
        'course_notices_v1_recovery_backups',
        'course_chapters_v1_recovery_backup',
        'course_chapters_v1_recovery_backups',
      ];

      final actual =
          LocalAssignmentRepository.storageKeyListsForTest.scopedKeys;
      expect(actual.length, 57);
      expect(actual.toSet().length, 57);
      expect(actual, equals(expected));
    });

    test('notebookCheckpointKeys matches 2 keys in exact baseline order', () {
      const expected = <String>['notebook_v1', 'cloud_sync_meta_v1'];

      final actual = LocalAssignmentRepository
          .storageKeyListsForTest
          .notebookCheckpointKeys;
      expect(actual.length, 2);
      expect(actual, equals(expected));
    });

    test('settingsCheckpointKeys matches 4 keys in exact baseline order', () {
      const expected = <String>[
        'pinned_assignments_v2',
        'pinned_assignment_ids_v1',
        'course_term_preferences_v1',
        'cloud_sync_settings_meta_v1',
      ];

      final actual = LocalAssignmentRepository
          .storageKeyListsForTest
          .settingsCheckpointKeys;
      expect(actual.length, 4);
      expect(actual, equals(expected));
    });

    test('publicationKeys matches exact 6-member set', () {
      const expected = <String>{
        'notebook_v1',
        'pinned_assignments_v2',
        'pinned_assignment_ids_v1',
        'local_coursework_state_v1',
        'course_term_preferences_v1',
        'cloud_sync_meta_v1',
      };

      final actual =
          LocalAssignmentRepository.storageKeyListsForTest.publicationKeys;
      expect(actual.length, 6);
      expect(actual, equals(expected));
    });

    test('accountReloadKeys matches exact 10-member set', () {
      const expected = <String>{
        'notebook_v1',
        'pinned_assignments_v2',
        'pinned_assignment_ids_v1',
        'local_coursework_state_v1',
        'course_term_preferences_v1',
        'cloud_sync_meta_v1',
        'personal_workspace_v1',
        'cloud_sync_settings_meta_v1',
        'chaoxing_journal_v2',
        'course_refs',
      };

      final actual =
          LocalAssignmentRepository.storageKeyListsForTest.accountReloadKeys;
      expect(actual.length, 10);
      expect(actual, equals(expected));
      expect(
        actual.containsAll(
          LocalAssignmentRepository.storageKeyListsForTest.publicationKeys,
        ),
        isTrue,
      );
    });
  });
}
