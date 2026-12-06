import 'package:flutter/material.dart';

import '../../app/journal.dart';
import '../../app/journal_motion.dart';

@immutable
class JournalSegmentOption<T> {
  const JournalSegmentOption({
    required this.value,
    required this.label,
    this.optionKey,
  });

  final T value;
  final String label;
  final Key? optionKey;
}

/// Shared segmented selector with smoothly interpolated track/thumb tokens,
/// 48dp minimum touch targets, and toggle-button semantics (`UI-116`, `UI-137`).
class JournalSegmentedControl<T> extends StatelessWidget {
  const JournalSegmentedControl({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.enabled = true,
  });

  final List<JournalSegmentOption<T>> options;
  final T selected;
  final ValueChanged<T> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final thumbRadius = BorderRadius.circular(JournalRadius.xl);
    final scrollable = JournalLayout.isLargeText(context);
    final items = [
      for (final option in options)
        _SegmentItem<T>(
          key: ValueKey(option.value),
          option: option,
          selected: option.value == selected,
          enabled: enabled,
          journal: journal,
          thumbRadius: thumbRadius,
          revealSelection: scrollable,
          onTap: () => onChanged(option.value),
        ),
    ];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: journal.segmentTrack,
        borderRadius: JournalRadius.xlBorder,
        border: journal.segmentBorder,
      ),
      child: scrollable
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.antiAlias,
              child: Row(children: items),
            )
          : Row(children: [for (final item in items) Expanded(child: item)]),
    );
  }
}

class _SegmentItem<T> extends StatefulWidget {
  const _SegmentItem({
    super.key,
    required this.option,
    required this.selected,
    required this.enabled,
    required this.journal,
    required this.thumbRadius,
    required this.revealSelection,
    required this.onTap,
  });

  final JournalSegmentOption<T> option;
  final bool selected;
  final bool enabled;
  final JournalPalette journal;
  final BorderRadius thumbRadius;
  final bool revealSelection;
  final VoidCallback onTap;

  @override
  State<_SegmentItem<T>> createState() => _SegmentItemState<T>();
}

class _SegmentItemState<T> extends State<_SegmentItem<T>> {
  @override
  void initState() {
    super.initState();
    _revealIfSelected();
  }

  @override
  void didUpdateWidget(covariant _SegmentItem<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.selected || !oldWidget.revealSelection) _revealIfSelected();
  }

  void _revealIfSelected() {
    if (!widget.revealSelection || !widget.selected) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.revealSelection || !widget.selected) return;
      final item = context.findRenderObject();
      if (item == null) return;
      // Scroll only the selector, leaving its parent page at the user's position.
      Scrollable.maybeOf(context, axis: Axis.horizontal)
          ?.position
          .ensureVisible(
            item,
            alignment: 0.5,
            duration: JournalMotion.duration(
                context, const Duration(milliseconds: 180)),
            curve: JournalMotion.easeOut,
          );
    });
  }

  @override
  Widget build(BuildContext context) {
    final _SegmentItem<T>(
      :selected,
      :enabled,
      :option,
      :onTap,
      :thumbRadius,
      :journal,
      :revealSelection
    ) = widget;
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: option.label,
      onTap: enabled ? onTap : null,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: option.optionKey,
          onTap: enabled ? onTap : null,
          borderRadius: thumbRadius,
          child: AnimatedContainer(
            duration: JournalMotion.duration(
              context,
              const Duration(milliseconds: 180),
            ),
            curve: JournalMotion.easeOut,
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? journal.segmentThumb : Colors.transparent,
              borderRadius: thumbRadius,
              border: selected ? journal.segmentThumbBorder : null,
            ),
            child: Text(
              option.label,
              maxLines: revealSelection ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: journal.pillLabel.copyWith(
                color: !enabled
                    ? journal.muted
                    : selected
                        ? journal.ink
                        : journal.subtle,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
