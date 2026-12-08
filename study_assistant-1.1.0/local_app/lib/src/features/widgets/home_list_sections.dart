import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/journal.dart';
import '../../app/journal_motion.dart';
import 'package:journal_core/journal_core.dart';
import '../../services/clawd_companion_controller.dart';
import 'clawd_title_stage.dart';
import 'home_action_bar.dart';
import 'home_filter_sheet.dart';
import 'home_manual_sections.dart';
import 'journal_grouped_card.dart';
import 'journal_pixel_buddy.dart';

class HomeAmbientGlowPainter extends CustomPainter {
  const HomeAmbientGlowPainter({
    required this.primaryGlow,
    required this.warmGlow,
    required this.fade,
  });

  final Color primaryGlow;
  final Color warmGlow;
  final double fade;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || fade <= 0.01) return;

    final baseAlpha = (primaryGlow.a * fade).clamp(0.0, 1.0);

    final rect = Offset.zero & size;
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.36, 0.72, 1.0],
        colors: [
          primaryGlow.withValues(alpha: baseAlpha),
          primaryGlow.withValues(alpha: baseAlpha * 0.56),
          primaryGlow.withValues(alpha: baseAlpha * 0.16),
          primaryGlow.withValues(alpha: 0.0),
        ],
      ).createShader(rect);
    canvas.drawRect(rect, paint);
    paint.shader = RadialGradient(
      center: const Alignment(0.8, -0.85),
      radius: 0.75,
      colors: [
        warmGlow.withValues(alpha: (warmGlow.a * fade).clamp(0.0, 1.0)),
        warmGlow.withValues(alpha: 0.0),
      ],
    ).createShader(rect);
    canvas.drawRect(rect, paint);
  }

  @override
  bool shouldRepaint(covariant HomeAmbientGlowPainter oldDelegate) =>
      oldDelegate.primaryGlow != primaryGlow ||
      oldDelegate.warmGlow != warmGlow ||
      oldDelegate.fade != fade;
}

class HomeDayHeading extends StatelessWidget {
  const HomeDayHeading({
    super.key,
    required this.label,
    this.top = 12,
    this.bottom = 8,
    this.tone = HomeDayHeadingTone.normal,
    this.badge,
  });

