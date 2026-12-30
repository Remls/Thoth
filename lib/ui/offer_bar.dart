import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

/// A bar with an offer or the work being done, its [actions], and a close
/// button when [onClose] is set.
class OfferBar extends StatelessWidget {
  const OfferBar({
    super.key,
    required this.icon,
    required this.text,
    this.actions = const [],
    this.onClose,
    this.accent = false,
    this.busy = false,
    this.progress,
  });

  final Widget icon;
  final String text;
  final List<Widget> actions;
  final VoidCallback? onClose;
  final bool accent;
  final bool busy;

  /// How far along it is while [busy], when known.
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = accent
        ? colors.onSecondaryContainer
        : colors.onSurfaceVariant;
    return Material(
      color: accent ? colors.secondaryContainer : colors.surfaceContainerHigh,
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, 4, onClose == null ? 8 : 4, 4),
            child: Row(
              children: [
                IconTheme.merge(
                  data: IconThemeData(size: 18, color: foreground),
                  child: icon,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    text,
                    maxLines: 2,
                    overflow: .ellipsis,
                    style: TextStyle(color: foreground),
                  ),
                ),
                TextButtonTheme(
                  data: TextButtonThemeData(
                    style: TextButton.styleFrom(
                      visualDensity: .compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      minimumSize: const Size(48, 40),
                    ),
                  ),
                  child: Row(mainAxisSize: .min, children: actions),
                ),
                if (onClose != null)
                  IconButton(
                    tooltip: 'Close',
                    onPressed: onClose,
                    icon: Icon(Symbols.close, size: 20, color: foreground),
                  ),
              ],
            ),
          ),
          if (busy) LinearProgressIndicator(value: progress, minHeight: 2),
        ],
      ),
    );
  }
}
