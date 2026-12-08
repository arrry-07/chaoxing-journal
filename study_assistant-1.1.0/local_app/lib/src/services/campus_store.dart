import 'package:journal_data/journal_data.dart';

import '../domain/campus/campus_controller.dart';
import '../local/shared_prefs_campus_cache_repository.dart';

export '../domain/campus/campus_controller.dart';

/// Transitional compatibility wrapper injecting default
/// [SharedPrefsCampusCacheRepository] until callers migrate directly to
/// [CampusController] in `C3.5`.
class CampusStore extends CampusController {
  CampusStore({
    super.credentials,
    CampusCacheRepository? cacheRepository,
    super.createHttp,
    super.writeNotifications,
    super.clock,
  }) : super(
         cacheRepository:
             cacheRepository ?? const SharedPrefsCampusCacheRepository(),
       );
}