  final String label;
  final double top;
  final double bottom;
  final HomeDayHeadingTone tone;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final textColor = switch (tone) {
      HomeDayHeadingTone.overdue => journal.muted,
      HomeDayHeadingTone.undated => journal.ochre,
      HomeDayHeadingTone.today => journal.ink,
      HomeDayHeadingTone.normal => journal.muted,
    };
    final dotColor = switch (tone) {
      HomeDayHeadingTone.today => journal.accent,
      HomeDayHeadingTone.normal => journal.urgencyUpcomingBar,
      HomeDayHeadingTone.undated => journal.ochre,
      HomeDayHeadingTone.overdue => journal.overdueSky,
    };
    final baseStyle = journal.label.copyWith(
      color: textColor,
      fontWeight: FontWeight.w400,
    );
    final date = RegExp(r'^(\d{4}年)?(\d{1,2}月\d{1,2}日)(.*)$').firstMatch(label);
    final Widget labelWidget = date == null
        ? Text(label, style: baseStyle.copyWith(fontWeight: FontWeight.w600))
        : Text.rich(
            TextSpan(
              children: [
                if (date[1] != null)
                  TextSpan(
                    text: date[1],
                    style: baseStyle.copyWith(fontWeight: FontWeight.w600),
                  ),
                TextSpan(
                  text: date[2],
                  style: baseStyle.copyWith(fontWeight: FontWeight.w600),
                ),
                TextSpan(text: date[3], style: baseStyle),
              ],
            ),
            style: baseStyle,
          );
    return Semantics(
      header: true,
      child: Padding(
        padding: EdgeInsets.only(
          top: top,
          bottom: bottom,
          left: JournalSpacing.xxs,
        ),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 6.5,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Flexible(child: labelWidget),
            if (badge != null) ...[
              const SizedBox(width: JournalSpacing.sm),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 7,
                  vertical: JournalSpacing.xxs,
                ),
                decoration: BoxDecoration(
                  color: tone == HomeDayHeadingTone.overdue
                      ? journal.overdueSkyBg
                      : journal.sage,
                  borderRadius: JournalRadii.smBorder,
                ),
                child: Text(
                  badge!,
                  style: journal.micro.copyWith(
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: tone == HomeDayHeadingTone.overdue
                        ? journal.overdueSky
                        : journal.accent,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class HomeOverdueGroupHeading extends StatelessWidget {
  const HomeOverdueGroupHeading({
    super.key,
    required this.count,
    required this.expanded,
    required this.onToggle,
    this.top = 18,
  });

  final int count;
  final bool expanded;
  final VoidCallback onToggle;
  final double top;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final baseStyle = journal.label.copyWith(color: journal.overdueSky);
    const radius = JournalRadii.smBorder;
    return Semantics(
      container: true,
      button: true,
      label: '已逾期 $count 项，${expanded ? '收起' : '展开'}',
      excludeSemantics: true,
      onTap: onToggle,
      // The top margin lines the row up with a day heading; left/right keep
      // the 48dp touch target inside the list padding.
      child: Padding(
        padding: EdgeInsets.only(
          top: top,
          left: JournalSpacing.xxs,
          right: JournalSpacing.xxs,
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('home-overdue-group-header'),
            onTap: onToggle,
            child: DecoratedBox(
              key: const ValueKey('home-overdue-group-surface'),
              decoration: BoxDecoration(
                color: journal.overdueSkyBg,
                borderRadius: radius,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: [
                      SizedBox.square(
                        dimension: 6.5,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: journal.overdueSky,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(child: Text('已逾期 $count 项', style: baseStyle)),
                      Icon(
                        expanded
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        key: const ValueKey('home-overdue-group-chevron'),
                        color: journal.overdueSky,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class HomeUpcomingExamStrip extends StatelessWidget {
  const HomeUpcomingExamStrip({
    super.key,
    required this.upcomingExam,
    required this.inExamView,
    required this.onTap,
  });

  final HomeUpcomingExam upcomingExam;
  final bool inExamView;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Semantics(
      button: true,
      label: '${upcomingExam.label}，点击${inExamView ? '返回全部课业' : '查看考试筛选视图'}',
      onTap: onTap,
      child: Material(
        color: inExamView ? journal.sage : journal.parchment,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: inExamView ? journal.sageBorder : journal.rule,
            width: 0.8,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('home-upcoming-exam-strip'),
          onTap: onTap,
          enableFeedback: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: JournalSpacing.md,
                vertical: JournalSpacing.sm,
              ),
              child: ExcludeSemantics(
                child: Row(
                  children: [
                    Icon(
                      Icons.school_rounded,
                      size: 16,
                      color: inExamView ? journal.accent : journal.muted,
                    ),
                    const SizedBox(width: JournalSpacing.sm),
                    Expanded(
                      child: Text(
                        upcomingExam.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: journal.metadata.copyWith(
                          color: journal.ink,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (inExamView)
                      Text(
                        '返回',
                        style: journal.metadata.copyWith(
                          color: journal.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      )
                    else
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: journal.muted,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class HomeRecoveryHeader extends StatelessWidget {
  const HomeRecoveryHeader({
    super.key,
    required this.scopeLabel,
    required this.count,
    required this.onExit,
  });

  final String scopeLabel;
  final int count;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Column(
      key: const ValueKey('assignment-recovery-scope'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(Icons.filter_alt_rounded, size: 17, color: journal.muted),
              const SizedBox(width: JournalSpacing.sm),
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      scopeLabel,
                      style: journal.compactSection.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '· 共 $count 项',
                      style: journal.metadata.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: JournalSpacing.sm),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: journal.ink,
                  minimumSize: const Size(48, 40),
                  tapTargetSize: MaterialTapTargetSize.padded,
                  padding: const EdgeInsets.symmetric(
                    horizontal: JournalSpacing.sm,
                    vertical: 6,
                  ),
                ),
                onPressed: onExit,
                child: const Text('返回全部'),
              ),
            ],
          ),
        ),
        const SizedBox(height: JournalSpacing.xs),
        Divider(height: 1, thickness: 0.8, color: journal.rule),
      ],
    );
  }
}

class HomeEmptyStateCard extends StatelessWidget {
  const HomeEmptyStateCard({
    super.key,
    required this.icon,
    required this.message,
    this.actions = const [],
  });

  final IconData icon;
  final String message;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: JournalGroupedCard(
        padding: const EdgeInsets.symmetric(
          horizontal: JournalSpacing.xl,
          vertical: 30,
        ),
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: journal.parchment,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 22, color: journal.muted),
              ),
              const SizedBox(height: 14),
              Text(
                message,
                textAlign: TextAlign.center,
                style: journal.body.copyWith(color: journal.ink),
              ),
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 18),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 8,
                  children: actions,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

Widget _buildHomeHeaderActionButton(
  JournalPalette journal, {
  Key? key,
  required String label,
  required String tooltip,
  required Widget icon,
  required VoidCallback? onTap,
  bool enableFeedback = true,
}) => IconButton(
  key: key,
  enableFeedback: enableFeedback,
  tooltip: tooltip,
  padding: const EdgeInsets.symmetric(
    horizontal: JournalSpacing.xs,
    vertical: JournalSpacing.xs,
  ),
  iconSize: 21,
  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
  style: IconButton.styleFrom(
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    minimumSize: const Size(48, 48),
    padding: const EdgeInsets.symmetric(
      horizontal: JournalSpacing.xs,
      vertical: JournalSpacing.xs,
    ),
    highlightColor: journal.stateLayerPressed,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  ),
  onPressed: onTap,
  icon: Column(
    mainAxisSize: MainAxisSize.min,
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      icon,
      const SizedBox(height: 3),
      ExcludeSemantics(
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.35,
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: journal.navLabel.copyWith(
              height: 1.0,
              color: onTap == null ? journal.subtle : journal.muted,
            ),
          ),
        ),
      ),
    ],
  ),
);

class HomeTitleHeaderRow extends StatelessWidget {
  static bool wrapsFor(BuildContext context, double maxWidth) =>
      JournalLayout.isLargeText(context) || maxWidth < 300.0;

  const HomeTitleHeaderRow({
    super.key,
    required this.controller,
    required this.showPixelBuddy,
    required this.busy,
    required this.reduceMotion,
    required this.recoveryActive,
    required this.syncErrorOrPending,
    required this.soundEnabled,
    required this.buddyMood,
    required this.homeSnapshot,
    required this.stageAnchor,
    this.scrollOffsetListenable,
    required this.onOpenAgenda,
    required this.onRefresh,
    required this.onToggleSound,
    required this.onOpenMoreMenu,
  });

  final ClawdCompanionController controller;
  final bool showPixelBuddy;
  final bool busy;
  final bool reduceMotion;
  final bool recoveryActive;
  final bool syncErrorOrPending;
  final bool soundEnabled;
  final JournalPixelBuddyMood buddyMood;
  final ClawdPageContextSnapshot homeSnapshot;
  final ValueNotifier<ClawdStageAnchor> stageAnchor;
  final ValueListenable<double>? scrollOffsetListenable;
  final VoidCallback onOpenAgenda;
  final VoidCallback onRefresh;
  final VoidCallback onToggleSound;
  final void Function(BuildContext anchorContext) onOpenMoreMenu;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);

    Widget buildAction({
      Key? key,
      required String label,
      required String tooltip,
      required Widget icon,
      required VoidCallback? onTap,
      bool enableFeedback = true,
    }) => _buildHomeHeaderActionButton(
      journal,
      key: key,
      label: label,
      tooltip: tooltip,
      icon: icon,
      onTap: onTap,
      enableFeedback: enableFeedback,
    );

    final actionsRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!recoveryActive) ...[
          buildAction(
            key: const ValueKey('home-agenda-entry'),
            label: '待办',
            tooltip: '个人待办与考试',
            onTap: onOpenAgenda,
            icon: const Icon(Icons.checklist_rounded),
          ),
          const SizedBox(width: JournalSpacing.xs),
        ],
        buildAction(
          label: '刷新',
          tooltip: '刷新作业',
          enableFeedback: false,
          onTap: busy ? null : onRefresh,
          icon: busy
              ? reduceMotion
                    ? Icon(
                        Icons.hourglass_top_rounded,
                        size: 19,
                        color: journal.ink,
                      )
                    : SizedBox.square(
                        dimension: 19,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: journal.ink,
                        ),
                      )
              : const Icon(Icons.sync_rounded),
        ),
        if (!recoveryActive) ...[
          const SizedBox(width: JournalSpacing.xs),
          buildAction(
            key: const ValueKey('home-sound-toggle'),
            label: '音效',
            tooltip: soundEnabled ? '交互音效已开启，轻触静音' : '交互音效已静音，轻触开启',
            enableFeedback: false,
            icon: Icon(
              soundEnabled ? Icons.volume_up_rounded : Icons.volume_off_rounded,
              color: soundEnabled ? journal.ink : journal.muted,
            ),
            onTap: onToggleSound,
          ),
        ],
        const SizedBox(width: JournalSpacing.xs),
        Builder(
          builder: (moreContext) => buildAction(
            key: const ValueKey('home-more-menu'),
            label: '更多',
            tooltip: '更多',
            onTap: () => onOpenMoreMenu(moreContext),
            icon: const Icon(Icons.more_horiz_rounded),
          ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final screenWidth = MediaQuery.sizeOf(context).width;
        final largeText = JournalLayout.isLargeText(context);
        final buddySize = ClawdTitleStage.resolvedBuddySize(context);
        final allowStageMotion =
            showPixelBuddy &&
            !reduceMotion &&
            !recoveryActive &&
            !largeText &&
            screenWidth >= 350.0 &&
            constraints.maxWidth >= 316.0;
        final roofHeadroom = ClawdTitleStage.roofHeadroomFor(
          allowStageMotion: allowStageMotion,
          buddySize: buddySize,
        );
        final rawTitleStage = AnimatedBuilder(
          animation: controller,
          builder: (context, _) => JournalTabTitleScale(
            child: ClawdTitleStage(
              title: '课业手记',
              titleStyle: journal.tabTitle,
              controller: controller,
              showBuddy: showPixelBuddy,
              buddySize: buddySize,
              interactive: !busy && !syncErrorOrPending,
              allowStageMotion: allowStageMotion,
              snapshotBuilder: () => homeSnapshot,
              anchorNotifier: stageAnchor,
              moodOverride: buddyMood,
            ),
          ),
        );
        final titleStage = scrollOffsetListenable == null
            ? rawTitleStage
            : ValueListenableBuilder<double>(
                valueListenable: scrollOffsetListenable!,
                builder: (context, offset, child) => TickerMode(
                  enabled: offset <= 18.0 + roofHeadroom,
                  child: child!,
                ),
                child: rawTitleStage,
              );
        if (!wrapsFor(context, constraints.maxWidth)) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: titleStage),
              const SizedBox(width: JournalSpacing.sm),
              Padding(
                padding: EdgeInsets.only(top: roofHeadroom),
                child: actionsRow,
              ),
            ],
          );
        }
        return Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth),
              child: titleStage,
            ),
            actionsRow,
          ],
        );
      },
    );
  }
}

