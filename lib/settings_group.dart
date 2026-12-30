import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

/// A rounded block of settings.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup(this.children, {super.key, this.padding});

  final List<Widget> children;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final column = Column(
      mainAxisSize: .min,
      crossAxisAlignment: padding == null ? .center : .stretch,
      children: children,
    );
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: .antiAlias,
      child: padding == null
          ? column
          : Padding(padding: padding!, child: column),
    );
  }
}

/// A coloured heading above a [SettingsGroup].
class SettingsHeading extends StatelessWidget {
  const SettingsHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}

/// A settings row: [title] with its current [value] below. A row that opens
/// a [page] ends with a chevron.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    this.icon,
    this.leading,
    required this.title,
    this.value,
    this.detail,
    this.page = false,
    this.trailing,
    this.onTap,
  });

  final IconData? icon;

  /// Shown in place of [icon].
  final Widget? leading;
  final String title;
  final String? value;

  /// A second, smaller line below [value].
  final String? detail;
  final bool page;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      leading: leading ?? Icon(icon),
      title: Text(title),
      subtitle: value == null
          ? null
          : Column(
              mainAxisSize: .min,
              crossAxisAlignment: .start,
              children: [
                Text(value!, maxLines: 1, overflow: .ellipsis),
                if (detail != null)
                  Text(
                    detail!,
                    maxLines: 1,
                    overflow: .ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
      trailing: trailing ?? (page ? const Icon(Symbols.chevron_right) : null),
      onTap: onTap,
    );
  }
}
