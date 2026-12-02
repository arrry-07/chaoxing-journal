import 'dart:convert';
import '../services/assignment_query.dart';
import 'assignment.dart';
import 'local_coursework_state.dart';

enum WidgetRange { all, today, week }

enum JournalThemeMode {
  system('跟随系统'),
  light('浅色'),
  dark('深色');

  const JournalThemeMode(this.label);
  final String label;
}

enum ClawdVisibilityMode {
  allPrimaryTabs('全部主页面'),
  homeOnly('仅首页'),
  off('关闭');

  const ClawdVisibilityMode(this.label);
  final String label;
}

enum FontChoice {
  wenkai('霞鹜文楷'),
  system('系统字体');

  const FontChoice(this.label);
  final String label;
}

class DisplayPreferences {
  const DisplayPreferences({
    this.compact = false,
    this.countdown = false,
    this.widgetRange = WidgetRange.all,
    this.themeMode = JournalThemeMode.system,
    this.soundEnabled = true,
    this.hapticsEnabled = true,
    this.clawdVisibility = ClawdVisibilityMode.allPrimaryTabs,
    this.fontChoice = FontChoice.wenkai,
  });
  final bool compact, countdown;
  final WidgetRange widgetRange;
  final JournalThemeMode themeMode;
  final bool soundEnabled, hapticsEnabled;
  final ClawdVisibilityMode clawdVisibility;
  final FontChoice fontChoice;

  bool get showPixelBuddy => clawdVisibility != ClawdVisibilityMode.off;

  bool get showClawdOnSecondaryTabs =>
      clawdVisibility == ClawdVisibilityMode.allPrimaryTabs;

  DisplayPreferences copyWith({
    bool? compact,
    bool? countdown,
    WidgetRange? widgetRange,
    JournalThemeMode? themeMode,
    bool? soundEnabled,
    bool? hapticsEnabled,
    ClawdVisibilityMode? clawdVisibility,
    bool? showPixelBuddy,
    FontChoice? fontChoice,
  }) =>
      DisplayPreferences(
        compact: compact ?? this.compact,
        countdown: countdown ?? this.countdown,
        widgetRange: widgetRange ?? this.widgetRange,
        themeMode: themeMode ?? this.themeMode,
        soundEnabled: soundEnabled ?? this.soundEnabled,
        hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
        fontChoice: fontChoice ?? this.fontChoice,
        clawdVisibility: clawdVisibility ??
            (showPixelBuddy == null
                ? this.clawdVisibility
                : (showPixelBuddy
                    ? ClawdVisibilityMode.allPrimaryTabs
                    : ClawdVisibilityMode.off)),
      );

  String encode() => jsonEncode({
        'compact': compact,
        'countdown': countdown,
        'range': widgetRange.name,
        'themeMode': themeMode.name,
        'sound': soundEnabled,
        'haptics': hapticsEnabled,
        'fontChoice': fontChoice.name,
        'pixelBuddy': switch (clawdVisibility) {
          ClawdVisibilityMode.allPrimaryTabs => 'all',
          ClawdVisibilityMode.homeOnly => 'homeOnly',
          ClawdVisibilityMode.off => 'off',
        },
      });

  static ClawdVisibilityMode _decodeClawdVisibility(Object? raw) {
    if (raw == false || raw == 'off') return ClawdVisibilityMode.off;
    if (raw == 'homeOnly') return ClawdVisibilityMode.homeOnly;
    return ClawdVisibilityMode.allPrimaryTabs;
  }

  /// Missing, empty and unknown values fall back to WenKai so data written
  /// by a newer or older build still opens safely.
  static FontChoice _decodeFontChoice(Object? raw) =>
      raw == FontChoice.system.name ? FontChoice.system : FontChoice.wenkai;

  factory DisplayPreferences.decode(String? raw) {
    try {
      final j = jsonDecode(raw ?? '{}') as Map<String, dynamic>;
      return DisplayPreferences(
        compact: j['compact'] == true,
        countdown: j['countdown'] == true,
        widgetRange: WidgetRange.values.firstWhere(
          (r) => r.name == j['range'],
          orElse: () => WidgetRange.all,
        ),
        themeMode: JournalThemeMode.values.firstWhere(
          (mode) => mode.name == j['themeMode'],
          orElse: () => JournalThemeMode.system,
        ),
        soundEnabled: j['sound'] != false,
        hapticsEnabled: j['haptics'] != false,
        clawdVisibility: _decodeClawdVisibility(j['pixelBuddy']),
        fontChoice: _decodeFontChoice(j['fontChoice']),
      );
    } catch (_) {
      return const DisplayPreferences();
    }
  }

  List<Assignment> forWidget(
    List<Assignment> items,
    DateTime now, {
    LocalCourseworkState coursework = const LocalCourseworkState.empty(),
  }) {
    final display =
        AssignmentQuery.currentDisplay(items, now, coursework: coursework);
    if (widgetRange == WidgetRange.all) return display;
    final today = AssignmentQuery.dayKey(now);
    final days = widgetRange == WidgetRange.today ? 1 : 7;
    final end = DateTime(today.year, today.month, today.day + days);
    return display.where((a) {
      final timelineAt = a.isExam
          ? a.timelineAt
          : AssignmentQuery.effectiveDeadline(a, coursework: coursework)?.at;
      if (AssignmentQuery.timelineBucketAt(a, now, coursework: coursework) !=
              AssignmentDeadlineBucket.notExpiredWithDeadline ||
          timelineAt == null) {
        return false;
      }
      final startDay = AssignmentQuery.dayKey(timelineAt);
      if (!startDay.isBefore(end)) return false;
      if (!startDay.isBefore(today)) return true;
      if (!a.isExam) return false;

      // currentDisplay excludes ended and cancelled exams before range filtering.
      final exam = a.exam!;
      final endAt = exam.endAt;
      if (exam.endTrusted && endAt != null) return endAt.isAfter(now);
      if (exam.lifecycle == 'inProgress') return true;
      final duration = exam.durationMinutes;
      return duration != null &&
          duration > 0 &&
          timelineAt.add(Duration(minutes: duration)).isAfter(now);
    }).toList();
  }

  static int beijingDayDiff(DateTime deadline, DateTime now) {
    final today = AssignmentQuery.beijing(now);
    final due = AssignmentQuery.beijing(deadline);
    return DateTime.utc(due.year, due.month, due.day)
        .difference(DateTime.utc(today.year, today.month, today.day))
        .inDays;
  }

  static String remaining(DateTime deadline, DateTime now) {
    final diff = deadline.difference(now);
    if (diff.isNegative || diff.inMilliseconds <= 0) return '已截止';
    if (diff < const Duration(minutes: 1)) return '剩余1分钟';
    if (diff < const Duration(hours: 1)) return '剩余${diff.inMinutes}分钟';
    if (diff < const Duration(hours: 24)) return '剩余${diff.inHours}小时';
    final dayDiff = beijingDayDiff(deadline, now);
    if (dayDiff <= 0) return '剩余${diff.inHours}小时';
    if (dayDiff == 1) return '明天';
    if (dayDiff == 2) return '后天';
    return '剩余$dayDiff天';
  }
}