class HomeSyncStatusRow extends StatelessWidget {
  static bool isStatusTappable(
    HomeSyncPresentation sync, {
    required bool busy,
  }) => sync.gentle && sync.action == HomeSyncAction.retry
      ? !busy
      : sync.action != HomeSyncAction.none;

  const HomeSyncStatusRow({
    super.key,
    required this.statusRowKey,
    this.statusControlKey,
    this.summaryKey,
    this.speechCovering = false,
    required this.sync,
    required this.syncPhase,
    required this.statusText,
    required this.syncStage,
    required this.syncBusyWithBuddy,
    required this.reduceMotion,
    required this.busy,
    required this.showDueSummary,
    required this.dueSummary,
    required this.nearDueActive,
    required this.controller,
    required this.onRetrySync,
    required this.onOpenSyncIssues,
    required this.onToggleNearDueFilter,
  });

  final GlobalKey statusRowKey;
  final GlobalKey? statusControlKey;
  final GlobalKey? summaryKey;
  final bool speechCovering;
  final HomeSyncPresentation sync;
  final SyncPhase syncPhase;
  final String statusText;
  final AssignmentSyncStage? syncStage;
  final bool syncBusyWithBuddy;
  final bool reduceMotion;
  final bool busy;
  final bool showDueSummary;
  final HomeDueSummary dueSummary;
  final bool nearDueActive;
  final ClawdCompanionController controller;
  final VoidCallback onRetrySync;
  final VoidCallback onOpenSyncIssues;
  final VoidCallback onToggleNearDueFilter;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return KeyedSubtree(
      key: statusRowKey,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compactSummary =
              constraints.maxWidth <= 360 || JournalLayout.isLargeText(context);
          final summaryLabel = dueSummary.label(compact: compactSummary);
          final statusIcon = sync.gentle
              ? Icons.wifi_off_rounded
              : syncPhase == SyncPhase.failed
              ? Icons.error_outline_rounded
              : syncPhase == SyncPhase.partial
              ? Icons.info_outline_rounded
              : Icons.schedule_rounded;
          final statusColor = sync.gentle
              ? journal.muted
              : syncPhase == SyncPhase.failed
              ? journal.berry
              : syncPhase == SyncPhase.partial
              ? journal.ochre
              : journal.muted;
          final VoidCallback? onSyncTap = !isStatusTappable(sync, busy: busy)
              ? null
              : sync.gentle && sync.action == HomeSyncAction.retry
              ? onRetrySync
              : onOpenSyncIssues;
          final showChevron =
              sync.action != HomeSyncAction.none && !sync.gentle;

          final effectiveStatusText = syncBusyWithBuddy
              ? journalBuddySyncPhrase(syncStage, controller.syncTick.value)
              : statusText;

          final scaler = MediaQuery.textScalerOf(context);
          final direction = Directionality.of(context);
          double measureWidth(String text, TextStyle style) {
            final painter = TextPainter(
              text: TextSpan(text: text, style: style),
              textScaler: scaler,
              textDirection: direction,
            )..layout();
            final width = painter.width.ceilToDouble();
            painter.dispose();
            return width;
          }

          final quietSummary =
              !nearDueActive &&
              dueSummary.dueToday == 0 &&
              dueSummary.dueIn3Days == 0;
          final summaryForeground = nearDueActive
              ? journal.onPrimaryFill
              : quietSummary
              ? journal.todoGreen
              : journal.accent;
          final summaryStyle = journal.metadata.copyWith(
            color: summaryForeground,
            fontWeight: FontWeight.w600,
          );
          const summaryPadding = 8.0;
          const summaryBorder = 0.8;
          const quietDotSize = 6.0;
          const quietDotGap = 5.0;
          const filterIconSize = 13.0;
          const filterIconGap = 4.0;
          final showSummaryFilterIcon = nearDueActive || !quietSummary;
          final leftWidth =
              14.5 +
              5.0 +
              measureWidth(effectiveStatusText, journal.metadata) +
              (showChevron ? 18.0 : 0.0) +
              4.0;
          final rightWidth = showDueSummary
              ? (measureWidth(summaryLabel, summaryStyle) +
                        2 * summaryPadding +
                        (quietSummary && !nearDueActive
                            ? quietDotSize + quietDotGap
                            : filterIconSize + filterIconGap) +
                        2 * summaryBorder)
                    .clamp(48.0, double.infinity)
              : 0.0;
          final fitsSingleRow =
              !showDueSummary ||
              (leftWidth + rightWidth + 6.0 <= constraints.maxWidth);

          Widget buildStatusContent({
            required Widget leading,
            required String text,
            required TextStyle style,
          }) {
            final isImportantStatus =
                syncPhase == SyncPhase.failed ||
                syncPhase == SyncPhase.partial ||
                syncBusyWithBuddy;
            return Semantics(
              liveRegion: isImportantStatus,
              button: onSyncTap != null,
              label: text,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  leading,
                  const SizedBox(width: 5),
                  Flexible(
                    fit: FlexFit.loose,
                    child: ExcludeSemantics(child: Text(text, style: style)),
                  ),
                  if (showChevron)
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: journal.muted,
                    ),
                ],
              ),
            );
          }

          final statusControl = Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const ValueKey('home-sync-status'),
              onTap: onSyncTap,
              borderRadius: BorderRadius.circular(8),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: onSyncTap == null
                      ? (showDueSummary ? 40 : 22)
                      : 48,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: JournalSpacing.xxs,
                  ),
                  child: syncBusyWithBuddy
                      ? ValueListenableBuilder<int>(
                          valueListenable: controller.syncTick,
                          builder: (context, tick, _) {
                            final glyph = reduceMotion
                                ? '✻'
                                : kJournalSpinnerGlyphs[tick %
                                      kJournalSpinnerGlyphs.length];
                            final phrase = journalBuddySyncPhrase(
                              syncStage,
                              tick,
                            );
                            return buildStatusContent(
                              leading: SizedBox(
                                width: 14.5,
                                child: Center(
                                  child: ExcludeSemantics(
                                    child: Text(
                                      glyph,
                                      style: journal.metadata.copyWith(
                                        color: journal.accent,
                                        fontWeight: FontWeight.w600,
                                        height: 1.0,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              text: phrase,
                              style: journal.metadata,
                            );
                          },
                        )
                      : buildStatusContent(
                          leading: Icon(
                            statusIcon,
                            size: 14.5,
                            color: statusColor,
                          ),
                          text: statusText,
                          style: journal.metadata,
                        ),
                ),
              ),
            ),
          );

          final summaryControl = !showDueSummary
              ? null
              : Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: const ValueKey('home-due-summary'),
                    onTap: onToggleNearDueFilter,
                    borderRadius: BorderRadius.circular(16),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      child: Semantics(
                        button: true,
                        selected: nearDueActive,
                        label: '$summaryLabel，点击筛选7天内近期待交',
                        child: ExcludeSemantics(
                          child: Center(
                            widthFactor: 1,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: summaryPadding,
                                vertical: 3.5,
                              ),
                              decoration: BoxDecoration(
                                color: nearDueActive
                                    ? journal.primaryFill
                                    : quietSummary
                                    ? journal.todoGreenBg
                                    : journal.sage,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: nearDueActive
                                      ? journal.primaryFill
                                      : quietSummary
                                      ? journal.controlBorder
                                      : journal.sageBorder,
                                  width: summaryBorder,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (showSummaryFilterIcon) ...[
                                    Icon(
                                      nearDueActive
                                          ? Icons.check_rounded
                                          : Icons.filter_list_rounded,
                                      size: filterIconSize,
                                      color: summaryForeground,
                                    ),
                                    const SizedBox(width: filterIconGap),
                                  ] else ...[
                                    SizedBox.square(
                                      dimension: quietDotSize,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: journal.todoGreen,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: quietDotGap),
                                  ],
                                  Flexible(
                                    child: Text(
                                      summaryLabel,
                                      style: summaryStyle,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );

          final coverStatus = speechCovering && onSyncTap == null;
          final wrappedStatusControl = KeyedSubtree(
            key: statusControlKey,
            child: IgnorePointer(
              ignoring: coverStatus,
              child: ExcludeSemantics(
                excluding: coverStatus,
                child: AnimatedOpacity(
                  opacity: coverStatus ? 0.0 : 1.0,
                  duration: JournalLayout.motionDuration(
                    context,
                    JournalDurations.fast,
                  ),
                  child: statusControl,
                ),
              ),
            ),
          );
          final wrappedSummaryControl = summaryControl == null
              ? null
              : summaryKey == null
              ? summaryControl
              : KeyedSubtree(key: summaryKey, child: summaryControl);

          if (fitsSingleRow) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(fit: FlexFit.loose, child: wrappedStatusControl),
                if (wrappedSummaryControl != null) ...[
                  const SizedBox(width: 6),
                  wrappedSummaryControl,
                ],
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              wrappedStatusControl,
              if (wrappedSummaryControl != null) wrappedSummaryControl,
            ],
          );
        },
      ),
    );
  }
}

