import 'package:flutter/material.dart';

import '../../app/journal.dart';

/// Shared search field used across modal sheets (`UI-068`) with consistent
/// warm well fill, rounded corners, leading search glyph, and clear button.
class JournalSearchField extends StatelessWidget {
  const JournalSearchField({
    super.key,
    required this.controller,
    required this.query,
    required this.onChanged,
    required this.onClear,
    this.labelText,
    this.hintText,
    this.autofocus = false,
    this.onSubmitted,
    this.textInputAction = TextInputAction.search,
    this.clearTooltip = '清空搜索',
  });

  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final String? labelText;
  final String? hintText;
  final bool autofocus;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction textInputAction;
  final String clearTooltip;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return TextField(
      controller: controller,
      autofocus: autofocus,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      textInputAction: textInputAction,
      style: journal.body.copyWith(fontWeight: FontWeight.w500),
      decoration: InputDecoration(
        labelText: labelText,
        hintText: hintText,
        hintStyle: journal.metadata.copyWith(color: journal.subtle),
        prefixIcon: Icon(
          Icons.search_rounded,
          size: 20,
          color: journal.muted,
        ),
        suffixIcon: query.isNotEmpty
            ? IconButton(
                tooltip: clearTooltip,
                enableFeedback: false,
                icon: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: journal.muted,
                ),
                onPressed: onClear,
              )
            : null,
        filled: true,
        fillColor: journal.parchment,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: JournalRadius.mdBorder,
          borderSide: BorderSide(color: journal.controlBorder, width: 1.0),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: JournalRadius.mdBorder,
          borderSide: BorderSide(color: journal.controlBorder, width: 1.0),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: JournalRadius.mdBorder,
          borderSide: BorderSide(color: journal.accent, width: 1.5),
        ),
      ),
    );
  }
}
