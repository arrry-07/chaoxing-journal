import 'package:flutter/material.dart';

import '../../app/journal.dart';
import '../../demo/demo_data_catalog.dart';
import '../widgets/assignment_card.dart';
import '../widgets/coursework_status_pill.dart';
import '../widgets/journal_buttons.dart';
import '../widgets/journal_empty_state.dart';
import '../widgets/journal_feature_card.dart';
import '../widgets/journal_grouped_card.dart';
import '../widgets/journal_segmented_control.dart';
import '../widgets/journal_subpage_scaffold.dart';

/// Offline design-system & component showcase registered only under
/// `kDebugMode || BuildEnvConfig.demoMode` (`/debug/gallery`).
class ComponentGalleryScreen extends StatefulWidget {
  const ComponentGalleryScreen({super.key});

  @override
  State<ComponentGalleryScreen> createState() => _ComponentGalleryScreenState();
}

class _ComponentGalleryScreenState extends State<ComponentGalleryScreen> {
  int _selectedSegment = 0;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final sampleAssignments = DemoDataCatalog.demoAssignments();
    final primarySample = sampleAssignments.first;

    return JournalSubpageScaffold(
      title: '组件画廊 · 设计刻度',
      body: ListView(
        padding: JournalLayout.subpagePadding(context),
        children: [
          JournalGroupedCard(
            title: '间距刻度 · JournalSpacing',
            padding: const EdgeInsets.all(JournalSpacing.lg),
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final entry in const <(String, double)>[
                    ('xxs', JournalSpacing.xxs),
                    ('xs', JournalSpacing.xs),
                    ('sm', JournalSpacing.sm),
                    ('md', JournalSpacing.md),
                    ('lg', JournalSpacing.lg),
                    ('xl', JournalSpacing.xl),
                    ('xxl', JournalSpacing.xxl),
                    ('section', JournalSpacing.section),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: JournalSpacing.xs),
                      child: Row(
                        children: [
                          SizedBox(
                            width: JournalSpacing.section * 2.5,
                            child: Text(
                              '${entry.$1} (${entry.$2.toInt()})',
                              style: journal.caption,
                            ),
                          ),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: journal.accent,
                              borderRadius: JournalRadii.xsBorder,
                            ),
                            child: SizedBox(
                              width: entry.$2 * 4,
                              height: JournalSpacing.sm,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: JournalSpacing.md),
          JournalGroupedCard(
            title: '圆角与动效时长 · JournalRadii / JournalDurations',
            padding: const EdgeInsets.all(JournalSpacing.lg),
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: JournalSpacing.sm,
                    runSpacing: JournalSpacing.sm,
                    children: [
                      for (final item in const <(String, BorderRadius)>[
                        ('xs · 6', JournalRadii.xsBorder),
                        ('sm · 10', JournalRadii.smBorder),
                        ('md · 14', JournalRadii.mdBorder),
                        ('lg · 18', JournalRadii.lgBorder),
                        ('xl · 24', JournalRadii.xlBorder),
                        ('full · 999', JournalRadii.fullBorder),
                      ])
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: journal.parchment,
                            borderRadius: item.$2,
                            border: Border.all(color: journal.controlBorder),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: JournalSpacing.md,
                              vertical: JournalSpacing.xs,
                            ),
                            child: Text(item.$1, style: journal.caption),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: JournalSpacing.md),
                  Wrap(
                    spacing: JournalSpacing.sm,
                    runSpacing: JournalSpacing.xs,
                    children: [
                      for (final dur in const <(String, Duration)>[
                        ('fast', JournalDurations.fast),
                        ('normal', JournalDurations.normal),
                        ('medium', JournalDurations.medium),
                        ('sheetEnter', JournalDurations.sheetEnter),
                        ('slow', JournalDurations.slow),
                      ])
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: journal.sage,
                            borderRadius: JournalRadii.fullBorder,
                            border: Border.all(color: journal.sageBorder),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: JournalSpacing.sm,
                              vertical: JournalSpacing.xs,
                            ),
                            child: Text(
                              '${dur.$1} ${dur.$2.inMilliseconds}ms',
                              style: journal.caption.copyWith(
                                color: journal.ink,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: JournalSpacing.md),
          JournalGroupedCard(
            title: '表面与语义色板 · JournalPalette',
            padding: const EdgeInsets.all(JournalSpacing.lg),
            children: [
              Wrap(
                spacing: JournalSpacing.sm,
                runSpacing: JournalSpacing.sm,
                children: [
                  for (final swatch in <(String, Color)>[
                    ('paper', journal.paper),
                    ('sheet', journal.sheet),
                    ('parchment', journal.parchment),
                    ('ink', journal.ink),
                    ('accent', journal.accent),
                    ('berry', journal.berry),
                    ('exam', journal.examOrange),
                    ('todo', journal.todoGreen),
                    ('ochre', journal.ochre),
                    ('overdue', journal.overdueSky),
                  ])
                    _SwatchChip(label: swatch.$1, color: swatch.$2),
                ],
              ),
            ],
          ),
          const SizedBox(height: JournalSpacing.md),
          JournalGroupedCard(
            title: '按钮、分段与状态胶囊',
            padding: const EdgeInsets.all(JournalSpacing.lg),
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  JournalSegmentedControl<int>(
                    selected: _selectedSegment,
                    onChanged: (value) =>
                        setState(() => _selectedSegment = value),
                    options: const [
                      JournalSegmentOption(value: 0, label: '全部'),
                      JournalSegmentOption(value: 1, label: '近期'),
                      JournalSegmentOption(value: 2, label: '待办'),
                    ],
                  ),
                  const SizedBox(height: JournalSpacing.md),
                  Row(
                    children: [
                      Expanded(
                        child: JournalPrimaryButton(
                          label: '主要动作',
                          icon: Icons.check_circle_rounded,
                          onPressed: () {},
                        ),
                      ),
                      const SizedBox(width: JournalSpacing.sm),
                      Expanded(
                        child: JournalSecondaryButton(
                          label: '次要动作',
                          icon: Icons.tune_rounded,
                          onPressed: () {},
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: JournalSpacing.md),
                  Wrap(
                    spacing: JournalSpacing.sm,
                    runSpacing: JournalSpacing.xs,
                    children: [
                      JournalPillButton(
                        label: '激活胶囊',
                        active: true,
                        onPressed: () {},
                      ),
                      JournalPillButton(
                        label: '常规胶囊',
                        active: false,
                        onPressed: () {},
                      ),
                      const CourseworkStatusPill(
                        label: '今天截止',
                        tone: CourseworkPillTone.urgentToday,
                      ),
                      const CourseworkStatusPill(
                        label: '考试',
                        tone: CourseworkPillTone.exam,
                      ),
                      const CourseworkStatusPill(
                        label: '待办',
                        tone: CourseworkPillTone.todo,
                      ),
                      const CourseworkStatusPill(
                        label: '已完成',
                        tone: CourseworkPillTone.completed,
                      ),
                      const CourseworkStatusPill(
                        label: '待确认',
                        tone: CourseworkPillTone.unconfirmed,
                      ),
                      const CourseworkStatusPill(
                        label: '已逾期',
                        tone: CourseworkPillTone.overdue,
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: JournalSpacing.md),
          JournalGroupedCard(
            title: '课业卡片样本 · AssignmentCard',
            children: [
              AssignmentCard(
                assignment: primarySample,
                now: DemoDataCatalog.fixedNow,
                onTap: () {},
                showDivider: false,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: JournalSpacing.lg,
                  vertical: JournalSpacing.md,
                ),
              ),
            ],
          ),
          const SizedBox(height: JournalSpacing.md),
          JournalFeatureCard(
            icon: Icons.school_rounded,
            title: '功能入口卡 · JournalFeatureCard',
            subtitle: '用于个人页与校园服务模块扩展位',
            badge: '规范样本',
            onTap: () {},
          ),
          const SizedBox(height: JournalSpacing.md),
          const JournalEmptyState(
            icon: Icons.inbox_rounded,
            title: '空态卡片 · JournalEmptyState',
            subtitle: '列表无待处理事项时保持纸面留白与单动作引导',
          ),
          const SizedBox(height: JournalSpacing.md),
          JournalGroupedCard(
            title: '字体层级 · Typography',
            padding: const EdgeInsets.all(JournalSpacing.lg),
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('tabTitle · 主标签大标题', style: journal.tabTitle),
                  const SizedBox(height: JournalSpacing.xs),
                  Text('pageTitle · 二级页标题', style: journal.pageTitle),
                  const SizedBox(height: JournalSpacing.xs),
                  Text('section · 分区标题', style: journal.section),
                  const SizedBox(height: JournalSpacing.xs),
                  Text('entryTitle · 课业卡片主标题', style: journal.entryTitle),
                  const SizedBox(height: JournalSpacing.xs),
                  Text('body · 正文说明与备注文本', style: journal.body),
                  const SizedBox(height: JournalSpacing.xs),
                  Text('metadata · 课程与状态元信息', style: journal.metadata),
                  const SizedBox(height: JournalSpacing.xs),
                  Text('caption · 辅助注释与时间戳', style: journal.caption),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SwatchChip extends StatelessWidget {
  const _SwatchChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: journal.parchment,
        borderRadius: JournalRadii.smBorder,
        border: Border.all(color: journal.cardBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: JournalSpacing.sm,
          vertical: JournalSpacing.xs,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(color: journal.controlBorder),
              ),
              child: const SizedBox.square(dimension: JournalSpacing.md),
            ),
            const SizedBox(width: JournalSpacing.xs),
            Text(label, style: journal.caption),
          ],
        ),
      ),
    );
  }
}