class HomeTodayPlanBanner extends StatelessWidget {
  const HomeTodayPlanBanner({
    super.key,
    required this.doneCount,
    required this.totalCount,
    required this.onTap,
  });

  final int doneCount;
  final int totalCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: JournalSpacing.xs),
      child: JournalGroupedCard(
        backgroundColor: Color.lerp(
          journal.sheet,
          journal.sage,
          journal.isDark ? 0.35 : 0.45,
        ),
        children: [
          Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const ValueKey('home-plan-summary'),
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: JournalSpacing.sm,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.checklist_rounded,
                        size: 18,
                        color: journal.ink,
                      ),
                      const SizedBox(width: JournalSpacing.sm),
                      Expanded(
                        child: Text(
                          '今日计划 · 已完成$doneCount/$totalCount',
                          style: journal.metadata.copyWith(
                            color: journal.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, color: journal.muted),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class HomeSyncProgressBanner extends StatelessWidget {
  const HomeSyncProgressBanner({
    super.key,
    required this.reduceMotion,
    required this.label,
  });

  final bool reduceMotion;
  final String label;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Padding(
      padding: const EdgeInsets.only(
        top: JournalSpacing.sm,
        bottom: JournalSpacing.xs,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: reduceMotion
                ? Container(height: 3, color: journal.sageBorder)
                : LinearProgressIndicator(
                    minHeight: 3,
                    backgroundColor: journal.parchment,
                    color: journal.ink,
                  ),
          ),
          const SizedBox(height: 6),
          Semantics(
            liveRegion: true,
            child: Text(
              label,
              style: journal.metadata.copyWith(color: journal.ink),
            ),
          ),
        ],
      ),
    );
  }
}

