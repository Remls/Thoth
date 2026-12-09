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
