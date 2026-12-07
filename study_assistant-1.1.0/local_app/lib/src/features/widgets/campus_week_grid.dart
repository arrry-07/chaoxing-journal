import 'dart:math' show max, min;

import 'package:flutter/material.dart';

import '../../app/journal.dart';
import 'package:journal_core/journal_core.dart';
import 'journal_grouped_card.dart';
import 'journal_modal_sheet.dart';

/// Monday-first week timetable grid with fixed CSUST period/time axis and
/// color-coded course blocks.
class CampusWeekGrid extends StatelessWidget {
  const CampusWeekGrid({
    super.key,
    required this.schedule,
    required this.week,
    required this.maxWeek,
    required this.currentWeek,
    required this.showWeekend,
    required this.semesters,
    required this.activeSemester,
    required this.experiments,
    required this.now,
    required this.onWeekChanged,
    required this.onPickWeek,
    required this.onToggleWeekend,
    required this.onPickSemester,
    required this.onTapMeeting,
    required this.onTapExperiment,
  });

  static const _maxSlotCount = 16;

  static const periodStarts = <String>[
    '08:00',
    '08:55',
    '10:10',
    '11:05',
    '14:00',
    '14:55',
    '16:10',
    '17:05',
    '19:30',
    '20:25',
    '21:20',
    '22:15',
  ];

  static const _periodStartMinutes = <int>[
    480,
    535,
    610,
    665,
    840,
    895,
    970,
    1025,
    1170,
    1225,
    1280,
    1335,
  ];

  final CampusDataset schedule;
  final int week;
  final int maxWeek;
  final int? currentWeek;
  final bool showWeekend;
  final List<String> semesters;
  final String? activeSemester;
  final List<CampusEntry> experiments;
  final DateTime now;
  final ValueChanged<int> onWeekChanged;
  final VoidCallback onPickWeek;
  final VoidCallback onToggleWeekend;
  final VoidCallback? onPickSemester;
  final ValueChanged<CampusMeeting> onTapMeeting;
  final ValueChanged<CampusEntry> onTapExperiment;

  static int? _periodForMinutes(int minutes) {
    for (var i = 0; i < _periodStartMinutes.length; i++) {
      final start = _periodStartMinutes[i];
      if (minutes >= start - 20 && minutes <= start + 45) return i + 1;
    }
    return null;
  }