class HomeSliverSyncStatus extends StatelessWidget {
  const HomeSliverSyncStatus({
    super.key,
    required this.syncTick,
    required this.syncStage,
    required this.reduceMotion,
  });

  final ValueNotifier<int> syncTick;
  final AssignmentSyncStage? syncStage;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return ValueListenableBuilder<int>(
      valueListenable: syncTick,
      builder: (context, tick, _) {
        final glyph = reduceMotion
            ? '✻'
            : kJournalSpinnerGlyphs[tick % kJournalSpinnerGlyphs.length];
        final phrase = journalBuddySyncPhrase(syncStage, tick);
        return Semantics(
          liveRegion: true,
          label: phrase,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 14.5,
                child: Center(
                  child: ExcludeSemantics(
                    child: Text(
                      glyph,
                      style: journal.metadata.copyWith(
                        color: journal.accent,
                        fontWeight: FontWeight.w600,
                        height: 1.0,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Flexible(
                child: ExcludeSemantics(
                  child: Text(
                    phrase,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: journal.metadata,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

List<Widget> buildHomeSliverActions(
  BuildContext context, {
  required bool soundEnabled,
  required bool recoveryActive,
  required bool busy,
  required VoidCallback onOpenAgenda,
  required VoidCallback onRefresh,
  required VoidCallback onToggleSound,
  required void Function(BuildContext anchorContext) onOpenMoreMenu,
}) {
  final journal = Journal.of(context);
  final reduceMotion = JournalMotion.isReducedMotion(context);
  return [
    if (!recoveryActive) ...[
      _buildHomeHeaderActionButton(
        journal,
        key: const ValueKey('home-sliver-agenda-entry'),
        label: '待办',
        tooltip: '个人待办与考试',
        onTap: onOpenAgenda,
        icon: const Icon(Icons.checklist_rounded),
      ),
      const SizedBox(width: JournalSpacing.xs),
    ],
    _buildHomeHeaderActionButton(
      journal,
      label: '刷新',
      tooltip: '刷新作业',
      enableFeedback: false,
      onTap: busy ? null : onRefresh,
      icon: busy
          ? reduceMotion
                ? Icon(
                    Icons.hourglass_top_rounded,
                    size: 19,
                    color: journal.ink,
                  )
                : SizedBox.square(
                    dimension: 19,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: journal.ink,
                    ),
                  )
          : const Icon(Icons.sync_rounded),
    ),
    if (!recoveryActive) ...[
      const SizedBox(width: JournalSpacing.xs),
      _buildHomeHeaderActionButton(
        journal,
        key: const ValueKey('home-sliver-sound-toggle'),
        label: '音效',
        enableFeedback: false,
        tooltip: soundEnabled ? '交互音效已开启，轻触静音' : '交互音效已静音，轻触开启',
        onTap: onToggleSound,
        icon: Icon(
          soundEnabled ? Icons.volume_up_rounded : Icons.volume_off_rounded,
          color: soundEnabled ? journal.ink : journal.muted,
        ),
      ),
    ],
    const SizedBox(width: JournalSpacing.xs),
    Builder(
      builder: (moreContext) => _buildHomeHeaderActionButton(
        journal,
        key: const ValueKey('home-sliver-more-menu'),
        label: '更多',
        tooltip: '更多',
        onTap: () => onOpenMoreMenu(moreContext),
        icon: const Icon(Icons.more_horiz_rounded),
      ),
    ),
  ];
}

class HomeHeaderSection extends StatelessWidget {
  const HomeHeaderSection({
    super.key,
    required this.controller,
    required this.showPixelBuddy,
    required this.busy,
    required this.reduceMotion,
    required this.recoveryLabel,
    required this.recoveryItemCount,
    required this.syncErrorOrPending,
    required this.displayPrefs,
    required this.accountEpoch,
    required this.account,
    required this.buddyMood,
    required this.homeSnapshot,
    required this.stageAnchor,
    this.scrollOffsetListenable,
    required this.statusRowKey,
    this.statusControlKey,
    this.summaryKey,
    this.speechCoveringListenable,
    required this.sync,
    required this.syncPhase,
    required this.statusText,
    required this.syncStage,
    required this.syncBusyWithBuddy,
    required this.showDueSummary,
    required this.dueSummary,
    required this.plans,
    this.completedPlanCount,
    required this.upcomingExam,
    required this.filtersActive,
    required this.query,
    required this.typeFilter,
    required this.deadlineFilter,
    required this.courseKey,
    required this.sortOrder,
    required this.courseOptions,
    required this.syncProgressLabel,
    required this.hasTimelineItems,
    required this.onOpenAgenda,
    required this.onRefresh,
    required this.onRetrySync,
    required this.onOpenSyncIssues,
    required this.onToggleNearDueFilter,
    required this.onToggleSound,
    required this.onOpenMoreMenu,
    required this.onExitRecoveryScope,
    required this.onOpenPlan,
    required this.onToggleUpcomingExam,
    required this.onOpenFilters,
    required this.onSelectSortOrder,
    this.onAddManual,
    required this.onClearQuery,
    required this.onClearType,
    required this.onClearDeadline,
    required this.onClearCourse,
    required this.onResetAllFilters,
  });

  final ClawdCompanionController controller;
  final bool showPixelBuddy;
  final bool busy;
  final bool reduceMotion;
  final String? recoveryLabel;
  final int recoveryItemCount;
  final bool syncErrorOrPending;
  final DisplayPreferences displayPrefs;
  final int accountEpoch;
  final String? account;
  final JournalPixelBuddyMood buddyMood;
  final ClawdPageContextSnapshot homeSnapshot;
  final ValueNotifier<ClawdStageAnchor> stageAnchor;
  final ValueListenable<double>? scrollOffsetListenable;
  final GlobalKey statusRowKey;
  final GlobalKey? statusControlKey;
  final GlobalKey? summaryKey;
  final ValueListenable<bool>? speechCoveringListenable;
  final HomeSyncPresentation sync;
  final SyncPhase syncPhase;
  final String statusText;
  final AssignmentSyncStage? syncStage;
  final bool syncBusyWithBuddy;
  final bool showDueSummary;
  final HomeDueSummary dueSummary;
  final List<DailyPlanItem> plans;
  final int? completedPlanCount;
  final HomeUpcomingExam? upcomingExam;
  final bool filtersActive;
  final String query;
  final AssignmentTypeFilter typeFilter;
  final AssignmentDeadlineFilter deadlineFilter;
  final String? courseKey;
  final HomeSortOrder sortOrder;
  final List<HomeCourseFilterOption> courseOptions;
  final String syncProgressLabel;
  final bool hasTimelineItems;
  final VoidCallback onOpenAgenda;
  final VoidCallback onRefresh;
  final VoidCallback onRetrySync;
  final VoidCallback onOpenSyncIssues;
  final VoidCallback onToggleNearDueFilter;
  final VoidCallback onToggleSound;
  final void Function(BuildContext anchorContext) onOpenMoreMenu;
  final VoidCallback onExitRecoveryScope;
  final VoidCallback onOpenPlan;
  final VoidCallback onToggleUpcomingExam;
  final VoidCallback onOpenFilters;
  final Future<void> Function(
    HomeSortOrder order,
    int openingEpoch,
    String? openingAccount,
  )
  onSelectSortOrder;
  final VoidCallback? onAddManual;
  final VoidCallback onClearQuery;
  final VoidCallback onClearType;
  final VoidCallback onClearDeadline;
  final VoidCallback onClearCourse;
  final VoidCallback onResetAllFilters;

  @override
  Widget build(BuildContext context) {
    final recoveryActive = recoveryLabel != null;
    final activeFilterCount =
        (query.trim().isNotEmpty ? 1 : 0) +
        (typeFilter != AssignmentTypeFilter.all ? 1 : 0) +
        (deadlineFilter != AssignmentDeadlineFilter.all ? 1 : 0) +
        (courseKey != null ? 1 : 0);
    final singleCondition = filtersActive
        ? homeSingleFilterCondition(
            query: query,
            typeFilter: typeFilter,
            deadlineFilter: deadlineFilter,
            courseKey: courseKey,
            options: courseOptions,
            onClearQuery: onClearQuery,
            onClearType: onClearType,
            onClearDeadline: onClearDeadline,
            onClearCourse: onClearCourse,
          )
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeTitleHeaderRow(
          controller: controller,
          showPixelBuddy: showPixelBuddy,
          busy: busy,
          reduceMotion: reduceMotion,
          recoveryActive: recoveryActive,
          syncErrorOrPending: syncErrorOrPending,
          soundEnabled: displayPrefs.soundEnabled,
          buddyMood: buddyMood,
          homeSnapshot: homeSnapshot,
          stageAnchor: stageAnchor,
          scrollOffsetListenable: scrollOffsetListenable,
          onOpenAgenda: onOpenAgenda,
          onRefresh: onRefresh,
          onToggleSound: onToggleSound,
          onOpenMoreMenu: onOpenMoreMenu,
        ),
        const SizedBox(height: JournalSpacing.xxs),
        if (speechCoveringListenable != null)
          ValueListenableBuilder<bool>(
            valueListenable: speechCoveringListenable!,
            builder: (context, speechCovering, _) => HomeSyncStatusRow(
              statusRowKey: statusRowKey,
              statusControlKey: statusControlKey,
              summaryKey: summaryKey,
              speechCovering: speechCovering,
              sync: sync,
              syncPhase: syncPhase,
              statusText: statusText,
              syncStage: syncStage,
              syncBusyWithBuddy: syncBusyWithBuddy,
              reduceMotion: reduceMotion,
              busy: busy,
              showDueSummary: showDueSummary,
              dueSummary: dueSummary,
              nearDueActive:
                  deadlineFilter == AssignmentDeadlineFilter.next7Days,
              controller: controller,
              onRetrySync: onRetrySync,
              onOpenSyncIssues: onOpenSyncIssues,
              onToggleNearDueFilter: onToggleNearDueFilter,
            ),
          )
        else
          HomeSyncStatusRow(
            statusRowKey: statusRowKey,
            statusControlKey: statusControlKey,
            summaryKey: summaryKey,
            sync: sync,
            syncPhase: syncPhase,
            statusText: statusText,
            syncStage: syncStage,
            syncBusyWithBuddy: syncBusyWithBuddy,
            reduceMotion: reduceMotion,
            busy: busy,
            showDueSummary: showDueSummary,
            dueSummary: dueSummary,
            nearDueActive: deadlineFilter == AssignmentDeadlineFilter.next7Days,
            controller: controller,
            onRetrySync: onRetrySync,
            onOpenSyncIssues: onOpenSyncIssues,
            onToggleNearDueFilter: onToggleNearDueFilter,
          ),
        if (recoveryLabel != null) ...[
          const SizedBox(height: 6),
          HomeRecoveryHeader(
            scopeLabel: recoveryLabel!,
            count: recoveryItemCount,
            onExit: onExitRecoveryScope,
          ),
          const SizedBox(height: JournalSpacing.sm),
        ],
        if (plans.isNotEmpty)
          HomeTodayPlanBanner(
            doneCount: completedPlanCount ?? plans.where((p) => p.done).length,
            totalCount: plans.length,
            onTap: onOpenPlan,
          ),
        if (upcomingExam != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: HomeUpcomingExamStrip(
              upcomingExam: upcomingExam!,
              inExamView: typeFilter == AssignmentTypeFilter.exam,
              onTap: onToggleUpcomingExam,
            ),
          ),
        if (!recoveryActive) ...[
          const SizedBox(height: 6),
          HomeActionBar(
            filtersActive: filtersActive,
            activeFilterCount: activeFilterCount,
            sortOrder: sortOrder,
            displayPrefs: displayPrefs,
            accountEpoch: accountEpoch,
            account: account,
            onOpenFilters: onOpenFilters,
            onSelectSortOrder: onSelectSortOrder,
            onAddManual: onAddManual,
            conditionLabel: singleCondition?.$1,
            onClearCondition: singleCondition?.$2,
          ),
          AnimatedSize(
            duration: JournalLayout.motionDuration(context),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: filtersActive && singleCondition == null
                ? Padding(
                    padding: const EdgeInsets.only(top: JournalSpacing.sm),
                    child: ActiveFilterSummaryBar(
                      query: query,
                      typeFilter: typeFilter,
                      deadlineFilter: deadlineFilter,
                      courseKey: courseKey,
                      options: courseOptions,
                      onClearQuery: onClearQuery,
                      onClearType: onClearType,
                      onClearDeadline: onClearDeadline,
                      onClearCourse: onClearCourse,
                      onResetAll: onResetAllFilters,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
        if (busy)
          HomeSyncProgressBanner(
            reduceMotion: reduceMotion,
            label: syncProgressLabel,
          ),
        if (hasTimelineItems && !recoveryActive)
          SizedBox(height: displayPrefs.compact ? 6 : 12),
      ],
    );
  }
}
