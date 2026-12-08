import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/journal.dart';
import '../../app/journal_motion.dart';
import 'package:journal_core/journal_core.dart';
import 'journal_buttons.dart';
import 'journal_modal_sheet.dart';
import 'journal_search_field.dart';

export 'journal_modal_sheet.dart'
    show JournalSheetGrabWrapper, JournalSheetRubberBand;

@immutable
class JournalPickerFilterOption {
  const JournalPickerFilterOption({required this.id, required this.label});

  final String id;
  final String label;
}

@immutable
class JournalPickerOption<T> {
  const JournalPickerOption({
    this.key,
    required this.value,
    required this.label,
    this.subtitle,
    this.group,
    this.icon,
    this.keywords,
    this.trailingText,
  });

  final Key? key;
  final T value;
  final String label;
  final String? subtitle;
  final String? group;
  final IconData? icon;
  final String? keywords;

  /// Short status shown before the check mark, such as an item count.
  final String? trailingText;
}

@immutable
class JournalPickerLiveSnapshot<T> {
  const JournalPickerLiveSnapshot({
    required this.options,
    this.filterPredicate,
    this.filterNoticeBuilder,
  });

  final List<JournalPickerOption<T>> options;
  final bool Function(JournalPickerOption<T> option, String filterId)?
  filterPredicate;
  final String? Function(
    String? activeFilterId,
    List<JournalPickerOption<T>> filtered,
  )?
  filterNoticeBuilder;
}

Future<T?> showJournalPickerSheet<T>(
  BuildContext context, {
  required String title,
  List<JournalPickerOption<T>> options = const [],
  T? selectedValue,
  bool? searchable,
  String searchHint = '搜索选项...',
  String emptyText = '没有找到匹配项',
  DisplayPreferences? displayPrefs,
  List<JournalPickerFilterOption> filterOptions = const [],
  String? initialFilterId,
  bool Function(JournalPickerOption<T> option, String filterId)?
  filterPredicate,
  String? Function(
    String? activeFilterId,
    List<JournalPickerOption<T>> filtered,
  )?
  filterNoticeBuilder,
  Listenable? refreshListenable,
  JournalPickerLiveSnapshot<T> Function()? liveBuilder,
}) {
  Widget buildBody(JournalPickerLiveSnapshot<T>? snapshot) {
    final effectiveOptions = snapshot?.options ?? options;
    final effectivePredicate = snapshot?.filterPredicate ?? filterPredicate;
    final effectiveNoticeBuilder =
        snapshot?.filterNoticeBuilder ?? filterNoticeBuilder;
    return _JournalPickerSheetBody<T>(
      title: title,
      options: effectiveOptions,
      selectedValue: selectedValue,
      enableSearch: searchable ?? effectiveOptions.length > 6,
      searchHint: searchHint,
      emptyText: emptyText,
      displayPrefs: displayPrefs,
      filterOptions: filterOptions,
      initialFilterId: initialFilterId,
      filterPredicate: effectivePredicate,
      filterNoticeBuilder: effectiveNoticeBuilder,
    );
  }

  return showJournalModalSheet<T>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      if (refreshListenable != null && liveBuilder != null) {
        return AnimatedBuilder(
          animation: refreshListenable,
          builder: (_, __) => buildBody(liveBuilder()),
        );
      }
      return buildBody(liveBuilder?.call());
    },
  );
}

class _JournalPickerSheetBody<T> extends StatefulWidget {
  const _JournalPickerSheetBody({
    required this.title,
    required this.options,
    required this.selectedValue,
    required this.enableSearch,
    required this.searchHint,
    required this.emptyText,
    this.displayPrefs,
    this.filterOptions = const [],
    this.initialFilterId,
    this.filterPredicate,
    this.filterNoticeBuilder,
  });

  final String title;
  final List<JournalPickerOption<T>> options;
  final T? selectedValue;
  final bool enableSearch;
  final String searchHint;
  final String emptyText;
  final DisplayPreferences? displayPrefs;
  final List<JournalPickerFilterOption> filterOptions;
  final String? initialFilterId;
  final bool Function(JournalPickerOption<T> option, String filterId)?
  filterPredicate;
  final String? Function(
    String? activeFilterId,
    List<JournalPickerOption<T>> filtered,
  )?
  filterNoticeBuilder;

  @override
  State<_JournalPickerSheetBody<T>> createState() =>
      _JournalPickerSheetBodyState<T>();
}

