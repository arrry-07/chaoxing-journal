import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../app/journal.dart';
import 'package:journal_core/journal_core.dart';
import '../domain/scope/journal_scope.dart';
import 'widgets/journal_grouped_card.dart';
import 'widgets/journal_info_popover.dart';
import 'widgets/journal_sliver_grouped_card.dart';

class AssignmentChangesScreen extends StatelessWidget {
  const AssignmentChangesScreen({super.key, this.sync});
  final SyncStatusFeed? sync;

  String _formatBeijing(DateTime at, DateTime nowBeijing) {
    final bj = AssignmentQuery.beijing(at);
    final fmt = bj.year != nowBeijing.year ? 'yyyy年M月d日 HH:mm' : 'M月d日 HH:mm';
    return DateFormat(fmt).format(bj);
  }

  String _deadline(String raw, DateTime nowBeijing, {bool? noDeadline}) {
    final at = DateTime.tryParse(raw);
    if (at != null) {
      return _formatBeijing(at, nowBeijing);
    }
    return noDeadline == true ? '未设置截止' : '待确认';
  }

  ({String label, IconData icon, Color color, Color pillBg}) _meta(
    SyncStatusFeed syncFeed,
    AssignmentChange event,
    JournalPalette journal,
  ) {
    final item = syncFeed.findAnyAssignment(event.assignmentId);
    final publishedLabel = item == null
        ? '新增课业'
        : item.isExam
        ? '新增考试'
        : item.isSupportedClassroomTask
        ? '新增课堂任务'
        : '新增课业';
    return switch (event.kind) {
      AssignmentChangeKind.published => (
        label: publishedLabel,
        icon: Icons.add_circle_outline_rounded,
        color: journal.accent,
        pillBg: journal.sage,
      ),
      AssignmentChangeKind.deadline => (
        label: '截止调整',
        icon: Icons.event_rounded,
        color: journal.ochre,
        pillBg: journal.ochreBg,
      ),
      AssignmentChangeKind.status => (
        label: '状态变更',
        icon: Icons.task_alt_rounded,
        color: journal.ink,
        pillBg: journal.parchment,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final syncFeed = sync ?? JournalScope.syncOf(context);
    return AnimatedBuilder(
      animation: syncFeed.listenable,
      builder: (context, _) {
        final journal = Journal.of(context);
        final events = syncFeed.changes;
        return Scaffold(
          backgroundColor: journal.paper,
          appBar: AppBar(
            backgroundColor: journal.paper,
            leading: IconButton(
              tooltip: '返回',
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () {
                final router = GoRouter.maybeOf(context);
                if (router != null && router.canPop()) {
                  router.pop();
                } else if (Navigator.of(context).canPop()) {
                  Navigator.of(context).pop();
                } else {
                  router?.go('/profile/records');
                }
              },
            ),
            title: const Text('作业变化'),
            actions: const [
              JournalInfoButton(
                title: '变化记录说明',
                items: ['保留最近 200 条本机课业变化记录。', '首次完整同步会建立基线；同步读取失败不代表没有作业。'],
              ),
              SizedBox(width: JournalSpacing.xs),
            ],
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540),
              child: Builder(
                builder: (context) {
                  final pad = JournalLayout.subpagePadding(context);
                  final nowBeijing = AssignmentQuery.beijing(DateTime.now());
                  return CustomScrollView(
                    slivers: [
                      if (events.isEmpty)
                        SliverPadding(
                          padding: pad,
                          sliver: SliverToBoxAdapter(
                            child: JournalGroupedCard(
                              padding: const EdgeInsets.all(JournalSpacing.xl),
                              children: [
                                Text(
                                  '暂无变化记录。下次同步后，有新增课业或可信时间、提交状态变化时会显示在这里。',
                                  style: journal.metadata,
                                ),
                              ],
                            ),
                          ),
                        )
                      else ...[
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            pad.left + 4,
                            pad.top,
                            pad.right,
                            JournalSpacing.sm,
                          ),
                          sliver: SliverToBoxAdapter(
                            child: Text('以下时间均为北京时间', style: journal.metadata),
                          ),
                        ),
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            pad.left,
                            0,
                            pad.right,
                            pad.bottom,
                          ),
                          sliver: JournalSliverGroupedCard(
                            dividerIndent: 52,
                            itemCount: events.length,
                            itemBuilder: (context, index) => _buildEventTile(
                              context,
                              syncFeed,
                              journal,
                              events[index],
                              nowBeijing,
                            ),
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildEventTile(
    BuildContext context,
    SyncStatusFeed syncFeed,
    JournalPalette journal,
    AssignmentChange event,
    DateTime nowBeijing,
  ) {
    final meta = _meta(syncFeed, event, journal);
    final summary = switch (event.kind) {
      AssignmentChangeKind.published => event.after,
      AssignmentChangeKind.deadline =>
        '截止：${_deadline(event.before, nowBeijing, noDeadline: event.beforeNoDeadline)} → ${_deadline(event.after, nowBeijing, noDeadline: event.afterNoDeadline)}',
      AssignmentChangeKind.status => '${event.before} → ${event.after}',
    };
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => GoRouter.maybeOf(
          context,
        )?.push('/assignments/${Uri.encodeComponent(event.assignmentId)}'),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: JournalSpacing.lg,
            vertical: 14,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: JournalSpacing.xxs),
                child: Icon(meta.icon, color: meta.color, size: 21),
              ),
              const SizedBox(width: JournalSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: JournalSpacing.sm,
                            vertical: JournalSpacing.xxs,
                          ),
                          decoration: BoxDecoration(
                            color: meta.pillBg,
                            borderRadius: JournalRadii.smBorder,
                          ),
                          child: Text(
                            meta.label,
                            style: journal.caption.copyWith(
                              color: meta.color,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        Text(
                          _formatBeijing(event.at, nowBeijing),
                          style: journal.metadata.copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(event.title, style: journal.entryTitle),
                    if (event.courseName.trim().isNotEmpty) ...[
                      const SizedBox(height: JournalSpacing.xxs),
                      Text(event.courseName, style: journal.metadata),
                    ],
                    if (summary.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        summary,
                        style: journal.metadata.copyWith(color: journal.ink),
                      ),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: JournalSpacing.xxs),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: journal.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