  static bool hasWeekendActivity(
    CampusDataset schedule,
    int week,
    List<CampusEntry> experiments,
  ) {
    final meetingOnWeekend = schedule.meetings.any(
      (m) => m.weeks.contains(week) && (m.weekday == 6 || m.weekday == 7),
    );
    if (meetingOnWeekend) return true;
    for (final event in experiments) {
      final start = event.startAt;
      if (start == null) continue;
      if (schedule.weekAt(start) == week) {
        final wd = BeijingTime.wallClock(start).weekday;
        if (wd == 6 || wd == 7) return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final todayWall = BeijingTime.wallClock(now);
    final firstDay = schedule.firstDay;
    final weekStart = firstDay == null
        ? null
        : BeijingTime.wallClock(firstDay).add(Duration(days: (week - 1) * 7));
    final sundayFirstWeek =
        weekStart != null && weekStart.weekday == DateTime.sunday;
    final days = showWeekend
        ? (sundayFirstWeek
              ? const [7, 1, 2, 3, 4, 5, 6]
              : const [1, 2, 3, 4, 5, 6, 7])
        : const [1, 2, 3, 4, 5];
    final weekMeetings = schedule.meetings
        .where(
          (m) => m.weeks.contains(week) && m.weekday >= 1 && m.weekday <= 7,
        )
        .toList();

    final placedExperiments =
        <({CampusEntry entry, int weekday, int firstPeriod, int lastPeriod})>[];
    final unplacedExperiments = <CampusEntry>[];
    for (final event in experiments) {
      final start = event.startAt;
      if (start == null || schedule.weekAt(start) != week) continue;
      final wall = BeijingTime.wallClock(start);
      final first = _periodForMinutes(wall.hour * 60 + wall.minute);
      if (first == null) {
        unplacedExperiments.add(event);
        continue;
      }
      var last = first;
      if (event.endAt case final end?) {
        final endWall = BeijingTime.wallClock(end);
        final candidate = _periodForMinutes(
          endWall.hour * 60 + endWall.minute - 30,
        );
        if (candidate != null && candidate >= first) {
          last = candidate.clamp(first, _maxSlotCount);
        } else if (end.difference(start).inMinutes >= 75) {
          last = (first + 1).clamp(first, _maxSlotCount);
        }
      }
      placedExperiments.add((
        entry: event,
        weekday: wall.weekday,
        firstPeriod: first,
        lastPeriod: last,
      ));
    }

    final placedMeetings = <CampusMeeting>[];
    final unplacedMeetings = <CampusMeeting>[];
    for (final m in weekMeetings) {
      if (m.firstPeriod >= 1 && m.firstPeriod <= _maxSlotCount) {
        placedMeetings.add(m);
      } else {
        unplacedMeetings.add(m);
      }
    }

    var slotCount = 10;
    for (final m in placedMeetings) {
      if (m.lastPeriod > slotCount) {
        slotCount = m.lastPeriod.clamp(10, _maxSlotCount);
      }
    }
    for (final e in placedExperiments) {
      if (e.lastPeriod > slotCount) {
        slotCount = e.lastPeriod.clamp(10, _maxSlotCount);
      }
    }

    final firstVisibleDate = _dateForDay(weekStart, days.first);
    final monthLabel = firstVisibleDate != null
        ? '${firstVisibleDate.month}月'
        : '节次';

    final largeText = JournalLayout.isLargeText(context);
    final slotHeight = largeText ? 62.0 : 52.0;
    final gridHeight = slotCount * slotHeight;
    final axisWidth = largeText ? 46.0 : 40.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildToolbar(journal, sundayFirstWeek: sundayFirstWeek),
        const SizedBox(height: 10),
        JournalGroupedCard(
          dividerIndent: 0,
          children: [
            _buildDayHeader(
              journal: journal,
              days: days,
              axisWidth: axisWidth,
              monthLabel: monthLabel,
              weekStart: weekStart,
              todayWall: todayWall,
            ),
            ConstrainedBox(
              constraints: BoxConstraints.tightFor(height: gridHeight),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: axisWidth,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          right: BorderSide(color: journal.divider, width: 0.7),
                        ),
                      ),
                      child: Column(
                        children: [
                          for (var i = 0; i < slotCount; i++)
                            SizedBox(
                              height: slotHeight,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  border: i < slotCount - 1
                                      ? Border(
                                          bottom: BorderSide(
                                            color: journal.divider,
                                            width: 0.5,
                                          ),
                                        )
                                      : null,
                                ),
                                child: Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '${i + 1}',
                                        style: journal.badge.copyWith(
                                          color: journal.ink,
                                        ),
                                      ),
                                      if (i < periodStarts.length)
                                        Text(
                                          periodStarts[i],
                                          maxLines: 1,
                                          overflow: TextOverflow.clip,
                                          style: journal.micro.copyWith(
                                            color: journal.subtle,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  for (var colIndex = 0; colIndex < days.length; colIndex++)
                    Expanded(
                      child: _buildDayColumn(
                        journal: journal,
                        day: days[colIndex],
                        isLastColumn: colIndex == days.length - 1,
                        isToday: _isTodayColumn(
                          day: days[colIndex],
                          weekStart: weekStart,
                          todayWall: todayWall,
                        ),
                        slotCount: slotCount,
                        slotHeight: slotHeight,
                        compactCols: showWeekend,
                        meetings: placedMeetings
                            .where((m) => m.weekday == days[colIndex])
                            .toList(),
                        experiments: placedExperiments
                            .where((e) => e.weekday == days[colIndex])
                            .toList(),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        if (unplacedMeetings.isNotEmpty) ...[
          const JournalSectionLabel(title: '本周其他课程'),
          JournalGroupedCard(
            children: [
              for (final meeting in unplacedMeetings)
                JournalGroupTile(
                  title: meeting.title,
                  subtitle: meeting.room.isEmpty
                      ? '第 ${meeting.firstPeriod}–${meeting.lastPeriod} 节'
                      : '第 ${meeting.firstPeriod}–${meeting.lastPeriod} 节 · ${meeting.room}',
                  icon: Icons.event_note_rounded,
                  iconColor: journal.courseBlockColors(meeting.title).fg,
                  onTap: () => onTapMeeting(meeting),
                ),
            ],
          ),
        ],
        if (unplacedExperiments.isNotEmpty) ...[
          const JournalSectionLabel(title: '本周实验补充'),
          JournalGroupedCard(
            children: [
              for (final event in unplacedExperiments)
                JournalGroupTile(
                  title: event.title,
                  subtitle: event.subtitle,
                  icon: Icons.science_rounded,
                  iconColor: journal.ochre,
                  onTap: () => onTapExperiment(event),
                ),
            ],
          ),
        ],
      ],
    );
  }

  static DateTime? _dateForDay(DateTime? weekStart, int day) {
    if (weekStart == null) return null;
    final offset = (day - weekStart.weekday + 7) % 7;
    return weekStart.add(Duration(days: offset));
  }

  bool _isTodayColumn({
    required int day,
    required DateTime? weekStart,
    required DateTime todayWall,
  }) {
    final colDate = _dateForDay(weekStart, day);
    if (colDate != null) {
      return colDate.year == todayWall.year &&
          colDate.month == todayWall.month &&
          colDate.day == todayWall.day;
    }
    return currentWeek == week && todayWall.weekday == day;
  }

  Widget _buildToolbar(
    JournalPalette journal, {
    required bool sundayFirstWeek,
  }) {
    final canPrev = week > 1;
    final canNext = week < maxWeek;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: journal.sheet,
            borderRadius: JournalRadius.fullBorder,
            border: Border.all(color: journal.cardBorder, width: 0.8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: '上一周',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                onPressed: canPrev ? () => onWeekChanged(week - 1) : null,
                icon: Icon(
                  Icons.chevron_left_rounded,
                  size: 20,
                  color: canPrev ? journal.ink : journal.ruleStrong,
                ),
              ),
              InkWell(
                borderRadius: JournalRadius.fullBorder,
                onTap: onPickWeek,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: JournalSpacing.sm,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '第 $week 周',
                        style: journal.label.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: JournalSpacing.xxs),
                      Icon(
                        Icons.expand_more_rounded,
                        size: 16,
                        color: journal.muted,
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: '下一周',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                onPressed: canNext ? () => onWeekChanged(week + 1) : null,
                icon: Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: canNext ? journal.ink : journal.ruleStrong,
                ),
              ),
            ],
          ),
        ),
        if (currentWeek != null && currentWeek != week)
          _toolbarChip(
            journal: journal,
            label: '回本周',
            active: true,
            onTap: () => onWeekChanged(currentWeek!.clamp(1, maxWeek)),
          ),
        _toolbarChip(
          journal: journal,
          label: showWeekend ? (sundayFirstWeek ? '周日–周六' : '周一–周日') : '周一–周五',
          active: false,
          onTap: onToggleWeekend,
        ),
        if (semesters.isNotEmpty && onPickSemester != null)
          _toolbarChip(
            journal: journal,
            label: activeSemester ?? '当前学期',
            active: false,
            onTap: onPickSemester!,
            trailingIcon: Icons.expand_more_rounded,
          ),
      ],
    );
  }

