import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/journal.dart';
import '../../app/journal_motion.dart';
import 'package:journal_core/journal_core.dart';
import '../../domain/scope/journal_scope.dart';
import 'home_action_bar.dart';
import 'home_course_filter_row.dart';
import 'home_course_picker_projection.dart';
import 'journal_buttons.dart';
import 'journal_grouped_card.dart';
import 'journal_modal_sheet.dart';
import 'journal_picker_sheet.dart';
import 'journal_search_field.dart';

class HomeFilterSelection {
  const HomeFilterSelection({
    required this.query,
    required this.courseKey,
    required this.deadline,
    required this.type,
    required this.sortOrder,
  });

  final String query;
  final String? courseKey;
  final AssignmentDeadlineFilter deadline;
  final AssignmentTypeFilter type;
  final HomeSortOrder sortOrder;
}

Future<HomeFilterSelection?> showHomeFilterSheet({
  required BuildContext context,
  required HomeCourseworkFeed home,
  required DisplayPreferencesActions display,
  required HomeFilters initialFilters,
  DateTime Function()? clock,
}) {
  InteractionFeedback.trigger(display.display);
  return showJournalModalSheet<HomeFilterSelection>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => _HomeFilterSheetBody(
      home: home,
      display: display,
      initialFilters: initialFilters,
      clock: clock,
    ),
  );
}

class _HomeFilterSheetBody extends StatefulWidget {
  const _HomeFilterSheetBody({
    required this.home,
    required this.display,
    required this.initialFilters,
    this.clock,
  });

  final HomeCourseworkFeed home;
  final DisplayPreferencesActions display;
  final HomeFilters initialFilters;
  final DateTime Function()? clock;

  @override
  State<_HomeFilterSheetBody> createState() => _HomeFilterSheetBodyState();
}

class _HomeFilterSheetBodyState extends State<_HomeFilterSheetBody> {
  late final TextEditingController _controller;
  late String _query;
  String? _courseKey;
  late AssignmentDeadlineFilter _deadline;
  late AssignmentTypeFilter _type;
  late HomeSortOrder _sortOrder;
  HomeCoursePickerProjection? _cachedProjection;
  Object? _cachedCatalog;
  Object? _cachedCourses;
  Object? _cachedTermCatalog;
  Object? _cachedCoursework;
  Object? _cachedNotebookEntries;
  int? _cachedAccountEpoch;
  String? _cachedCourseKey;
  int? _cachedNowMinute;

