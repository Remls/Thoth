import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'trim.dart';

/// How far digits sit above the middle of their line, as a share of the
/// text size.
const _digitRise = 0.156;

/// A time that typed digits fill in from the right, with buttons that move it by
/// a tenth of a second when there is [onNudge].
class TimeField extends StatelessWidget {
  const TimeField({
    super.key,
    required this.label,
    required this.controller,
    this.focus,
    this.hint,
    this.error,
    required this.onChanged,
    this.onNudge,
    this.onSubmitted,
  });

  final String label;
  final TextEditingController controller;
  final FocusNode? focus;

  /// The time shown while the field is empty, in milliseconds.
  final int? hint;

  final String? error;
  final VoidCallback onChanged;
  final ValueChanged<int>? onNudge;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final nudge = onNudge;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final textSize = MediaQuery.textScalerOf(context)
        .scale(theme.textTheme.bodyLarge?.fontSize ?? 16);
    final lift = 2 * _digitRise * textSize;
    final color = error == null
        ? scheme.onSurfaceVariant
        : scheme.onSurface.withValues(alpha: 0.38);
    return TextField(
      controller: controller,
      focusNode: focus,
      onChanged: (_) => onChanged(),
      onSubmitted: (_) => onSubmitted?.call(),
      onTap: () => controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: controller.text.length,
      ),
      keyboardType: TextInputType.number,
      inputFormatters: [TimeDigitsFormatter()],
      textAlign: .center,
      style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
      decoration: InputDecoration(
        labelText: label,
        hintText: formatTimeExact(hint ?? 0),
        floatingLabelBehavior: hint == null ? null : .always,
        errorText: error,
        border: const OutlineInputBorder(),
        contentPadding: const EdgeInsets.symmetric(vertical: 16),
        prefixIcon: nudge == null
            ? null
            : IconButton(
                tooltip: '$label back a tenth',
                onPressed: error == null ? () => nudge(-1) : null,
                icon: Padding(
                  padding: EdgeInsets.only(bottom: lift),
                  child: Icon(Symbols.remove, color: color),
                ),
              ),
        suffixIcon: nudge == null
            ? null
            : IconButton(
                tooltip: '$label forward a tenth',
                onPressed: error == null ? () => nudge(1) : null,
                icon: Padding(
                  padding: EdgeInsets.only(bottom: lift),
                  child: Icon(Symbols.add, color: color),
                ),
              ),
      ),
    );
  }
}
