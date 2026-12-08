import 'package:flutter/material.dart';

import '../app/journal.dart';
import 'package:journal_core/journal_core.dart';
import '../domain/scope/journal_scope.dart';
import 'widgets/appearance_controls.dart';
import 'widgets/journal_grouped_card.dart';
import 'widgets/journal_picker_sheet.dart';

class DisplaySettingsScreen extends StatelessWidget {
  const DisplaySettingsScreen({super.key, this.display});
  final DisplayPreferencesActions? display;

  String _rangeLabel(WidgetRange range) => switch (range) {
    WidgetRange.all => '全部未完成',
    WidgetRange.today => '今天剩余',
    WidgetRange.week => '未来7天（含今天）',
  };

  String _clawdVisibilitySubtitle(ClawdVisibilityMode mode) => switch (mode) {
    ClawdVisibilityMode.allPrimaryTabs => '在首页文字舞台与日历、统计、我的顶栏展示 Clawd',
    ClawdVisibilityMode.homeOnly => '仅在首页「课业手记」文字舞台展示 Clawd',
    ClawdVisibilityMode.off => '隐藏全部主页面与顶栏的像素伙伴',
  };

  @override
  Widget build(BuildContext context) {
    final displayActions = display ?? JournalScope.displayOf(context);
    return AnimatedBuilder(
      animation: displayActions.displayListenable,
      builder: (context, _) {
        final journal = Journal.of(context);
        final d = displayActions.display;
        return Scaffold(
          backgroundColor: journal.paper,
          appBar: AppBar(
            backgroundColor: journal.paper,
            title: const Text('显示与小组件'),
          ),
          body: ListView(
            padding: JournalLayout.subpagePadding(context, top: 12),
            children: [
              JournalGroupedCard(
                title: '首页显示',
                dividerIndent: 16,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SwitchListTile(
                        contentPadding: journalSwitchTilePadding,
                        title: Text('紧凑密度', style: journal.entryTitle),
                        subtitle: Text(
                          '单行标题并收紧间距，一屏展示更多',
                          style: journal.metadata,
                        ),
                        value: d.compact,
                        onChanged: (v) => saveDisplaySetting(
                          context,
                          displayActions,
                          displayActions.display.copyWith(compact: v),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          JournalSpacing.lg,
                          JournalSpacing.xxs,
                          JournalSpacing.lg,
                          14,
                        ),
                        child: _DensityPreview(compact: d.compact),
                      ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: journalSwitchTilePadding,
                    title: Text('显示倒计时', style: journal.entryTitle),
                    subtitle: Text(
                      '关闭时按日期显示；待确认截止仍保留提示',
                      style: journal.metadata,
                    ),
                    value: d.countdown,
                    onChanged: (v) => saveDisplaySetting(
                      context,
                      displayActions,
                      displayActions.display.copyWith(countdown: v),
                    ),
                  ),
                  JournalGroupTile(
                    key: const ValueKey('display-pixel-buddy-mode'),
                    title: '像素伙伴 Clawd',
                    subtitle: _clawdVisibilitySubtitle(d.clawdVisibility),
                    trailingText: d.clawdVisibility.label,
                    onTap: () async {
                      final picked =
                          await showJournalPickerSheet<ClawdVisibilityMode>(
                            context,
                            title: '像素伙伴显示范围',
                            selectedValue: d.clawdVisibility,
                            searchable: false,
                            displayPrefs: d,
                            options: const [
                              JournalPickerOption(
                                value: ClawdVisibilityMode.allPrimaryTabs,
                                label: '全部主页面',
                                subtitle: '在首页文字舞台与日历、统计、我的顶栏轻客串',
                              ),
                              JournalPickerOption(
                                value: ClawdVisibilityMode.homeOnly,
                                label: '仅首页',
                                subtitle: '仅在首页「课业手记」文字舞台与悬浮顶栏展示',
                              ),
                              JournalPickerOption(
                                value: ClawdVisibilityMode.off,
                                label: '关闭',
                                subtitle: '隐藏全部主页面与顶栏的像素伙伴',
                              ),
                            ],
                          );
                      if (picked != null && context.mounted) {
                        await saveDisplaySetting(
                          context,
                          displayActions,
                          displayActions.display.copyWith(
                            clawdVisibility: picked,
                          ),
                        );
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 14),
              JournalGroupedCard(
                title: '桌面小组件',
                infoTitle: '桌面小组件规则说明',
                infoItems: const [
                  '桌面小组件按网格高度自动展示前 2、4 或 6 条已关注课程的未完成课业，不跟随首页课程筛选。',
                  '“今天剩余”与“未来7天”仅包含时间可信且尚未截止或开考的项目；“全部未完成”保留待确认与逾期项。',
                  '时间均以北京时间为准，在保存设置、同步或后台检查后自动更新。',
                ],
                children: [
                  JournalGroupTile(
                    key: ValueKey('widget-range-${d.widgetRange.name}'),
                    icon: Icons.widgets_rounded,
                    title: '桌面小组件范围',
                    trailingText: _rangeLabel(d.widgetRange),
                    onTap: () async {
                      final picked = await showJournalPickerSheet<WidgetRange>(
                        context,
                        title: '桌面小组件范围',
                        selectedValue: d.widgetRange,
                        searchable: false,
                        displayPrefs: d,
                        options: const [
                          JournalPickerOption(
                            value: WidgetRange.all,
                            label: '全部未完成',
                            subtitle: '保留待确认与已逾期项目',
                          ),
                          JournalPickerOption(
                            value: WidgetRange.today,
                            label: '今天剩余',
                            subtitle: '仅含今天内未截止或未开考的可信项目',
                          ),
                          JournalPickerOption(
                            value: WidgetRange.week,
                            label: '未来7天（含今天）',
                            subtitle: '仅含 7 天内可信且尚未截止的项目',
                          ),
                        ],
                      );
                      if (picked != null && context.mounted) {
                        await saveDisplaySetting(
                          context,
                          displayActions,
                          displayActions.display.copyWith(widgetRange: picked),
                        );
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 14),
              JournalGroupedCard(
                title: '字体',
                children: [
                  for (final choice in FontChoice.values)
                    _FontChoiceTile(
                      key: ValueKey('display-font-${choice.name}'),
                      choice: choice,
                      selected: d.fontChoice == choice,
                      onTap: () => saveDisplaySetting(
                        context,
                        displayActions,
                        displayActions.display.copyWith(fontChoice: choice),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// One selectable font. The preview line always uses the option's own family
/// so both choices can be compared before switching.
class _FontChoiceTile extends StatelessWidget {
  const _FontChoiceTile({
    super.key,
    required this.choice,
    required this.selected,
    required this.onTap,
  });

  final FontChoice choice;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final previewStyle = Journal.withFamily(journal.entryTitle, choice)
        .copyWith(
          fontFamily: choice == FontChoice.system
              ? Journal.systemPreviewFamily
              : Journal.displayFamily,
          color: journal.ink,
        );
    return Semantics(
      button: true,
      selected: selected,
      label: choice.label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: JournalSpacing.lg,
                vertical: 10,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '课业手记 08:14',
                          key: ValueKey('font-preview-${choice.name}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: previewStyle,
                        ),
                        const SizedBox(height: JournalSpacing.xxs),
                        Text(choice.label, style: journal.metadata),
                      ],
                    ),
                  ),
                  const SizedBox(width: JournalSpacing.sm),
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: selected
                        ? Icon(
                            Icons.check_rounded,
                            key: ValueKey('font-selected-${choice.name}'),
                            size: 22,
                            color: journal.accent,
                          )
                        : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DensityPreview extends StatelessWidget {
  const _DensityPreview({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final titleStyle = (compact ? journal.body : journal.entryTitle).copyWith(
      fontWeight: journal.entryTitle.fontWeight,
      height: compact ? 1.25 : 1.38,
    );
    final metaStyle = (compact ? journal.micro : journal.caption).copyWith(
      height: compact ? 1.3 : 1.4,
    );

    Widget previewRow(String clock, String title) => Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 3 : 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            clock,
            style: metaStyle.copyWith(
              color: journal.ink,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: compact ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: titleStyle,
                ),
                SizedBox(height: compact ? 1 : 3),
                Text(
                  compact ? '今天 23:59' : '今天 23:59 · 课程作业',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: metaStyle,
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return Semantics(
      container: true,
      liveRegion: true,
      excludeSemantics: true,
      label: compact ? '紧凑密度示意：单行标题，间距更紧' : '标准密度示意：标题最多两行',
      child: Container(
        key: const ValueKey('compact-density-preview'),
        padding: const EdgeInsets.fromLTRB(
          JournalSpacing.md,
          10,
          JournalSpacing.md,
          10,
        ),
        decoration: BoxDecoration(
          color: journal.parchment,
          borderRadius: JournalRadius.smBorder,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '密度示意',
                    style: journal.microBadge.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  compact ? '紧凑' : '标准',
                  style: journal.microBadge.copyWith(
                    fontWeight: FontWeight.w600,
                    color: compact ? journal.accent : journal.muted,
                  ),
                ),
              ],
            ),
            SizedBox(height: compact ? 3 : 6),
            previewRow('09:00', '高等数学 · 第三章习题与课堂笔记'),
            previewRow('14:30', '大学物理 · 实验报告'),
          ],
        ),
      ),
    );
  }
}
