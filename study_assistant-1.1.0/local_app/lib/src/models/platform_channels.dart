/// Canonical MethodChannel wire names shared between Flutter and Android.
abstract final class PlatformChannels {
  static const backgroundReminders = 'study_assistant/background_reminders';
  static const backgroundWorker = 'study_assistant/background_worker';
  static const backup = 'study_assistant/backup';
  static const cloudSyncKeys = 'study_assistant/cloud_sync_keys';
  static const campusCredentials = 'study_assistant/campus_credentials';
  static const externalLinks = 'study_assistant/external_links';
  static const interactionSound = 'study_assistant/interaction_sound';
  static const legacyAssignmentMigration =
      'study_assistant/legacy_assignment_migration';
  static const manualAttachments = 'study_assistant/manual_attachments';
  static const permissions = 'study_assistant/permissions';
  static const personalFiles = 'study_assistant/personal_files';

  static const Set<String> all = {
    backgroundReminders,
    backgroundWorker,
    backup,
    cloudSyncKeys,
    campusCredentials,
    externalLinks,
    interactionSound,
    legacyAssignmentMigration,
    manualAttachments,
    permissions,
    personalFiles,
  };
}