class _JournalPickerSheetBodyState<T>
    extends State<_JournalPickerSheetBody<T>> {
  final _controller = TextEditingController();
  String _query = '';
  String? _activeFilterId;
  bool _popped = false;

  @override
  void initState() {
    super.initState();
    if (widget.filterOptions.isNotEmpty) {
      _activeFilterId = widget.initialFilterId ?? widget.filterOptions.first.id;
    }
  }

  @override
  void didUpdateWidget(covariant _JournalPickerSheetBody<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.filterOptions.isEmpty) {
      _activeFilterId = null;
    } else if (_activeFilterId == null ||
        !widget.filterOptions.any((f) => f.id == _activeFilterId)) {
      _activeFilterId = widget.initialFilterId ?? widget.filterOptions.first.id;
    }
  }

  void _close([T? result]) {
    if (_popped) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    _popped = true;
    Navigator.of(context).pop(result);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<JournalPickerOption<T>> get _filtered {
    final activeFilter = _activeFilterId;
    final scoped =
        (widget.filterOptions.isNotEmpty &&
            activeFilter != null &&
            widget.filterPredicate != null)
        ? widget.options
              .where(
                (o) =>
                    (widget.selectedValue != null &&
                        o.value == widget.selectedValue) ||
                    widget.filterPredicate!(o, activeFilter),
              )
              .toList(growable: false)
        : widget.options;
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return scoped;
    return scoped
        .where((o) {
          if (o.label.toLowerCase().contains(q)) return true;
          if (o.subtitle != null && o.subtitle!.toLowerCase().contains(q)) {
            return true;
          }
          if (o.keywords != null && o.keywords!.toLowerCase().contains(q)) {
            return true;
          }
          return false;
        })
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final media = MediaQuery.of(context);
    final screenHeight = media.size.height;
    final topSafe = media.padding.top;
    final bottomInset = media.viewInsets.bottom;
    final bottomSafe = media.padding.bottom;
    final bottomPad = bottomInset > 0 ? 14.0 : 14.0 + bottomSafe;
    final useFixedHeight =
        widget.filterOptions.isNotEmpty || widget.enableSearch;
    final scale = media.textScaler.scale(1.0);
    final filtered = _filtered;
    final filterNotice = widget.filterNoticeBuilder?.call(
      _activeFilterId,
      filtered,
    );
    final hasNotice =
        filtered.isNotEmpty && filterNotice != null && filterNotice.isNotEmpty;

    Widget buildOptionRow(BuildContext context, int index) {
      final opt = filtered[index];
      final selected = opt.value == widget.selectedValue;
      final prevGroup = index > 0 ? filtered[index - 1].group : null;
      final showGroup = opt.group != null && opt.group != prevGroup;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (index > 0 && !showGroup)
            Divider(
              height: 0.6,
              thickness: 0.6,
              indent: opt.icon != null ? 50 : 16,
              endIndent: 16,
              color: journal.divider,
            ),
          if (showGroup) ...[
            if (index > 0)
              Divider(height: 0.6, thickness: 0.6, color: journal.divider),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                JournalSpacing.lg,
                10,
                JournalSpacing.lg,
                JournalSpacing.xs,
              ),
              child: Text(opt.group!, style: journal.dayHeading),
            ),
          ],
          Semantics(
            container: true,
            button: true,
            selected: selected,
            label: [
              opt.label,
              if (opt.subtitle != null && opt.subtitle!.isNotEmpty)
                opt.subtitle!,
              if (opt.trailingText != null) opt.trailingText!,
            ].join('，'),
            onTap: () {
              if (_popped) return;
              if (widget.displayPrefs != null) {
                JournalMotion.tap(widget.displayPrefs!);
              }
              _close(opt.value);
            },
            excludeSemantics: true,
            child: Material(
              key: opt.key,
              color: selected
                  ? journal.sage.withValues(alpha: 0.65)
                  : Colors.transparent,
              child: InkWell(
                onTap: () {
                  if (_popped) return;
                  if (widget.displayPrefs != null) {
                    JournalMotion.tap(widget.displayPrefs!);
                  }
                  _close(opt.value);
                },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      16,
                      12,
                      13,
                      12,
                    ),
                    child: Row(
                      children: [
                        if (opt.icon != null) ...[
                          Icon(
                            opt.icon,
                            size: 20,
                            color: selected ? journal.accent : journal.ink,
                          ),
                          const SizedBox(width: JournalSpacing.md),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                opt.label,
                                maxLines: JournalLayout.isLargeText(context)
                                    ? 2
                                    : 1,
                                overflow: TextOverflow.ellipsis,
                                style: journal.entryTitle.copyWith(
                                  color: journal.ink,
                                  fontWeight: selected
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                ),
                              ),
                              if (opt.subtitle != null &&
                                  opt.subtitle!.isNotEmpty) ...[
                                const SizedBox(height: JournalSpacing.xxs),
                                Text(
                                  opt.subtitle!,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: journal.caption,
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (opt.trailingText != null) ...[
                          const SizedBox(width: 10),
                          Text(
                            opt.trailingText!,
                            style: journal.metadata.copyWith(
                              color: opt.trailingText == '暂无'
                                  ? journal.subtle
                                  : journal.ink,
                            ),
                          ),
                        ],
                        if (selected)
                          Padding(
                            padding: const EdgeInsets.only(
                              left: JournalSpacing.sm,
                            ),
                            child: Icon(
                              Icons.check_rounded,
                              size: 20,
                              color: journal.accent,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    Widget buildListBody({required bool scrollableFallback}) {
      return KeyedSubtree(
        key: ValueKey(_activeFilterId),
        child: filtered.isEmpty
            ? (scrollableFallback
                  ? Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: JournalSpacing.xl,
                      ),
                      child: Text(
                        widget.emptyText,
                        textAlign: TextAlign.center,
                        style: journal.metadata,
                      ),
                    )
                  : Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: Text(
                          widget.emptyText,
                          textAlign: TextAlign.center,
                          style: journal.metadata,
                        ),
                      ),
                    ))
            : Material(
                color: journal.sheet,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: journal.cardBorder, width: 0.8),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListView.builder(
                  shrinkWrap: !useFixedHeight || scrollableFallback,
                  physics: scrollableFallback
                      ? const NeverScrollableScrollPhysics()
                      : const BouncingScrollPhysics(),
                  padding: EdgeInsets.zero,
                  itemCount: filtered.length,
                  itemBuilder: buildOptionRow,
                ),
              ),
      );
    }

    Widget buildAnimatedList({required bool scrollableFallback}) {
      return AnimatedSwitcher(
        duration: JournalMotion.duration(
          context,
          const Duration(milliseconds: 160),
        ),
        switchInCurve: JournalMotion.easeOut,
        switchOutCurve: JournalMotion.easeOut,
        transitionBuilder: (child, anim) =>
            FadeTransition(opacity: anim, child: child),
        child: buildListBody(scrollableFallback: scrollableFallback),
      );
    }

    List<Widget> buildHeaderWidgets(JournalSheetGrabWrapper wrapGrabArea) => [
      wrapGrabArea(
        JournalModalSheetHeader(
          title: widget.title,
          handleKey: const ValueKey('journal-picker-drag-handle'),
          onClose: _close,
          trailingEndPadding: 12,
        ),
      ),
      if (widget.filterOptions.isNotEmpty) ...[
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (var i = 0; i < widget.filterOptions.length; i++)
              ChoiceChip(
                key: ValueKey('picker-filter-${widget.filterOptions[i].id}'),
                selected: _activeFilterId == widget.filterOptions[i].id,
                onSelected: (_) {
                  if (widget.displayPrefs != null) {
                    JournalMotion.tap(widget.displayPrefs!);
                  }
                  setState(() {
                    _activeFilterId = widget.filterOptions[i].id;
                  });
                },
                label: Text(widget.filterOptions[i].label),
              ),
          ],
        ),
      ],
      if (widget.enableSearch) ...[
        const SizedBox(height: 10),
        JournalSearchField(
          controller: _controller,
          query: _query,
          hintText: widget.searchHint,
          clearTooltip: '清空',
          onChanged: (value) => setState(() => _query = value),
          onClear: () {
            if (widget.displayPrefs != null) {
              JournalMotion.selectionTick(widget.displayPrefs!);
            }
            _controller.clear();
            setState(() => _query = '');
          },
        ),
      ],
      const SizedBox(height: JournalSpacing.md),
    ];

    final noticeWidget = hasNotice
        ? Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              filterNotice,
              textAlign: TextAlign.center,
              style: journal.metadata,
            ),
          )
        : null;

    final minChromeForFixed =
        100.0 +
        36.0 * scale +
        (widget.filterOptions.isNotEmpty ? 46.0 + 10.0 * scale : 0.0) +
        (widget.enableSearch ? 44.0 + 16.0 * scale : 0.0) +
        (hasNotice ? 16.0 + 32.0 * scale : 0.0);

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: JournalSheetRubberBand(
        fillColor: journal.sheetElevated,
        builder: (context, wrapGrabArea) {
          final headerWidgets = buildHeaderWidgets(wrapGrabArea);
          return LayoutBuilder(
            builder: (context, outerConstraints) {
              // Outer Padding(bottom: bottomInset) and JournalSheetRubberBand's
              // 22dp top headroom already bound outerConstraints.maxHeight; only
              // subtract bottomInset when falling back to full screenHeight.
              final availableHeight = outerConstraints.hasBoundedHeight
                  ? math.max(0.0, outerConstraints.maxHeight)
                  : math.max(0.0, screenHeight - topSafe - bottomInset - 22.0);
              final targetHeight = math.min(
                screenHeight * 0.74,
                availableHeight,
              );
              final maxHeight = useFixedHeight
                  ? targetHeight
                  : math.min(screenHeight * 0.78, availableHeight);

              final sheetContainer = Container(
                decoration: BoxDecoration(
                  color: journal.sheetElevated,
                  borderRadius: const BorderRadius.vertical(
                    top: JournalRadii.xlRadius,
                  ),
                  border: Border(
                    top: BorderSide(color: journal.cardBorder, width: 0.8),
                  ),
                ),
                padding: EdgeInsets.fromLTRB(
                  18,
                  JournalSpacing.md,
                  18,
                  bottomPad,
                ),
                child: LayoutBuilder(
                  builder: (context, innerConstraints) {
                    final scrollableFallback =
                        innerConstraints.maxHeight < minChromeForFixed;
                    if (scrollableFallback) {
                      final edge = BorderSide(
                        color: journal.cardBorder,
                        width: 0.8,
                      );
                      const corner = Radius.circular(16);
                      return CustomScrollView(
                        shrinkWrap: !useFixedHeight,
                        slivers: [
                          SliverToBoxAdapter(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: headerWidgets,
                            ),
                          ),
                          if (filtered.isEmpty)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: JournalSpacing.xl,
                                ),
                                child: Text(
                                  widget.emptyText,
                                  textAlign: TextAlign.center,
                                  style: journal.metadata,
                                ),
                              ),
                            )
                          else
                            SliverList.builder(
                              key: ValueKey('picker-sliver-$_activeFilterId'),
                              itemCount: filtered.length,
                              itemBuilder: (context, index) {
                                final first = index == 0;
                                final last = index == filtered.length - 1;
                                final radius = BorderRadius.vertical(
                                  top: first ? corner : Radius.zero,
                                  bottom: last ? corner : Radius.zero,
                                );
                                return Material(
                                  color: journal.sheet,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: radius,
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: DecoratedBox(
                                    position: DecorationPosition.foreground,
                                    decoration: BoxDecoration(
                                      borderRadius: radius,
                                      border: Border(
                                        top: first ? edge : BorderSide.none,
                                        right: edge,
                                        bottom: last ? edge : BorderSide.none,
                                        left: edge,
                                      ),
                                    ),
                                    child: buildOptionRow(context, index),
                                  ),
                                );
                              },
                            ),
                          if (noticeWidget != null)
                            SliverToBoxAdapter(child: noticeWidget),
                        ],
                      );
                    }
                    return Column(
                      mainAxisSize: useFixedHeight
                          ? MainAxisSize.max
                          : MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ...headerWidgets,
                        if (useFixedHeight)
                          Expanded(
                            child: widget.filterOptions.isNotEmpty
                                ? buildAnimatedList(scrollableFallback: false)
                                : buildListBody(scrollableFallback: false),
                          )
                        else
                          Flexible(
                            child: buildListBody(scrollableFallback: false),
                          ),
                        if (noticeWidget != null) noticeWidget,
                      ],
                    );
                  },
                ),
              );

              return useFixedHeight
                  ? SizedBox(height: targetHeight, child: sheetContainer)
                  : ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: maxHeight),
                      child: sheetContainer,
                    );
            },
          );
        },
      ),
    );
  }
}

class JournalFilterPill extends StatelessWidget {
  const JournalFilterPill({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.active = false,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Semantics(
      container: true,
      button: true,
      selected: active,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Center(
          widthFactor: 1.0,
          child: JournalPressableScale(
            pressScale: 0.97,
            child: Material(
              color: active ? journal.sage : journal.parchment,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(
                  color: active ? journal.sageBorder : Colors.transparent,
                  width: 0.9,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: JournalSpacing.md,
                    vertical: JournalSpacing.sm,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (icon != null) ...[
                        Icon(
                          icon,
                          size: 16,
                          color: active ? journal.accent : journal.muted,
                        ),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: journal.pillLabel.copyWith(
                            color: active && journal.isDark
                                ? journal.accent
                                : journal.ink,
                          ),
                        ),
                      ),
                      const SizedBox(width: JournalSpacing.xxs),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 17,
                        color: active ? journal.accent : journal.muted,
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
