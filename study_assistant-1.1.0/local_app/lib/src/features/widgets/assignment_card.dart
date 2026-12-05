import '../../models/display_preferences.dart';
import 'dart:collection';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../../app/journal.dart';
import '../../app/journal_motion.dart';
import '../../models/assignment.dart';
import '../../models/local_coursework_state.dart';
import '../../services/assignment_query.dart';
import '../../services/coursework_deadline.dart';
import '../../services/deadline_urgency_policy.dart';
import '../../services/exam_schedule_presentation.dart';
import 'coursework_status_pill.dart';
import 'home_card_bar.dart';
import 'journal_bookmark_ribbon.dart';
import 'journal_buttons.dart';

class AssignmentCard extends StatelessWidget {
  const AssignmentCard(
      {super.key,
      required this.assignment,
      required this.now,
      required this.onTap,
      this.onOpenAssignment,
      this.onRequestLocalComplete,
      this.examSources = const [],
      this.displayIndex,
      this.courseworkEntry,
      this.opening = false,
      this.compact = false,
      this.countdown = false,
      this.showFullDeadline = true,
      this.showDivider = true,
      this.enableTapFeedback = true,
      this.inPinnedSection = false,
      this.homeTimelineBar = false,
      this.dragHandle,
      this.deadlinePending = false,
      this.hasDeadlineAlert = false,
      this.previewOnly = false,
      this.previewSaving = false,
      this.contentPadding = EdgeInsets.zero,
      this.onLongPress});
  final Assignment assignment;
  final List<Assignment> examSources;
  final AssignmentDisplayIndex? displayIndex;
  final LocalCourseworkEntry? courseworkEntry;
  final DateTime now;
  final VoidCallback onTap;
  final VoidCallback? onOpenAssignment;
  final VoidCallback? onRequestLocalComplete;
  final VoidCallback? onLongPress;
  final Widget? dragHandle;
  final EdgeInsetsGeometry contentPadding;
  final bool opening;
  final bool showFullDeadline,
      inPinnedSection,
      homeTimelineBar,
      showDivider,
      enableTapFeedback;
  final bool deadlinePending, hasDeadlineAlert, previewOnly, previewSaving;
  final bool compact, countdown;

  static final DateFormat _clockFormat = DateFormat('HH:mm');
  static final LinkedHashMap<
      (
        TextStyle,
        TextStyle,
        TextDirection,
        TextScaler,
        bool,
        bool,
      ),
      double> _railWidthCache = LinkedHashMap();

