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
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: journal.segmentTrack,
        borderRadius: JournalRadius.xlBorder,
        border: journal.segmentBorder,
      ),
      child: Row(
        children: [
          for (final option in options)
            Expanded(
              child: _SegmentItem<T>(
                option: option,
                selected: option.value == selected,
                enabled: enabled,
                journal: journal,
                thumbRadius: thumbRadius,
                onTap: () => onChanged(option.value),
              ),
            ),
        ],
      ),
    );
  }
}

class _SegmentItem<T> extends StatelessWidget {
  const _SegmentItem({
    required this.option,
    required this.selected,
    required this.enabled,
    required this.journal,
    required this.thumbRadius,
    required this.onTap,
  });

  final JournalSegmentOption<T> option;
  final bool selected;
  final bool enabled;
  final JournalPalette journal;
  final BorderRadius thumbRadius;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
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
            constraints: const BoxConstraints(minHeight: 48),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? journal.segmentThumb : Colors.transparent,
              borderRadius: thumbRadius,
              border: selected ? journal.segmentThumbBorder : null,
            ),
            child: Text(
              option.label,
              maxLines: 2,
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
