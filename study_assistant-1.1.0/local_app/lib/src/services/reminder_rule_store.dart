import 'package:journal_core/journal_core.dart';

import '../local/reminder_and_background_prefs_codec.dart';

export 'package:journal_core/journal_core.dart'
    show ReminderFrequencyPreset, ReminderRulePolicy;

class ReminderRuleStore {
  static const defaultOffsetsMinutes = ReminderRulePolicy.defaultOffsetsMinutes;

  static ReminderFrequencyPreset? matchPreset(Iterable<int> offsets) =>
      ReminderRulePolicy.matchPreset(offsets);

  Future<List<int>> loadOffsetsMinutes() =>
      ReminderAndBackgroundPrefsCodec.loadOffsetsMinutesUnlocked();

  Future<List<int>> saveOffsetsMinutes(List<int> offsetsMinutes) =>
      ReminderAndBackgroundPrefsCodec.saveOffsetsMinutesUnlocked(
        offsetsMinutes,
      );

  Future<void> clear() =>
      ReminderAndBackgroundPrefsCodec.clearOffsetsUnlocked();

  static List<int> normalizeOffsets(List<int>? offsetsMinutes) =>
      ReminderRulePolicy.normalizeOffsets(offsetsMinutes);

  /// Reading old data must not rewrite or discard rules that predate the
  /// current input limits. The user can review them explicitly in settings.
  static List<int> normalizeStoredOffsets(List<int>? offsetsMinutes) =>
      ReminderRulePolicy.normalizeStoredOffsets(offsetsMinutes);

  static bool requiresReview(List<int> offsetsMinutes) =>
      ReminderRulePolicy.requiresReview(offsetsMinutes);
}