  @override
  void initState() {
    super.initState();
    _query = widget.initialFilters.query;
    final rawCourseKey = widget.initialFilters.courseKey;
    _courseKey =
        rawCourseKey != null && widget.home.termCatalog.isBlocked(rawCourseKey)
        ? null
        : rawCourseKey;
    _deadline = widget.initialFilters.deadline;
    _type = normalizedHomeType(widget.initialFilters.type);
    _sortOrder = normalizedHomeSort(widget.initialFilters.sortOrder);
    _controller = TextEditingController(text: _query);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _effectiveCourseKey(HomeCourseworkFeed home) {
    final key = _courseKey;
    if (key != null && home.termCatalog.isBlocked(key)) return null;
    return key;
  }

  HomeCoursePickerProjection _coursePickerProjection(HomeCourseworkFeed home) {
    final now = widget.clock?.call() ?? DateTime.now();
    final nowMinute = now.millisecondsSinceEpoch ~/ 60000;
    final effectiveKey = _effectiveCourseKey(home);
    final catalog = home.homeCatalogAssignments;
    final courses = home.courses;
    final termCatalog = home.termCatalog;
    final coursework = home.courseworkState;
    final entries = home.isAuthenticated ? home.notebook.entries : null;
    final epoch = home.accountEpoch;
    final cached = _cachedProjection;
    if (cached != null &&
        identical(_cachedCatalog, catalog) &&
        identical(_cachedCourses, courses) &&
        identical(_cachedTermCatalog, termCatalog) &&
        identical(_cachedCoursework, coursework) &&
        identical(_cachedNotebookEntries, entries) &&
        _cachedAccountEpoch == epoch &&
        _cachedCourseKey == effectiveKey &&
        _cachedNowMinute == nowMinute) {
      return cached;
    }
    final next = computeHomeCoursePickerProjection(
      home: home,
      now: now,
      selectedCourseKey: effectiveKey,
    );
    _cachedProjection = next;
    _cachedCatalog = catalog;
    _cachedCourses = courses;
    _cachedTermCatalog = termCatalog;
    _cachedCoursework = coursework;
    _cachedNotebookEntries = entries;
    _cachedAccountEpoch = epoch;
    _cachedCourseKey = effectiveKey;
    _cachedNowMinute = nowMinute;
    return next;
  }

  @override
  Widget build(BuildContext context) {
    final home = widget.home;
    final display = widget.display;
    final journal = Journal.of(context);
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        home.listenable,
        display.displayListenable,
      ]),
      builder: (context, _) {
        final effectiveCourseKey = _effectiveCourseKey(home);
        final courseOptions = _coursePickerProjection(home).options;
        final selectedCourseLabel = effectiveCourseKey == null
            ? '全部课程'
            : courseOptions
                      .where((o) => o.courseKey == effectiveCourseKey)
                      .firstOrNull
                      ?.label ??
                  '全部课程';
        final media = MediaQuery.of(context);
        void submitSelection() => Navigator.pop(
          context,
          HomeFilterSelection(
            query: _query,
            courseKey: effectiveCourseKey,
            deadline: _deadline,
            type: _type,
            sortOrder: _sortOrder,
          ),
        );
        final scale = media.textScaler.scale(1.0);
        final minChromeHeight = 176.0 + 48.0 * scale;
        Widget buildHeaderWidget(JournalSheetGrabWrapper wrapGrabArea) =>
            wrapGrabArea(
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  JournalSpacing.xl,
                  JournalSpacing.md,
                  JournalSpacing.lg,
                  JournalSpacing.md,
                ),
                child: JournalModalSheetHeader(
                  title: '搜索、筛选与排序',
                  handleKey: const ValueKey('home-filter-drag-handle'),
                  onClose: () => Navigator.pop(context),
                ),
              ),
            );
        final footerWidget = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Divider(height: 0.6, thickness: 0.6, color: journal.divider),
            Padding(
              padding: JournalLayout.subpagePadding(
                context,
                horizontal: 20,
                top: 10,
                bottom: 16,
              ),
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed:
                        (_query.trim().isEmpty &&
                            effectiveCourseKey == null &&
                            _deadline == AssignmentDeadlineFilter.all &&
                            _type == AssignmentTypeFilter.all)
                        ? null
                        : () => setState(() {
                            _query = '';
                            _courseKey = null;
                            _deadline = AssignmentDeadlineFilter.all;
                            _type = AssignmentTypeFilter.all;
                            _controller.clear();
                          }),
                    child: const Text('清空筛选'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: submitSelection,
                    style: FilledButton.styleFrom(enableFeedback: false),
                    child: const Text('应用'),
                  ),
                ],
              ),
            ),
          ],
        );
        final bodyFields = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            JournalSearchField(
              controller: _controller,
              query: _query,
              autofocus: widget.initialFilters.query.isNotEmpty,
              labelText: '搜索作业、任务、考试或课程',
              onChanged: (value) => setState(() => _query = value),
              onSubmitted: (_) => submitSelection(),
              onClear: () {
                JournalMotion.selectionTick(display.display);
                setState(() {
                  _query = '';
                  _controller.clear();
                });
              },
            ),
            const SizedBox(height: JournalSpacing.lg),
            Text('类型', style: journal.dayHeading),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in homeTypeFilterChoices)
                  ChoiceChip(
                    key: ValueKey('type-${option.name}'),
                    selected: _type == option,
                    onSelected: (_) {
                      JournalMotion.selectionTick(display.display);
                      setState(() => _type = option);
                    },
                    label: Text(option.label),
                  ),
              ],
            ),
            const SizedBox(height: JournalSpacing.lg),
            Text('期限', style: journal.dayHeading),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final filter in homeDeadlineFilterChoices)
                  ChoiceChip(
                    key: ValueKey('deadline-${filter.name}'),
                    selected: _deadline == filter,
                    onSelected: (_) {
                      JournalMotion.selectionTick(display.display);
                      setState(() => _deadline = filter);
                    },
                    label: Text(homeDeadlineFilterLabel(filter)),
                  ),
              ],
            ),
            const SizedBox(height: JournalSpacing.lg),
            HomeCourseFilterRow(
              key: const ValueKey('home-course-filter'),
              tapKey: ValueKey(
                'course-${home.accountEpoch}-${effectiveCourseKey ?? "all"}',
              ),
              value: selectedCourseLabel,
              selected: effectiveCourseKey != null,
              onClear: () => setState(() => _courseKey = null),
              onTap: () async {
                final initialOptions = _coursePickerProjection(home).options;
                JournalPickerLiveSnapshot<String> buildCoursePickerSnapshot() {
                  final projection = _coursePickerProjection(home);
                  final liveCourseOptions = projection.options;
                  final counts = projection.countsFor(_query, _type, _deadline);
                  final ordered = sortHomeCourseOptionsByCount(
                    liveCourseOptions,
                    counts,
                  );
                  return JournalPickerLiveSnapshot<String>(
                    options: [
                      const JournalPickerOption<String>(
                        value: '',
                        label: '全部课程',
                      ),
                      for (final option in ordered)
                        JournalPickerOption<String>(
                          key: ValueKey('course-option-${option.courseKey}'),
                          value: option.courseKey,
                          label: option.name,
                          subtitle: option.subtitle,
                          keywords: option.searchKeywords,
                          icon: courseIconFor(option.name),
                          trailingText: homeCourseCountLabel(
                            counts[option.courseKey] ?? 0,
                          ),
                        ),
                    ],
                    filterPredicate: (option, filterId) {
                      if (option.value.isEmpty) return true;
                      return home.termCatalog.matchesHomeCoursePicker(
                        option.value,
                        filterId,
                        hasVisibleItems: (counts[option.value] ?? 0) > 0,
                      );
                    },
                    filterNoticeBuilder: (filterId, filtered) =>
                        filterId == 'currentTerm' &&
                            filtered.every((o) => o.value.isEmpty) &&
                            liveCourseOptions.isNotEmpty
                        ? '本学期暂未识别出课程，可切换到「本学年」或「全部学期」查看'
                        : null,
                  );
                }

                final picked = await showJournalPickerSheet<String>(
                  context,
                  title: '课程筛选',
                  selectedValue: effectiveCourseKey ?? '',
                  searchable:
                      initialOptions.length > 5 ||
                      initialOptions.any((o) => o.teacherNames.isNotEmpty),
                  searchHint: '搜索课程或教师...',
                  displayPrefs: display.display,
                  filterOptions: const [
                    JournalPickerFilterOption(id: 'currentTerm', label: '本学期'),
                    JournalPickerFilterOption(
                      id: 'currentAcademicYear',
                      label: '本学年',
                    ),
                    JournalPickerFilterOption(id: 'pastTerms', label: '往期'),
                    JournalPickerFilterOption(id: 'allTerms', label: '全部学期'),
                  ],
                  initialFilterId: 'currentTerm',
                  refreshListenable: home.listenable,
                  liveBuilder: buildCoursePickerSnapshot,
                );
                if (picked != null && mounted) {
                  setState(() => _courseKey = picked == '' ? null : picked);
                }
              },
            ),
            const SizedBox(height: JournalSpacing.lg),
            Text('排序', style: journal.dayHeading),
            const SizedBox(height: JournalSpacing.sm),
            JournalGroupedCard(
              children: [
                RadioGroup<HomeSortOrder>(
                  groupValue: _sortOrder,
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => _sortOrder = value);
                    }
                  },
                  child: Column(
                    children: [
                      for (final order in homeSortOrderChoices)
                        RadioListTile<HomeSortOrder>(
                          key: ValueKey('sort-${order.name}'),
                          value: order,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: JournalSpacing.md,
                          ),
                          dense: true,
                          title: Text(
                            homeSortOrderLabel(order),
                            style: journal.time,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        );

        return Padding(
          padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
          child: JournalSheetRubberBand(
            fillColor: journal.sheetElevated,
            builder: (context, wrapGrabArea) {
              final headerWidget = buildHeaderWidget(wrapGrabArea);
              return LayoutBuilder(
                builder: (context, outerConstraints) {
                  final availableHeight = outerConstraints.hasBoundedHeight
                      ? math.max(0.0, outerConstraints.maxHeight)
                      : math.max(
                          0.0,
                          media.size.height -
                              media.padding.top -
                              media.viewInsets.bottom -
                              22.0,
                        );
                  final maxHeight = math.min(
                    availableHeight,
                    media.size.height * 0.88,
                  );
                  return ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxHeight),
                    child: Container(
                      decoration: BoxDecoration(
                        color: journal.sheetElevated,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(JournalRadius.xl),
                        ),
                        border: Border(
                          top: BorderSide(
                            color: journal.cardBorder,
                            width: 0.8,
                          ),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: LayoutBuilder(
                        builder: (context, innerConstraints) {
                          final scrollableFallback =
                              innerConstraints.maxHeight < minChromeHeight;
                          if (scrollableFallback) {
                            return SingleChildScrollView(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  headerWidget,
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      JournalSpacing.xl,
                                      JournalSpacing.xxs,
                                      JournalSpacing.xl,
                                      JournalSpacing.lg,
                                    ),
                                    child: bodyFields,
                                  ),
                                  footerWidget,
                                ],
                              ),
                            );
                          }
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              headerWidget,
                              Flexible(
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.fromLTRB(
                                    JournalSpacing.xl,
                                    JournalSpacing.xxs,
                                    JournalSpacing.xl,
                                    JournalSpacing.lg,
                                  ),
                                  child: bodyFields,
                                ),
                              ),
                              footerWidget,
                            ],
                          );
                        },
                      ),
                    ),
                  );
                },
              );
            },
          ),
        );
      },
    );
  }
}

