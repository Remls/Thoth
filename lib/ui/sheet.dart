import 'dart:math';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

/// The most a sheet is wide.
const _sheetWidth = 640.0;

/// The narrowest sheet that has its title and a few switches in one row.
const _oneRow = 500.0;

/// A bottom sheet with a drag handle, sized to its content up to most of the
/// screen's height.
Future<T?> showSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: _sheetWidth),
    builder: (context) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: Padding(
        padding: _sideInsets(context),
        child: SafeArea(left: false, right: false, child: builder(context)),
      ),
    ),
  );
}

/// What the screen's cutouts cover of the sides of a sheet.
EdgeInsets _sideInsets(BuildContext context) {
  final insets = MediaQuery.paddingOf(context);
  final beside = max(0.0, MediaQuery.widthOf(context) - _sheetWidth) / 2;
  return .only(
    left: max(0, insets.left - beside),
    right: max(0, insets.right - beside),
  );
}

/// A sheet's layout: [title] with a back arrow when [onBack] is set and
/// [trailing] at its end, [switches] beside or below it, an optional [header],
/// then [children] in a scrolling list.
class SheetBody extends StatelessWidget {
  const SheetBody({
    super.key,
    this.title,
    this.onBack,
    this.trailing,
    this.switches = const [],
    this.header,
    required this.children,
  });

  final String? title;
  final VoidCallback? onBack;
  final Widget? trailing;
  final List<SheetSwitch> switches;
  final Widget? header;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _layout(
      context,
      switchesBelow:
          switches.length > 1 &&
          constraints.maxWidth <
              MediaQuery.textScalerOf(context).scale(_oneRow),
    ),
  );

  Widget _layout(BuildContext context, {required bool switchesBelow}) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        if (title != null || onBack != null)
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              onBack == null ? 24 : 8,
              0,
              24,
              12,
            ),
            child: Row(
              children: [
                if (onBack != null) ...[
                  IconButton(
                    tooltip: 'Back',
                    onPressed: onBack,
                    icon: const Icon(Symbols.arrow_back),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    title ?? '',
                    maxLines: 1,
                    overflow: .ellipsis,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                ?trailing,
                if (!switchesBelow) ...switches,
              ],
            ),
          ),
        if (switchesBelow)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Wrap(alignment: .spaceBetween, children: switches),
          ),
        if (header != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: header,
          ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            children: children,
          ),
        ),
      ],
    );
  }
}

/// A row of a sheet, with [detail] between its title and subtitle. A [selected]
/// row is tinted and ticked.
class SheetOption extends StatelessWidget {
  const SheetOption({
    super.key,
    this.leading,
    required this.title,
    this.subtitle,
    this.detail,
    this.selected = false,
    this.destructive = false,
    this.trailing,
    this.onTap,
  });

  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? detail;
  final bool selected;
  final bool destructive;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final foreground = destructive
        ? scheme.error
        : selected
        ? scheme.onSecondaryContainer
        : scheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: selected ? scheme.secondaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: .antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  if (leading != null) ...[
                    IconTheme.merge(
                      data: IconThemeData(
                        color: destructive
                            ? scheme.error
                            : selected
                            ? scheme.onSecondaryContainer
                            : scheme.onSurfaceVariant,
                      ),
                      child: leading!,
                    ),
                    const SizedBox(width: 16),
                  ],
                  Expanded(
                    child: Column(
                      mainAxisSize: .min,
                      crossAxisAlignment: .start,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: foreground,
                          ),
                        ),
                        ?detail,
                        if (subtitle != null)
                          Text(
                            subtitle!,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: selected
                                  ? scheme.onSecondaryContainer
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (trailing != null)
                    trailing!
                  else if (selected)
                    Icon(Symbols.check, color: scheme.onSecondaryContainer),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A heading that folds the [SheetOption]s under it.
class SheetFold extends StatelessWidget {
  const SheetFold({
    super.key,
    required this.title,
    required this.open,
    required this.onTap,
  });

  final String title;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      expanded: open,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
              Icon(
                open ? Symbols.expand_more : Symbols.chevron_right,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// [label] with a switch, as one tap target.
class SheetSwitch extends StatelessWidget {
  const SheetSwitch({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 12),
        child: Row(
          mainAxisSize: .min,
          children: [
            Text(
              label,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 8),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

class SheetDivider extends StatelessWidget {
  const SheetDivider({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    child: Divider(height: 1),
  );
}

/// A button that shows [label] and a drop-down arrow.
class PickerButton extends StatelessWidget {
  const PickerButton({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: Row(
        mainAxisSize: .min,
        children: [
          Flexible(child: Text(label, overflow: .ellipsis)),
          const SizedBox(width: 4),
          const Icon(Symbols.arrow_drop_down),
        ],
      ),
    );
  }
}

/// A labelled round button, greyed out when [onPressed] is null.
class SheetAction extends StatelessWidget {
  const SheetAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = onPressed != null;
    final muted = scheme.onSurface.withValues(alpha: 0.38);
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: .min,
          children: [
            Container(
              width: 56,
              height: 40,
              decoration: BoxDecoration(
                color: enabled
                    ? scheme.secondaryContainer
                    : scheme.onSurface.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(
                icon,
                color: enabled ? scheme.onSecondaryContainer : muted,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              textAlign: .center,
              maxLines: 2,
              style: theme.textTheme.labelMedium?.copyWith(
                color: enabled ? null : muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
