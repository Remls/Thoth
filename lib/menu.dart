import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

/// One item in a [MenuButton]: an icon, or a [leading] widget in its
/// place, a label and what it does. A
/// [destructive] item is in the error color, a [selected] one is tinted,
/// and one with a [dot] has a small dot on its icon. One without [onPressed]
/// is greyed out.
typedef MenuEntry = ({
  IconData? icon,
  Widget? leading,
  String label,
  VoidCallback? onPressed,
  bool destructive,
  bool selected,
  bool dot,
});

/// A [MenuEntry] with the usual defaults.
MenuEntry menuEntry(
  IconData? icon,
  String label,
  VoidCallback? onPressed, {
  bool destructive = false,
  bool selected = false,
  bool dot = false,
  Widget? leading,
}) => (
  icon: icon,
  leading: leading,
  label: label,
  onPressed: onPressed,
  destructive: destructive,
  selected: selected,
  dot: dot,
);

/// A button that opens a menu of [groups], with dividers between them. Shows
/// [child] when given, else a ⋮ icon.
class MenuButton extends StatelessWidget {
  const MenuButton({
    super.key,
    required this.tooltip,
    required this.groups,
    this.child,
    this.onOpen,
    this.onClose,
    this.dot = false,
  });

  final String tooltip;
  final List<List<MenuEntry>> groups;
  final Widget? child;
  final VoidCallback? onOpen;
  final VoidCallback? onClose;

  /// Whether the ⋮ icon has a small dot.
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MenuAnchor(
      onOpen: onOpen,
      onClose: onClose,
      style: MenuStyle(
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: 8),
        ),
      ),
      menuChildren: [
        for (final (i, group) in groups.indexed) ...[
          if (i > 0) const Divider(height: 9, indent: 12, endIndent: 12),
          for (final entry in group)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: MenuItemButton(
                leadingIcon: entry.icon == null && entry.leading == null
                    ? null
                    : Badge(
                        isLabelVisible: entry.dot,
                        child:
                            entry.leading ??
                            Icon(
                              entry.icon,
                              color: entry.destructive
                                  ? scheme.error
                                  : entry.selected
                                  ? scheme.onSecondaryContainer
                                  : null,
                            ),
                      ),
                trailingIcon: entry.selected ? const Icon(Symbols.check) : null,
                style: MenuItemButton.styleFrom(
                  minimumSize: const Size(200, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  foregroundColor: entry.destructive
                      ? scheme.error
                      : entry.selected
                      ? scheme.onSecondaryContainer
                      : null,
                  backgroundColor: entry.selected
                      ? scheme.secondaryContainer
                      : null,
                ),
                onPressed: entry.onPressed,
                child: Text(entry.label),
              ),
            ),
        ],
      ],
      builder: (context, controller, _) {
        void toggle() =>
            controller.isOpen ? controller.close() : controller.open();
        final child = this.child;
        if (child == null) {
          return IconButton(
            tooltip: tooltip,
            onPressed: toggle,
            icon: Badge(
              isLabelVisible: dot,
              child: const Icon(Symbols.more_vert),
            ),
          );
        }
        return Tooltip(
          message: tooltip,
          child: InkWell(
            onTap: toggle,
            borderRadius: BorderRadius.circular(20),
            child: child,
          ),
        );
      },
    );
  }
}
