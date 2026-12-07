import 'package:journal_core/journal_core.dart';

import 'storage_exceptions.dart';

/// Opaque snapshot of local notebook and cloud-sync metadata observed under
/// a repository lock.
///
/// Invariant (ruling P2-2): implementation-private CAS raw bytes or revision
/// tokens stay encapsulated inside the concrete implementation class so
/// callers cannot forge, mutate, or depend on underlying storage formats.
abstract interface class CloudSyncSnapshot {
  StudyNotebook get notebook;

  CloudSyncSettings get settings;
}

/// Opaque snapshot of local settings (pins, course term preferences, and
/// settings sync metadata) observed under a repository lock.
///
/// Invariant (ruling P2-2): raw per-key CAS values stay private inside the
/// concrete implementation; callers only read domain models and metadata.
abstract interface class CloudSettingsSnapshot {
  PinnedAssignments get pins;

  CourseTermPreferences get courses;

  String? get metadataRaw;
}