/// Returns the label and clear action when exactly one home filter condition
/// is active, so the home action bar can show it inside the filter pill. With
/// zero or several conditions it returns null and [ActiveFilterSummaryBar]
/// keeps listing them. Labels match the summary bar tags.
(String, VoidCallback)? homeSingleFilterCondition({
  required String query,
  required AssignmentTypeFilter typeFilter,
  required AssignmentDeadlineFilter deadlineFilter,
  required String? courseKey,
  required List<HomeCourseFilterOption> options,
  required VoidCallback onClearQuery,
  required VoidCallback onClearType,
  required VoidCallback onClearDeadline,
  required VoidCallback onClearCourse,
}) {
  final conditions = <(String, VoidCallback)>[
    if (query.trim().isNotEmpty) ('关键词：${query.trim()}', onClearQuery),
    if (typeFilter != AssignmentTypeFilter.all)
      ('类型：${typeFilter.label}', onClearType),
    if (deadlineFilter != AssignmentDeadlineFilter.all)
      ('期限：${homeDeadlineFilterLabel(deadlineFilter)}', onClearDeadline),
    if (courseKey != null)
      (
        '课程：${options.where((option) => option.courseKey == courseKey).firstOrNull?.label ?? "已选课程"}',
        onClearCourse,
      ),
  ];
  return conditions.length == 1 ? conditions.single : null;
}

