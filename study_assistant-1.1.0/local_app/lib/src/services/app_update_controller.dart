import 'package:journal_data/journal_data.dart';

import '../domain/update/app_update_controller.dart' as domain;
import '../local/shared_prefs_device_settings_repository.dart';

export '../domain/update/app_update_controller.dart' hide AppUpdateController;

/// Transitional compatibility wrapper injecting default
/// [SharedPrefsDeviceSettingsRepository] until callers migrate directly to
/// [domain.AppUpdateController] in `C3.5`.
class AppUpdateController extends domain.AppUpdateController {
  AppUpdateController({
    super.service,
    super.links,
    DeviceSettingsAndFenceRepository? deviceSettingsRepository,
  }) : super(
         deviceSettingsRepository:
             deviceSettingsRepository ??
             const SharedPrefsDeviceSettingsRepository(),
       );
}
