import 'package:material_ui/material_ui.dart';

/// A thin row above generated content: what it is on the left, the actions
/// for it on the right.
class ActionStrip extends StatelessWidget {
  const ActionStrip({
    super.key,
    this.leading,
    this.info,
    required this.actions,
    this.below = const [],
    this.scrolledUnder = false,
  });

  /// A button before [info].
  final Widget? leading;
  final String? info;
  final List<Widget> actions;

  /// Bars shown under the row of actions, inside the strip's lower edge.
  final List<Widget> below;

  /// Whether content below has scrolled up under the strip, which then
  /// shows its lower edge.
  final bool scrolledUnder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final info = this.info;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: scrolledUnder
            ? scheme.surfaceContainer
            : scheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(
            color: scrolledUnder ? scheme.outlineVariant : Colors.transparent,
          ),
        ),
      ),
      child: Column(
        mainAxisSize: .min,
        crossAxisAlignment: .stretch,
        children: [
          Material(
            type: MaterialType.transparency,
            child: Padding(
              padding: EdgeInsets.only(
                left: leading == null ? 16 : 4,
                right: 4,
              ),
              child: Row(
                children: [
                  ?leading,
                  Expanded(
                    child: info == null
                        ? const SizedBox()
                        : Text(info, style: theme.textTheme.labelMedium),
                  ),
                  ...actions,
                ],
              ),
            ),
          ),
          ...below,
        ],
      ),
    );
  }
}
