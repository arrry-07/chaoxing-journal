import 'dart:async';

import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

/// Configurable in-memory fake for [WidgetSnapshotService] with call recording
/// and optional hooks for fault injection or concurrency gating.
class FakeWidgetSnapshotService extends WidgetSnapshotService {
  FakeWidgetSnapshotService({
    super.clock,
    this.onSaveAssignments,
    this.onSaveSnapshot,
    this.onSyncThemeMode,
    this.delegateToSuperSaveAssignments = false,
  });

  final FutureOr<void> Function(List<Assignment> assignments)?
  onSaveAssignments;
  final FutureOr<void> Function(List<WidgetSnapshotItem> items)? onSaveSnapshot;
  final FutureOr<void> Function(JournalThemeMode mode)? onSyncThemeMode;
  final bool delegateToSuperSaveAssignments;

  final List<List<Assignment>> savedAssignmentBatches = [];
  final List<List<WidgetSnapshotItem>> savedSnapshotBatches = [];
  final List<JournalThemeMode> syncedThemeModes = [];

  int get saveCount => savedAssignmentBatches.length;

  @override
  Future<void> saveAssignments(List<Assignment> assignments) async {
    savedAssignmentBatches.add(List<Assignment>.unmodifiable(assignments));
    if (onSaveAssignments != null) {
      await onSaveAssignments!(assignments);
      return;
    }
    if (delegateToSuperSaveAssignments) {
      await super.saveAssignments(assignments);
    }
  }

  @override
  Future<void> saveSnapshot(List<WidgetSnapshotItem> items) async {
    savedSnapshotBatches.add(List<WidgetSnapshotItem>.unmodifiable(items));
    if (onSaveSnapshot != null) {
      await onSaveSnapshot!(items);
    }
  }

  @override
  Future<void> syncThemeMode(JournalThemeMode mode) async {
    themeMode = mode;
    syncedThemeModes.add(mode);
    if (onSyncThemeMode != null) {
      await onSyncThemeMode!(mode);
      return;
    }
    lastSavedThemeMode = mode;
  }
}
