import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'settings.dart';

/// [provider]'s logo, in the colour and size of the icons around it.
class ProviderLogo extends StatelessWidget {
  const ProviderLogo(this.provider, {super.key});

  final TextProvider provider;

  @override
  Widget build(BuildContext context) {
    final icons = IconTheme.of(context);
    final size = icons.size ?? 24;
    return SizedBox.square(
      dimension: size,
      child: Padding(
        padding: EdgeInsets.all(size / 12),
        child: SvgPicture.asset(
          switch (provider) {
            TextProvider.gemini => 'assets/logos/gemini.svg',
            TextProvider.anthropic => 'assets/logos/claude.svg',
            TextProvider.openai => 'assets/logos/openai.svg',
          },
          colorFilter: ColorFilter.mode(
            icons.color ?? Theme.of(context).colorScheme.onSurfaceVariant,
            BlendMode.srcIn,
          ),
        ),
      ),
    );
  }
}