  Widget _toolbarChip({
    required JournalPalette journal,
    required String label,
    required bool active,
    required VoidCallback onTap,
    IconData? trailingIcon,
  }) => Material(
    color: active ? journal.sage : journal.sheet,
    shape: RoundedRectangleBorder(
      borderRadius: JournalRadius.fullBorder,
      side: BorderSide(
        color: active ? journal.sageBorder : journal.cardBorder,
        width: 0.8,
      ),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: journal.caption.copyWith(
                  color: active ? journal.accent : journal.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (trailingIcon != null) ...[
                const SizedBox(width: JournalSpacing.xxs),
                Icon(trailingIcon, size: 15, color: journal.muted),
              ],
            ],
          ),
        ),
      ),
    ),
  );

  Widget _buildDayHeader({
    required JournalPalette journal,
    required List<int> days,
    required double axisWidth,
    required String monthLabel,
    required DateTime? weekStart,
    required DateTime todayWall,
  }) {
    return Row(
      children: [
        SizedBox(
          width: axisWidth,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: JournalSpacing.sm),
            child: Text(
              monthLabel,
              textAlign: TextAlign.center,
              style: journal.microBadge.copyWith(color: journal.subtle),
            ),
          ),
        ),
        for (final day in days)
          Expanded(
            child: Builder(
              builder: (context) {
                final isToday = _isTodayColumn(
                  day: day,
                  weekStart: weekStart,
                  todayWall: todayWall,
                );
                final colDate = _dateForDay(weekStart, day);
                final dayName = showWeekend
                    ? '一二三四五六日'[day - 1]
                    : '周${'一二三四五六日'[day - 1]}';
                return Container(
                  padding: const EdgeInsets.symmetric(
                    vertical: 7,
                    horizontal: JournalSpacing.xxs,
                  ),
                  decoration: BoxDecoration(
                    color: isToday ? journal.sage : null,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        dayName,
                        maxLines: 1,
                        style: journal.microBadge.copyWith(
                          color: isToday ? journal.accent : journal.ink,
                        ),
                      ),
                      if (colDate != null) ...[
                        const SizedBox(height: 1),
                        Text(
                          '${colDate.month}/${colDate.day}',
                          maxLines: 1,
                          style: journal.micro.copyWith(
                            color: isToday ? journal.accent : journal.subtle,
                            fontWeight: isToday
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildDayColumn({
    required JournalPalette journal,
    required int day,
    required bool isLastColumn,
    required bool isToday,
    required int slotCount,
    required double slotHeight,
    required bool compactCols,
    required List<CampusMeeting> meetings,
    required List<
      ({CampusEntry entry, int weekday, int firstPeriod, int lastPeriod})
    >
    experiments,
  }) {
    final todayTint = isToday
        ? Color.lerp(journal.sheet, journal.sage, journal.isDark ? 0.35 : 0.45)
        : null;
    final radius = compactCols
        ? JournalRadius.xsBorder
        : JournalRadius.smBorder;
    final blocks = <_GridBlock>[
      for (final meeting in meetings)
        if (meeting.firstPeriod >= 1 && meeting.firstPeriod <= slotCount)
          _GridBlock(
            firstPeriod: meeting.firstPeriod,
            lastPeriod: meeting.lastPeriod.clamp(
              meeting.firstPeriod,
              slotCount,
            ),
            title: meeting.title,
            room: meeting.room,
            colors: journal.courseBlockColors(meeting.title),
            onTap: () => onTapMeeting(meeting),
          ),
      for (final exp in experiments)
        if (exp.firstPeriod >= 1 && exp.firstPeriod <= slotCount)
          _GridBlock(
            firstPeriod: exp.firstPeriod,
            lastPeriod: exp.lastPeriod.clamp(exp.firstPeriod, slotCount),
            title: exp.entry.title,
            room: exp.entry.subtitle,
            colors: (
              bg: journal.ochreBg,
              fg: journal.ochre,
              border: journal.ochreBorder,
            ),
            onTap: () => onTapExperiment(exp.entry),
          ),
    ];
    final clusters = _partitionClusters(blocks);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: todayTint,
        border: isLastColumn
            ? null
            : Border(right: BorderSide(color: journal.divider, width: 0.6)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final colWidth = constraints.maxWidth;
          final totalWidth = (colWidth - 4.0).clamp(0.0, double.infinity);
          final positionedBlocks = <Widget>[];
          for (final cluster in clusters) {
            final gap = cluster.laneCount > 2 ? 1.0 : 2.0;
            final rawLaneWidth =
                (totalWidth - (cluster.laneCount - 1) * gap) /
                cluster.laneCount;
            if (cluster.laneCount > 1 && rawLaneWidth < 18.0) {
              positionedBlocks.add(
                _buildCollapsedClusterBlock(
                  context: context,
                  journal: journal,
                  cluster: cluster,
                  totalWidth: totalWidth,
                  slotHeight: slotHeight,
                  radius: radius,
                ),
              );
            } else {
              for (final item in cluster.items) {
                positionedBlocks.add(
                  _buildCourseBlock(
                    journal: journal,
                    block: item.block,
                    lane: item.lane,
                    laneWidth: rawLaneWidth.clamp(0.0, totalWidth),
                    gap: gap,
                    slotHeight: slotHeight,
                    radius: radius,
                    compactCols: compactCols || cluster.laneCount > 1,
                  ),
                );
              }
            }
          }
          return Stack(
            children: [
              for (var i = 1; i < slotCount; i++)
                Positioned(
                  top: i * slotHeight,
                  left: 0,
                  right: 0,
                  child: Divider(
                    height: 0.5,
                    thickness: 0.5,
                    color: journal.divider,
                  ),
                ),
              ...positionedBlocks,
            ],
          );
        },
      ),
    );
  }

  static List<_BlockCluster> _partitionClusters(List<_GridBlock> blocks) {
    if (blocks.isEmpty) return const [];
    final sorted = [...blocks]
      ..sort((a, b) {
        final byStart = a.firstPeriod.compareTo(b.firstPeriod);
        if (byStart != 0) return byStart;
        final byEnd = b.lastPeriod.compareTo(a.lastPeriod);
        if (byEnd != 0) return byEnd;
        return a.title.compareTo(b.title);
      });

    final result = <_BlockCluster>[];
    var cluster = <_GridBlock>[sorted.first];
    var clusterMaxEnd = sorted.first.lastPeriod;

    void flushCluster() {
      final laneEnds = <int>[];
      final assignments = <({_GridBlock block, int lane})>[];
      var minStart = cluster.first.firstPeriod;
      var maxEnd = cluster.first.lastPeriod;
      for (final block in cluster) {
        minStart = min(minStart, block.firstPeriod);
        maxEnd = max(maxEnd, block.lastPeriod);
        var assignedLane = -1;
        for (var i = 0; i < laneEnds.length; i++) {
          if (laneEnds[i] < block.firstPeriod) {
            assignedLane = i;
            laneEnds[i] = block.lastPeriod;
            break;
          }
        }
        if (assignedLane < 0) {
          assignedLane = laneEnds.length;
          laneEnds.add(block.lastPeriod);
        }
        assignments.add((block: block, lane: assignedLane));
      }
      result.add(
        _BlockCluster(
          firstPeriod: minStart,
          lastPeriod: maxEnd,
          laneCount: laneEnds.length,
          items: assignments,
        ),
      );
    }

    for (var i = 1; i < sorted.length; i++) {
      final block = sorted[i];
      if (block.firstPeriod <= clusterMaxEnd) {
        cluster.add(block);
        clusterMaxEnd = max(clusterMaxEnd, block.lastPeriod);
      } else {
        flushCluster();
        cluster = [block];
        clusterMaxEnd = block.lastPeriod;
      }
    }
    flushCluster();
    return result;
  }

  Widget _buildCollapsedClusterBlock({
    required BuildContext context,
    required JournalPalette journal,
    required _BlockCluster cluster,
    required double totalWidth,
    required double slotHeight,
    required BorderRadius radius,
  }) {
    final lead = cluster.items.first.block;
    final count = cluster.items.length;
    final top = (cluster.firstPeriod - 1) * slotHeight + 2.5;
    final height =
        ((cluster.lastPeriod - cluster.firstPeriod + 1) * slotHeight - 5.0)
            .clamp(36.0, 960.0);
    return Positioned(
      top: top,
      left: 2.0,
      width: totalWidth,
      height: height,
      child: Material(
        color: lead.colors.bg,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: lead.colors.border, width: 1.0),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openClusterPicker(context, journal, cluster),
          child: Padding(
            padding: const EdgeInsets.all(3.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    lead.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: journal.microBadge.copyWith(
                      color: lead.colors.fg,
                      height: 1.18,
                    ),
                  ),
                ),
                Text(
                  '共$count项',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: journal.micro.copyWith(
                    color: lead.colors.fg,
                    fontWeight: FontWeight.w700,
                    height: 1.15,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openClusterPicker(
    BuildContext context,
    JournalPalette journal,
    _BlockCluster cluster,
  ) => showJournalModalSheet<void>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          JournalSpacing.lg,
          JournalSpacing.md,
          JournalSpacing.lg,
          JournalSpacing.xl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '第 ${cluster.firstPeriod}–${cluster.lastPeriod} 节 · 共 ${cluster.items.length} 项安排',
              style: journal.section,
            ),
            const SizedBox(height: 10),
            JournalGroupedCard(
              children: [
                for (final item in cluster.items)
                  JournalGroupTile(
                    title: item.block.title,
                    subtitle: item.block.room.isEmpty
                        ? '第 ${item.block.firstPeriod}–${item.block.lastPeriod} 节'
                        : '第 ${item.block.firstPeriod}–${item.block.lastPeriod} 节 · ${item.block.room}',
                    icon: Icons.event_note_rounded,
                    iconColor: item.block.colors.fg,
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      item.block.onTap();
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  Widget _buildCourseBlock({
    required JournalPalette journal,
    required _GridBlock block,
    required int lane,
    required double laneWidth,
    required double gap,
    required double slotHeight,
    required BorderRadius radius,
    required bool compactCols,
  }) {
    final top = (block.firstPeriod - 1) * slotHeight + 2.5;
    final height =
        ((block.lastPeriod - block.firstPeriod + 1) * slotHeight - 5.0).clamp(
          36.0,
          960.0,
        );
    final pad = compactCols ? 3.0 : 5.0;
    final left = 2.0 + lane * (laneWidth + gap);
    return Positioned(
      top: top,
      left: left,
      width: laneWidth,
      height: height,
      child: Material(
        color: block.colors.bg,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: block.colors.border, width: 0.8),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: block.onTap,
          child: Padding(
            padding: EdgeInsets.all(pad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    block.title,
                    maxLines: block.lastPeriod > block.firstPeriod ? 3 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: journal.microBadge.copyWith(
                      color: block.colors.fg,
                      height: 1.22,
                    ),
                  ),
                ),
                if (block.room.isNotEmpty)
                  Text(
                    block.room.startsWith('@') ? block.room : '@${block.room}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: journal.micro.copyWith(
                      color: block.colors.fg,
                      height: 1.15,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BlockCluster {
  const _BlockCluster({
    required this.firstPeriod,
    required this.lastPeriod,
    required this.laneCount,
    required this.items,
  });

  final int firstPeriod;
  final int lastPeriod;
  final int laneCount;
  final List<({_GridBlock block, int lane})> items;
}

class _GridBlock {
  const _GridBlock({
    required this.firstPeriod,
    required this.lastPeriod,
    required this.title,
    required this.room,
    required this.colors,
    required this.onTap,
  });

  final int firstPeriod;
  final int lastPeriod;
  final String title;
  final String room;
  final ({Color bg, Color fg, Color border}) colors;
  final VoidCallback onTap;
}
