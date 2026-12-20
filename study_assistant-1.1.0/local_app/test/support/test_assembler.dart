import 'package:campus_client/campus_client.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/bootstrap/journal_bootstrap.dart';
import 'package:study_assistant_mobile/src/domain/campus/campus_controller.dart';
import 'package:study_assistant_mobile/src/domain/cloud_sync/cloud_sync_controller.dart';
import 'package:study_assistant_mobile/src/domain/personal/personal_controller.dart';
import 'package:study_assistant_mobile/src/domain/reminders/reminder_controller.dart';
import 'package:study_assistant_mobile/src/domain/serial_operation_queue.dart';
import 'package:study_assistant_mobile/src/domain/session/session_controller.dart';
import 'package:study_assistant_mobile/src/domain/sync/sync_controller.dart';
import 'package:study_assistant_mobile/src/domain/update/app_update_controller.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/local/native_shared_prefs_adapter.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_campus_cache_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_device_settings_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_notification_ledger_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_personal_state_direct_writes_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_reminder_settings_direct_writes_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_sync_metadata_repository.dart';
import 'package:study_assistant_mobile/src/platform/campus_credential_store.dart';
import 'package:study_assistant_mobile/src/services/app_log_recorder.dart';
import 'package:study_assistant_mobile/src/services/app_update_service.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';
import 'package:study_assistant_mobile/src/services/backup_service.dart';
import 'package:study_assistant_mobile/src/services/cloud_sync_transport.dart';
import 'package:study_assistant_mobile/src/services/external_link_service.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/manual_attachment_service.dart';
import 'package:study_assistant_mobile/src/services/personal_file_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

import 'fakes/test_fakes.dart';

export 'package:journal_data/journal_data.dart'
    show CampusLocalSnapshot, NotificationScheduleJournal;
export 'package:study_assistant_mobile/src/bootstrap/journal_bootstrap.dart'
    show
        JournalControllers,
        LocalJournalAssembly,
        assembleLocalJournalControllers,
        createLocalAppUpdateController,
        createLocalCampusController,
        createLocalJournalControllers;
export 'package:study_assistant_mobile/src/domain/campus/campus_controller.dart';
export 'package:study_assistant_mobile/src/domain/scope/journal_scope.dart';
export 'package:study_assistant_mobile/src/domain/update/app_update_controller.dart';
export 'package:study_assistant_mobile/src/services/app_log_recorder.dart';
export 'package:study_assistant_mobile/src/services/app_update_service.dart';
export 'fake_journal_scope.dart';
export 'fakes/test_fakes.dart';
part 'test_storage_seeder.dart';
part 'journal_test_harness.dart';
