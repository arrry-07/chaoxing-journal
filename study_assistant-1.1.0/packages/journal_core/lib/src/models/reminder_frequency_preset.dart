import 'reminder_rule_limits.dart';

enum ReminderFrequencyPreset {
  gentle(label: '温和', description: '提前 1 天、3 小时', offsetsMinutes: [1440, 180]),
  recommended(
    label: '推荐冲刺',
    description: '提前 1 天、12 / 6 / 3 / 1 小时与 30 分钟',
    offsetsMinutes: [1440, 720, 360, 180, 60, 30],
  ),
  intensive(
    label: '紧急截止',
    description: '提前 2 天、1 天、12 / 6 / 2 / 1 小时与 30 分钟',
    offsetsMinutes: [2880, 1440, 720, 360, 120, 60, 30],
  );

  const ReminderFrequencyPreset({
    required this.label,
    required this.description,
    required this.offsetsMinutes,
  });

  final String label;
  final String description;
  final List<int> offsetsMinutes;
}

abstract final class ReminderRulePolicy {
  static const defaultOffsetsMinutes = [1440, 720, 360, 180, 60, 30];

  static ReminderFrequencyPreset? matchPreset(Iterable<int> offsets) {
    final normalized = offsets.where((item) => item > 0).toSet();
    if (normalized.isEmpty ||
        offsets.any(
          (item) => item < 1 || item > ReminderRuleLimits.maxOffsetMinutes,
        )) {
      return null;
    }
    for (final preset in ReminderFrequencyPreset.values) {
      final target = preset.offsetsMinutes.toSet();
      if (normalized.length == target.length &&
          normalized.every(target.contains)) {
        return preset;
      }
    }
    return null;
  }

  static List<int> normalizeOffsets(List<int>? offsetsMinutes) {
    final values =
        (offsetsMinutes == null || offsetsMinutes.isEmpty
                ? defaultOffsetsMinutes
                : offsetsMinutes)
            .where(
              (item) => item > 0 && item <= ReminderRuleLimits.maxOffsetMinutes,
            )
            .toSet()
            .toList()
          ..sort((a, b) => b.compareTo(a));
    return values;
  }

  /// Reading old data must not rewrite or discard rules that predate the
  /// current input limits. The user can review them explicitly in settings.
  static List<int> normalizeStoredOffsets(List<int>? offsetsMinutes) {
    final values =
        (offsetsMinutes == null || offsetsMinutes.isEmpty
                ? defaultOffsetsMinutes
                : offsetsMinutes)
            .where((item) => item > 0)
            .toSet()
            .toList()
          ..sort((a, b) => b.compareTo(a));
    return values;
  }

  static bool requiresReview(List<int> offsetsMinutes) =>
      offsetsMinutes.length > ReminderRuleLimits.maxRuleCount ||
      offsetsMinutes.any(
        (item) => item < 1 || item > ReminderRuleLimits.maxOffsetMinutes,
      );
}