  static double _measureRailWidth(
    TextStyle style,
    TextStyle metaStyle,
    TextDirection direction,
    TextScaler scaler, {
    required bool inPinnedSection,
    bool showCountdown = false,
  }) {
    final key =
        (style, metaStyle, direction, scaler, inPinnedSection, showCountdown);
    final cached = _railWidthCache.remove(key);
    if (cached != null) {
      _railWidthCache[key] = cached;
      return cached;
    }
    double widthFor(String text, TextStyle s) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: s),
        textDirection: direction,
        textScaler: scaler,
      )..layout();
      final w = painter.width.ceilToDouble() + 4;
      painter.dispose();
      return w;
    }

    var width = widthFor('00:00', style);
    if (inPinnedSection) {
      final dateWidth = widthFor(
        '12/31',
        Journal.microBadge.copyWith(fontFamily: metaStyle.fontFamily),
      );
      if (dateWidth > width) width = dateWidth;
    }
    if (inPinnedSection || showCountdown) {
      final remWidth = widthFor(
        '剩23小时',
        Journal.micro.copyWith(fontFamily: metaStyle.fontFamily),
      );
      if (remWidth > width) width = remWidth;
    }
    if (_railWidthCache.length >= 8) {
      _railWidthCache.remove(_railWidthCache.keys.first);
    }
    _railWidthCache[key] = width;
    return width;
  }

  static double measureRailWidth(
    BuildContext context, {
    required bool inPinnedSection,
    bool showCountdown = false,
  }) {
    final journal = Journal.of(context);
    return _measureRailWidth(
      journal.time,
      journal.metadata,
      Directionality.of(context),
      MediaQuery.textScalerOf(context),
      inPinnedSection: inPinnedSection,
      showCountdown: showCountdown,
    );
  }

  static String _compactRemaining(DateTime deadline, DateTime now) {
    final diff = deadline.difference(now);
    if (diff.isNegative || diff.inMilliseconds <= 0) return '已逾期';
    if (diff < const Duration(minutes: 1)) return '剩1分';
    if (diff < const Duration(hours: 1)) return '剩${diff.inMinutes}分';
    if (diff < const Duration(hours: 24)) return '剩${diff.inHours}小时';
    final dayDiff = DisplayPreferences.beijingDayDiff(deadline, now);
    if (dayDiff <= 0) return '剩${diff.inHours}小时';
    if (dayDiff == 1) return '明天';
    if (dayDiff == 2) return '后天';
    return '剩$dayDiff天';
  }

  static String compactRemaining(DateTime deadline, DateTime now) =>
      _compactRemaining(deadline, now);

  static String examStateLabel(Assignment assignment, DateTime now) {
    final exam = assignment.exam!;
    final lifecycle = exam.lifecycle == 'cancelled'
        ? '已取消'
        : exam.lifecycle == 'ended' ||
                (exam.endTrusted &&
                    exam.endAt != null &&
                    !exam.endAt!.isAfter(now))
            ? '已结束'
            : exam.lifecycle == 'inProgress'
                ? '进行中'
                : exam.lifecycle == 'scheduled' ||
                        (exam.startTrusted &&
                            exam.startAt != null &&
                            exam.startAt!.isAfter(now))
                    ? '未开始'
                    : null;
    final personal = assignment.status == 'submitted'
        ? '已提交'
        : assignment.status == 'pending'
            ? lifecycle == '进行中'
                ? '待提交'
                : lifecycle == '未开始'
                    ? '待参加'
                    : '待完成'
            : const {
                'graded': '已批阅',
                'reviewing': '待批阅',
                'completed': '已完成',
                'returned': '已退回'
              }[assignment.status];
    return [
      exam.noticeOnly ? '考试通知' : '考试',
      if (lifecycle != null) lifecycle,
      if (personal != null) personal,
    ].join(' · ');
  }

  static List<String> examScheduleLines(Assignment assignment) {
    final exam = assignment.exam!;
    return [
      ...ExamSchedulePresentation.build(assignment).cardTimeLines,
      if (exam.durationMinutes != null && exam.durationMinutes! > 0)
        '时长 ${exam.durationMinutes} 分钟',
      if (exam.location.trim().isNotEmpty) '地点 ${exam.location.trim()}',
    ];
  }

  CourseworkPillTone _stateTone(
    Assignment a,
    AssignmentDeadlineBucket bucket, {
    bool hasManualDeadline = false,
  }) {
    if (a.isExam) return CourseworkPillTone.exam;
    if (a.isCompleted) return CourseworkPillTone.completed;
    if (bucket == AssignmentDeadlineBucket.unconfirmed ||
        a.status == 'unknown' ||
        (!hasManualDeadline && (!a.deadlineTrusted || a.deadlineReadFailed))) {
      return CourseworkPillTone.unconfirmed;
    }
    return CourseworkPillTone.neutral;
  }

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final a = assignment;
    final resolvedDeadline =
        a.isExam ? null : CourseworkDeadline.resolveEntry(a, courseworkEntry);
    final isManualDeadline = resolvedDeadline?.isManual == true;
    final d = a.isExam ? a.timelineAt : resolvedDeadline?.at;
    final bucket = a.isExam
        ? AssignmentQuery.timelineBucketAt(a, now)
        : CourseworkDeadline.bucketAt(a, now, entry: courseworkEntry);
    final overdue = bucket == AssignmentDeadlineBucket.overdue;
    final urgencyTier = inPinnedSection
        ? DeadlineUrgencyTier.none
        : DeadlineUrgencyPolicy.tierFor(
            deadlineAt: d,
            now: now,
            isCompleted: bucket == AssignmentDeadlineBucket.completed,
            isTrusted: a.isExam
                ? a.timelineTrusted &&
                    bucket == AssignmentDeadlineBucket.notExpiredWithDeadline
                : resolvedDeadline != null &&
                    bucket == AssignmentDeadlineBucket.notExpiredWithDeadline,
            isOverdue: overdue,
          );
    final Color? urgencyBarColor = homeTimelineBar
        ? homeCardBarColor(
            journal,
            tier: urgencyTier,
            active: bucket != AssignmentDeadlineBucket.completed &&
                !AssignmentQuery.isExamEnded(a, now),
            overdue: overdue && !inPinnedSection,
            isExam: a.isExam,
            isPinned: inPinnedSection,
          )
        : switch (urgencyTier) {
            DeadlineUrgencyTier.withinThreeDays => journal.urgencySoonBar,
            DeadlineUrgencyTier.withinTwoWeeks => journal.urgencyUpcomingBar,
            DeadlineUrgencyTier.none => null,
          };
    final today = d != null &&
        bucket != AssignmentDeadlineBucket.unconfirmed &&
        AssignmentQuery.dayKey(d) == AssignmentQuery.dayKey(now);
    final urgent = overdue
        ? '${isManualDeadline ? '手动截止已过' : '已逾期'}${now.difference(d!).inDays > 0 ? '${now.difference(d).inDays}天' : ''}'
        : showFullDeadline &&
                !a.isExam &&
                a.isPendingConfirmed &&
                resolvedDeadline != null &&
                today
            ? '今天截止'
            : null;
    const classroomLabel = '任务';
    final stateSemantic = a.isExam
        ? examStateLabel(a, now)
        : a.status == 'overdue' &&
                bucket == AssignmentDeadlineBucket.unconfirmed
            ? '状态或截止待确认'
            : a.isSupportedClassroomTask
                ? '$classroomLabel · ${a.statusLabel}'
                : a.statusLabel;
    final state = (!a.isExam &&
            !(a.status == 'overdue' &&
                bucket == AssignmentDeadlineBucket.unconfirmed) &&
            a.isSupportedClassroomTask)
        ? a.statusLabel
        : stateSemantic;
    final examSchedule = a.isExam
        ? ExamSchedulePresentation.build(a,
            records: examSources, index: displayIndex)
        : null;
    final estimatedEnd =
        inPinnedSection ? examSchedule?.estimatedOvernightEndLabel : null;
    final examLines = a.isExam
        ? <String>[
            if (estimatedEnd != null) '结束（按时长推算） $estimatedEnd',
            if (a.exam!.durationMinutes != null && a.exam!.durationMinutes! > 0)
              '时长 ${a.exam!.durationMinutes} 分钟',
            if (a.exam!.location.trim().isNotEmpty)
              '地点 ${a.exam!.location.trim()}',
          ]
        : const <String>[];
    final examSemantics = [
      ...?examSchedule?.detailTimeLines,
      if (examSchedule?.verificationNote != null)
        examSchedule!.verificationNote!,
      ...examLines,
    ].join('，');
    final startText = a.availableFromAt != null
        ? '开始 ${DateFormat('M月d日 HH:mm').format(AssignmentQuery.beijing(a.availableFromAt!))}'
        : (a.availableFromText?.trim().isNotEmpty == true
            ? '开始 ${a.availableFromText!.trim()}'
            : null);
    String withStart(String value) =>
        startText == null ? value : '$startText · $value';
    final beijingDeadline = d == null ? null : AssignmentQuery.beijing(d);
    final showCrossYear = (inPinnedSection || showFullDeadline) &&
        beijingDeadline != null &&
        beijingDeadline.year != AssignmentQuery.beijing(now).year;
    final deadlineDate = beijingDeadline == null
        ? ''
        : DateFormat(showCrossYear ? 'yyyy年M月d日 HH:mm' : 'M月d日 HH:mm')
            .format(beijingDeadline);
    final deadline = deadlinePending
        ? '正在确认截止时间'
        : isManualDeadline
            ? countdown && !inPinnedSection && !showFullDeadline
                ? '手动 ${DisplayPreferences.remaining(d!, now)} · 官方待确认'
                : '手动截止 $deadlineDate · 官方待确认'
            : a.deadlineReadFailed
                ? (a.deadlineAt == null
                    ? withStart('截止时间待确认')
                    : '截止 ${DateFormat((inPinnedSection || showFullDeadline) && AssignmentQuery.beijing(a.deadlineAt!).year != AssignmentQuery.beijing(now).year ? 'yyyy年M月d日 HH:mm' : 'M月d日 HH:mm').format(AssignmentQuery.beijing(a.deadlineAt!))} · ${a.deadlineLabel}')
                : bucket == AssignmentDeadlineBucket.unconfirmed &&
                        d == null &&
                        a.deadlineTrusted &&
                        !a.deadlineReadFailed
                    ? withStart('截止信息待确认')
                    : !a.deadlineTrusted
                        ? withStart(a.deadlineLabel)
                        : d == null
                            ? withStart('无截止日期')
                            : countdown && !inPinnedSection && !showFullDeadline
                                ? DisplayPreferences.remaining(d, now)
                                : '截止 $deadlineDate';
    final hasTime =
        d != null && (a.isExam ? a.timelineTrusted : resolvedDeadline != null);
    final clock = hasTime
        ? _clockFormat.format(AssignmentQuery.beijing(d))
        : examSchedule?.timeline?.clock ?? '';
    final railLabel = clock.isNotEmpty
        ? clock
        : bucket == AssignmentDeadlineBucket.confirmedNoDeadline
            ? '—'
            : '待定';
    final within24h = hasTime &&
        !overdue &&
        d.isAfter(now) &&
        d.difference(now) < const Duration(hours: 24);
    final railCountdown = !showFullDeadline &&
        !inPinnedSection &&
        countdown &&
        within24h &&
        !a.isExam &&
        !isManualDeadline;
    final railWidth = _measureRailWidth(
      journal.time,
      journal.metadata,
      Directionality.of(context),
      MediaQuery.textScalerOf(context),
      inPinnedSection: inPinnedSection,
      showCountdown: !showFullDeadline && !inPinnedSection && countdown,
    );
    final largeText = JournalLayout.isLargeText(context);
    final reduceMotion = JournalMotion.isReducedMotion(context);
    final compactLayout = compact && !largeText;
    final titleStyle =
        (compactLayout ? journal.cardTitleCompact : journal.cardTitleStandard)
            .copyWith(height: 1.34);
    final metaStyle = (compactLayout ? journal.metaCompact : journal.metadata)
        .copyWith(color: journal.subtle);
    final bodyGap = compactLayout ? 2.0 : 4.0;
    final pillRunGap = compactLayout ? 2.0 : 5.0;

    final stateTone =
        _stateTone(a, bucket, hasManualDeadline: isManualDeadline);
    final hasSpecialStatePill = stateTone != CourseworkPillTone.neutral;
    final highlightToday = today &&
        !overdue &&
        !a.isCompleted &&
        (a.isExam ? a.timelineTrusted : resolvedDeadline != null);
    final pinUrgent = inPinnedSection &&
        !overdue &&
        !a.isCompleted &&
        d != null &&
        (a.isExam ? a.timelineTrusted : resolvedDeadline != null) &&
        (today || d.difference(now) <= const Duration(hours: 48));
    final railTextColor = (highlightToday || pinUrgent)
        ? journal.accent
        : clock.isEmpty
            ? (railLabel == '待定' ? journal.ochre : journal.muted)
            : journal.ink;

    final rawHighlightPills = <Widget>[
      if (urgent != null)
        CourseworkStatusPill(
          label: urgent,
          tone: overdue
              ? CourseworkPillTone.overdue
              : CourseworkPillTone.urgentToday,
        ),
      if (state.isNotEmpty && hasSpecialStatePill)
        CourseworkStatusPill(
          label: state,
          tone: stateTone,
        ),
      if (previewOnly)
        CourseworkStatusPill(
          label: previewSaving ? '正在保存到本机' : '待保存预览',
          tone: CourseworkPillTone.unconfirmed,
          icon: Icons.sync_rounded,
        ),
      if (hasDeadlineAlert && !a.isCompleted)
        const CourseworkStatusPill(
          label: '时间变更',
          tone: CourseworkPillTone.urgentToday,
          icon: Icons.update_rounded,
        ),
      if (isManualDeadline)
        const CourseworkStatusPill(
          label: '手动',
          tone: CourseworkPillTone.neutral,
          icon: Icons.edit_calendar_rounded,
        ),
      if (a.isSupportedClassroomTask && !hasSpecialStatePill)
        const CourseworkStatusPill(
          label: classroomLabel,
          tone: CourseworkPillTone.todo,
        ),
    ];
    final highlightPills = rawHighlightPills.length <= 2
        ? rawHighlightPills
        : rawHighlightPills.sublist(0, 2);

    final extraLines = <Widget>[
      if (a.isExam) ...[
        if (clock.isEmpty || inPinnedSection || showFullDeadline)
          for (final line in examSchedule?.cardTimeLines ?? const <String>[])
            Text(line, style: metaStyle),
        if (examSchedule?.yearUnconfirmed == true)
          Text('年份待确认', style: metaStyle),
        for (final line in examLines) Text(line, style: metaStyle),
      ] else if (showFullDeadline ||
          inPinnedSection ||
          !hasTime ||
          isManualDeadline)
        Text(
          (inPinnedSection || (showFullDeadline && !overdue)) &&
                  countdown &&
                  hasTime
              ? '$deadline · ${DisplayPreferences.remaining(d, now)}'
              : deadline,
          style: !hasTime && railLabel == '待定'
              ? metaStyle.copyWith(
                  color: journal.ochre,
                  fontWeight: FontWeight.w600,
                )
              : metaStyle,
        ),
    ];

    final course = a.courseName.trim();
    final courseDot = journal.courseDotColor(a.courseKey ?? course);
    final hasCourse = course.isNotEmpty;
    final hasTitle = a.title.trim().isNotEmpty;
    final showPlainInlineState = state.isNotEmpty && !hasSpecialStatePill;
    final inlineState = Text(state, style: metaStyle);

    final onCardTap = previewOnly ? null : onTap;
    final openTooltip = previewOnly
        ? '保存后可打开'
        : opening
            ? '正在打开…'
            : a.isExam
                ? a.exam!.noticeOnly
                    ? '在学习通内查看考试通知'
                    : '在学习通内查看考试'
                : '在学习通内打开作业';
    final shortOpenLabel = previewOnly
        ? '待保存'
        : opening
            ? '正在打开…'
            : a.isExam
                ? '查看考试'
                : '打开作业';

    Widget buildLaunchControl() {
      final enabled = !previewOnly && !opening && onOpenAssignment != null;
      final iconWidget = opening && !reduceMotion
          ? SizedBox.square(
              dimension: 15,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: journal.ink,
              ),
            )
          : Icon(
              opening ? Icons.hourglass_top_rounded : Icons.open_in_new_rounded,
              size: 18,
              color: enabled ? journal.accent : journal.subtle,
            );

      if (largeText) {
        return Semantics(
          container: true,
          button: true,
          enabled: enabled,
          label: openTooltip,
          onTap: enabled ? onOpenAssignment : null,
          excludeSemantics: true,
          child: Tooltip(
            message: openTooltip,
            child: JournalPressableScale(
              enabled: enabled,
              pressScale: 0.92,
              child: OutlinedButton.icon(
                key: ValueKey('open-assignment-${a.id}'),
                onPressed: enabled ? onOpenAssignment : null,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  backgroundColor: journal.parchment,
                  side: BorderSide.none,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
                icon: iconWidget,
                label: ExcludeSemantics(
                  child: Text(
                    shortOpenLabel,
                    style: journal.metadata.copyWith(
                      color: enabled ? journal.ink : journal.muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }

      return Semantics(
        container: true,
        button: true,
        enabled: enabled,
        label: openTooltip,
        onTap: enabled ? onOpenAssignment : null,
        excludeSemantics: true,
        child: JournalPressableScale(
          enabled: enabled,
          pressScale: 0.92,
          child: IconButton(
            key: ValueKey('open-assignment-${a.id}'),
            tooltip: openTooltip,
            onPressed: enabled ? onOpenAssignment : null,
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            padding: EdgeInsets.zero,
            icon: SizedBox.square(
              dimension: 32,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: enabled ? journal.sage : journal.parchment,
                  shape: BoxShape.circle,
                ),
                child: Center(child: iconWidget),
              ),
            ),
          ),
        ),
      );
    }

    final verticalPad = compact ? 5.0 : 12.0;
    final leftRailWidth = (!largeText && onRequestLocalComplete != null)
        ? math.max(railWidth, 48.0)
        : railWidth;
    const railGap = 10.0;
    final contentLeftInset = leftRailWidth + railGap;
    final resolvedPadding = contentPadding.resolve(Directionality.of(context));
    final hasInlineLaunch = onOpenAssignment != null && !largeText;
    final hasInlineDrag = dragHandle != null && !largeText;
    final hasTrailing = hasInlineLaunch || hasInlineDrag;
    final dragRightInset = hasInlineDrag ? 8.0 : 2.0;
    final rowPadding = hasTrailing
        ? resolvedPadding.copyWith(
            right: resolvedPadding.right < dragRightInset
                ? resolvedPadding.right
                : dragRightInset,
          )
        : resolvedPadding;

    Widget? buildLocalCompleteControl() {
      if (onRequestLocalComplete == null) return null;
      final enabled = !previewOnly;
      final tip = previewOnly ? '保存后可标记' : '标记为本机已完成（仅保存本机）';
      final semanticLabel = '将 ${a.title} 标记为本机已完成';
      if (largeText) {
        return Semantics(
          container: true,
          button: true,
          enabled: enabled,
          label: semanticLabel,
          onTap: enabled ? onRequestLocalComplete : null,
          excludeSemantics: true,
          child: Tooltip(
            message: tip,
            child: JournalPressableScale(
              enabled: enabled,
              pressScale: 0.92,
              child: OutlinedButton.icon(
                key: ValueKey('local-complete-assignment-${a.id}'),
                onPressed: enabled ? onRequestLocalComplete : null,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  backgroundColor: journal.parchment,
                  side: BorderSide.none,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
                icon: Icon(
                  Icons.check_box_outline_blank_rounded,
                  size: 17,
                  color: enabled ? journal.ink : journal.muted,
                ),
                label: ExcludeSemantics(
                  child: Text(
                    '本机已完成',
                    style: journal.metadata.copyWith(
                      color: enabled ? journal.ink : journal.muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }
      return Semantics(
        container: true,
        button: true,
        enabled: enabled,
        label: semanticLabel,
        onTap: enabled ? onRequestLocalComplete : null,
        excludeSemantics: true,
        child: Tooltip(
          message: tip,
          child: JournalPressableScale(
            enabled: enabled,
            pressScale: 0.92,
            child: IconButton(
              key: ValueKey('local-complete-assignment-${a.id}'),
              onPressed: enabled ? onRequestLocalComplete : null,
              enableFeedback: false,
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              padding: EdgeInsets.zero,
              alignment: const Alignment(0, 0.25),
              icon: Icon(
                Icons.check_box_outline_blank_rounded,
                size: 19,
                color: enabled ? journal.muted : journal.ruleStrong,
              ),
            ),
          ),
        ),
      );
    }

    Widget buildPinnedRail() {
      if (d == null || !hasTime) {
        return Text(
          railLabel,
          style: (clock.isEmpty ? journal.label : journal.time).copyWith(
            color: railTextColor,
            fontWeight: clock.isEmpty ? FontWeight.w500 : FontWeight.w600,
          ),
        );
      }
      final beijingD = AssignmentQuery.beijing(d);
      final todayDay = AssignmentQuery.dayKey(now);
      final tomorrowDay =
          DateTime(todayDay.year, todayDay.month, todayDay.day + 1);
      final dueDay = AssignmentQuery.dayKey(d);
      final dateLabel = dueDay == todayDay
          ? '今天'
          : dueDay == tomorrowDay
              ? '明天'
              : '${beijingD.month}/${beijingD.day}';
      final remLabel = overdue
          ? (isManualDeadline ? '手动已过' : '已逾期')
          : _compactRemaining(d, now);
      final dateColor = pinUrgent ? journal.accent : journal.subtle;
      final clockColor = pinUrgent ? journal.accent : journal.ink;
      final remColor = pinUrgent ? journal.accent : journal.subtle;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            dateLabel,
            style: journal.microBadge.copyWith(
              color: dateColor,
              height: 1.22,
              fontWeight: pinUrgent ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
          Text(
            clock,
            style: journal.time.copyWith(
              color: clockColor,
              fontWeight: FontWeight.w600,
              height: 1.22,
            ),
          ),
          if (remLabel != dateLabel)
            Text(
              remLabel,
              style: journal.micro.copyWith(
                color: remColor,
                height: 1.22,
              ),
            ),
        ],
      );
    }

    final bodyColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasTitle)
          Text(
            a.title.trim(),
            maxLines: largeText ? null : (compactLayout ? 1 : 2),
            overflow: largeText ? null : TextOverflow.ellipsis,
            style: titleStyle,
          )
        else if (hasCourse)
          JournalCourseLabel(
            color: courseDot,
            label: Text(
              course,
              maxLines: largeText ? null : (compactLayout ? 1 : 2),
              overflow: largeText ? null : TextOverflow.ellipsis,
              style: titleStyle,
            ),
          ),
        if (!largeText && hasTitle && hasCourse && showPlainInlineState) ...[
          SizedBox(height: bodyGap),
          _CourseStateLine(
            course: course,
            courseDot: courseDot,
            state: inlineState,
            style: metaStyle,
          ),
          if (highlightPills.isNotEmpty) ...[
            SizedBox(height: pillRunGap),
            Wrap(
              spacing: 6,
              runSpacing: pillRunGap,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: highlightPills,
            ),
          ],
        ] else ...[
          if ((hasTitle && hasCourse) || showPlainInlineState) ...[
            SizedBox(height: bodyGap),
            Wrap(
              spacing: 5,
              runSpacing: compactLayout ? 2 : 3,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (hasTitle && hasCourse)
                  JournalCourseLabel(
                    color: courseDot,
                    label: Text(course, style: metaStyle),
                  ),
                if (hasTitle && hasCourse && showPlainInlineState)
                  Text(
                    '·',
                    style: metaStyle,
                  ),
                if (showPlainInlineState) inlineState,
                if (highlightPills.isNotEmpty && !hasSpecialStatePill)
                  ...highlightPills,
              ],
            ),
          ],
          if (highlightPills.isNotEmpty &&
              (hasSpecialStatePill ||
                  (!hasCourse && !showPlainInlineState))) ...[
            SizedBox(height: pillRunGap),
            Wrap(
              spacing: 6,
              runSpacing: pillRunGap,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: highlightPills,
            ),
          ],
        ],
        if (extraLines.isNotEmpty) ...[
          SizedBox(height: bodyGap),
          ...extraLines,
        ],
      ],
    );

    Widget buildRailWidget() {
      if (deadlinePending && !a.isExam) {
        return Align(
          alignment: Alignment.centerLeft,
          child: reduceMotion
              ? Icon(
                  Icons.hourglass_top_rounded,
                  size: 16,
                  color: journal.ochre,
                  semanticLabel: '正在确认截止时间',
                )
              : SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: journal.ochre,
                    semanticsLabel: '正在确认截止时间',
                  ),
                ),
        );
      }
      if (inPinnedSection) return buildPinnedRail();
      if (railCountdown) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              railLabel,
              style: journal.time.copyWith(
                color: railTextColor,
                fontWeight: FontWeight.w600,
                height: 1.22,
              ),
            ),
            Text(
              _compactRemaining(d, now),
              style: journal.micro.copyWith(
                height: 1.22,
                color: highlightToday ? journal.accent : journal.subtle,
              ),
            ),
          ],
        );
      }
      return Text(
        railLabel,
        style: (clock.isEmpty ? journal.label : journal.time).copyWith(
          color: railTextColor,
          fontWeight: clock.isEmpty ? FontWeight.w500 : FontWeight.w600,
        ),
      );
    }

    final localCompleteInline = largeText ? null : buildLocalCompleteControl();
    final localCompleteWrap = largeText ? buildLocalCompleteControl() : null;

    final deadlineSemantic = a.isExam
        ? '$examSemantics${a.exam!.startTrusted || a.exam!.endTrusted ? '，北京时间' : ''}'
        : isManualDeadline
            ? (hasTime
                ? '手动截止 $deadlineDate，官方待确认${countdown ? '，${DisplayPreferences.remaining(d, now)}' : ''}'
                : '手动截止，官方待确认')
            : hasTime
                ? '截止 $deadlineDate${countdown ? '，${DisplayPreferences.remaining(d, now)}' : ''}'
                : deadline;
    final cardSemanticsLabel = [
      a.title,
      a.courseName,
      stateSemantic,
      if (previewOnly) previewSaving ? '正在保存到本机' : '待保存预览',
      if (hasDeadlineAlert && !a.isCompleted) '时间变更',
      if (urgent != null) urgent,
      deadlineSemantic,
    ].join('，');

    Widget buildCardTapSurface(Widget inner) => Semantics(
          button: onCardTap != null,
          onTap: onCardTap,
          onLongPress: previewOnly ? null : onLongPress,
          onLongPressHint:
              !previewOnly && onLongPress != null ? '打开更多操作菜单' : null,
          label: cardSemanticsLabel,
          excludeSemantics: true,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              enableFeedback: enableTapFeedback,
              onTap: onCardTap,
              onLongPress: previewOnly ? null : onLongPress,
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: verticalPad),
                child: inner,
              ),
            ),
          ),
        );

    return Stack(
      children: [
        JournalBookmarkRibbon(
          ribbonKey: ValueKey('assignment-urgency-bar-${a.id}'),
          color: urgencyBarColor,
          compact: compact,
        ),
        Padding(
          padding: rowPadding,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: hasTrailing || localCompleteInline != null ? 48 : 0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (localCompleteInline != null) ...[
                      Padding(
                        padding: EdgeInsets.only(bottom: verticalPad),
                        child: SizedBox(
                          width: leftRailWidth,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              localCompleteInline,
                              buildRailWidget(),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: railGap),
                      Expanded(child: buildCardTapSurface(bodyColumn)),
                    ] else
                      Expanded(
                        child: buildCardTapSurface(
                          largeText
                              ? Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    buildRailWidget(),
                                    SizedBox(height: bodyGap),
                                    bodyColumn,
                                  ],
                                )
                              : Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(
                                      width: railWidth,
                                      child: buildRailWidget(),
                                    ),
                                    const SizedBox(width: railGap),
                                    Expanded(child: bodyColumn),
                                  ],
                                ),
                        ),
                      ),
                    if (hasTrailing)
                      Padding(
                        padding: EdgeInsets.only(
                          top: compact ? 0 : 2,
                          left: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (hasInlineLaunch) buildLaunchControl(),
                            if (hasInlineDrag) dragHandle!,
                          ],
                        ),
                      ),
                  ],
                ),
                if ((localCompleteWrap != null ||
                        onOpenAssignment != null ||
                        dragHandle != null) &&
                    largeText)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (localCompleteWrap != null) localCompleteWrap,
                        if (onOpenAssignment != null) buildLaunchControl(),
                        if (dragHandle != null) dragHandle!,
                      ],
                    ),
                  ),
                if (showDivider) ...[
                  SizedBox(
                    key: ValueKey('assignment-card-gap-${a.id}'),
                    height: compact ? 0 : 4,
                  ),
                  Padding(
                    padding:
                        EdgeInsets.only(left: largeText ? 0 : contentLeftInset),
                    child: Divider(
                      height: 1,
                      thickness: 0.8,
                      color: journal.rule,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CourseStateLine extends StatelessWidget {
  const _CourseStateLine({
    required this.course,
    required this.courseDot,
    required this.state,
    required this.style,
  });

  static final RegExp _trailingPunctuation = RegExp(r'[（(\[【《「『·\-—\s]+$');
  static const int _maxCacheEntries = 128;
  static final Map<Object, ({bool wrap, String displayCourse})> _layoutCache =
      <Object, ({bool wrap, String displayCourse})>{};

  final String course;
  final Color courseDot;
  final Text state;
  final TextStyle style;

  ({bool wrap, String displayCourse}) _resolveLayout({
    required String stateText,
    required double maxWidth,
    required TextScaler scaler,
    required TextDirection direction,
  }) {
    final widthKey = maxWidth.isFinite ? (maxWidth * 2).floor() : -1;
    final key = (
      course,
      stateText,
      widthKey,
      scaler.scale(14.0),
      direction,
      style.fontFamily,
      style.fontSize,
      style.fontWeight,
      style.letterSpacing,
    );
    final cached = _layoutCache.remove(key);
    if (cached != null) {
      _layoutCache[key] = cached;
      return cached;
    }

    double measure(String text) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        maxLines: 1,
        textDirection: direction,
        textScaler: scaler,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final dotWidth = measure('·');
    final stateWidth = measure(stateText);
    final available = maxWidth -
        dotWidth -
        stateWidth -
        10.0 -
        JournalCourseLabel.leadingWidth;
    final ({bool wrap, String displayCourse}) result;
    if (available < measure('…') + 1.0) {
      result = (wrap: true, displayCourse: course);
    } else {
      var displayCourse = course;
      if (measure(course) > available - 0.5) {
        final runes = course.runes.toList();
        final fitWidth = (available - 1.0).clamp(0.0, available);
        var low = 1;
        var high = runes.length;
        var best = 0;
        while (low <= high) {
          final mid = (low + high) ~/ 2;
          final candidate = '${String.fromCharCodes(runes.take(mid))}…';
          if (measure(candidate) <= fitWidth) {
            best = mid;
            low = mid + 1;
          } else {
            high = mid - 1;
          }
        }
        final raw = String.fromCharCodes(runes.take(best)).trimRight();
        final trimmed = raw.replaceFirst(_trailingPunctuation, '');
        displayCourse = '$trimmed…';
      }
      result = (wrap: false, displayCourse: displayCourse);
    }

    if (_layoutCache.length >= _maxCacheEntries) {
      _layoutCache.remove(_layoutCache.keys.first);
    }
    _layoutCache[key] = result;
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final stateText = state.data ?? state.textSpan!.toPlainText();

    return LayoutBuilder(
      builder: (context, constraints) {
        final resolved = _resolveLayout(
          stateText: stateText,
          maxWidth: constraints.maxWidth,
          scaler: scaler,
          direction: direction,
        );
        if (resolved.wrap) {
          return Wrap(
            spacing: 5,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              JournalCourseLabel(
                color: courseDot,
                label: Text(course, style: style),
              ),
              Text('·', style: style),
              state,
            ],
          );
        }

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: JournalCourseLabel(
                color: courseDot,
                label: Text(
                  resolved.displayCourse,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
            ),
            const SizedBox(width: 5),
            Text('·', style: style),
            const SizedBox(width: 5),
            state,
          ],
        );
      },
    );
  }
}