class ActiveFilterSummaryBar extends StatelessWidget {
  const ActiveFilterSummaryBar({
    super.key,
    required this.query,
    required this.typeFilter,
    required this.deadlineFilter,
    required this.courseKey,
    required this.options,
    required this.onClearQuery,
    required this.onClearType,
    required this.onClearDeadline,
    required this.onClearCourse,
    required this.onResetAll,
  });

  final String query;
  final AssignmentTypeFilter typeFilter;
  final AssignmentDeadlineFilter deadlineFilter;
  final String? courseKey;
  final List<HomeCourseFilterOption> options;
  final VoidCallback onClearQuery;
  final VoidCallback onClearType;
  final VoidCallback onClearDeadline;
  final VoidCallback onClearCourse;
  final VoidCallback onResetAll;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);

    Widget removableTag(String text, VoidCallback onRemove) => Semantics(
      container: true,
      button: true,
      label: '移除筛选：$text',
      onTap: onRemove,
      excludeSemantics: true,
      child: JournalPressableScale(
        pressScale: 0.97,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onRemove,
            enableFeedback: false,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              child: Align(
                alignment: Alignment.centerLeft,
                widthFactor: 1,
                heightFactor: 1,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: JournalSpacing.xs,
                  ),
                  decoration: BoxDecoration(
                    color: journal.sage,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: journal.caption.copyWith(
                            color: journal.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: JournalSpacing.xs),
                      Icon(Icons.close_rounded, size: 14, color: journal.ink),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (query.trim().isNotEmpty)
          removableTag('关键词：${query.trim()}', onClearQuery),
        if (typeFilter != AssignmentTypeFilter.all)
          removableTag('类型：${typeFilter.label}', onClearType),
        if (deadlineFilter != AssignmentDeadlineFilter.all)
          removableTag(
            '期限：${homeDeadlineFilterLabel(deadlineFilter)}',
            onClearDeadline,
          ),
        if (courseKey != null)
          removableTag(
            '课程：${options.where((option) => option.courseKey == courseKey).firstOrNull?.label ?? "已选课程"}',
            onClearCourse,
          ),
        JournalPressableScale(
          pressScale: 0.97,
          child: TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(
                horizontal: JournalSpacing.sm,
                vertical: JournalSpacing.xs,
              ),
              enableFeedback: false,
              minimumSize: const Size(48, 48),
              tapTargetSize: MaterialTapTargetSize.padded,
              foregroundColor: journal.muted,
            ),
            onPressed: onResetAll,
            child: const Text('重置条件'),
          ),
        ),
      ],
    );
  }
}
