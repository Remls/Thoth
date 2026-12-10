import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'font_catalog.dart';
import 'font_store.dart';
import 'languages.dart';
import 'sheet.dart';
import 'theme.dart';

/// Shows the fonts that cover [language]'s script, or every font when the
/// script is not one Google Fonts knows, with [current] ticked and first. Returns the
/// family picked, or null when dismissed.
Future<String?> showFontPicker(
  BuildContext context, {
  required Language language,
  required String current,
  required String sample,
  required FontCatalog catalog,
  required FontStore fonts,
}) => showSheet<String>(
  context,
  builder: (context) => SizedBox(
    height: MediaQuery.sizeOf(context).height * 0.85,
    child: _FontSheet(
      language: language,
      current: current,
      sample: sample,
      catalog: catalog,
      fonts: fonts,
    ),
  ),
);

/// How the download of [family] stands, and whether it failed, or null when
/// it is bundled, loaded or not started.
(String, bool)? fontStatus(FontStore fonts, String family) =>
    switch (fonts.stateOf(family)) {
      FontState.downloading => (
        switch (fonts.progressOf(family)) {
          (final got, final total) when total >= got && total > 0 =>
            'Downloading font, ${_mb(got)} of ${_mb(total)} MB',
          _ => 'Downloading font',
        },
        false,
      ),
      FontState.failed => ('Font not downloaded', true),
      _ => null,
    };

/// [bytes] in whole megabytes, at least 1.
String _mb(int bytes) => '${(bytes / 1000000).round().clamp(1, 1 << 20)}';

/// [bytes] as megabytes, or kilobytes below one megabyte.
String fileSize(int bytes) => bytes < 1000000
    ? '${(bytes / 1000).ceil()} KB'
    : '${(bytes / 1000000).round()} MB';

class _FontSheet extends StatefulWidget {
  const _FontSheet({
    required this.language,
    required this.current,
    required this.sample,
    required this.catalog,
    required this.fonts,
  });

  final Language language;
  final String current;

  /// The text each font is shown in.
  final String sample;
  final FontCatalog catalog;
  final FontStore fonts;

  @override
  State<_FontSheet> createState() => _FontSheetState();
}

class _FontSheetState extends State<_FontSheet> {
  String _query = '';

  late final _subset = subsetOf(widget.language.script);
  late final _bundled = [
    for (final MapEntry(key: family, value: scripts)
        in bundledScriptFonts.entries)
      if (scripts.contains(_subset)) family,
  ];
  late final _matched = widget.catalog.forScript(widget.language.script);
  late final _known = _matched.isNotEmpty || _bundled.isNotEmpty;
  late final _listed = [
    for (final f in _known ? _matched : widget.catalog.all)
      if (f.family != appFontFamily) f,
  ];

  bool _shows(String family) =>
      _query.isEmpty || family.toLowerCase().contains(_query);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fallback = fontFor(widget.language.code);
    final current = widget.current;
    final rows = [
      for (final family in {
        current,
        fallback,
        appFontFamily,
        ..._bundled,
        for (final f in _listed) f.family,
      })
        if (_shows(family)) family,
    ];
    String status(String value) {
      if (value == appFontFamily) return 'app font, bundled';
      if (bundledFonts.contains(value)) return 'bundled';
      return switch (widget.fonts.stateOf(value)) {
        FontState.ready => 'downloaded',
        FontState.downloading => 'downloading',
        _ => fileSize(widget.catalog[value]?.bytes ?? 0),
      };
    }

    return Column(
      crossAxisAlignment: .stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: Text(
            'Font for ${widget.language.name}',
            style: theme.textTheme.titleLarge,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: TextField(
            decoration: InputDecoration(
              prefixIcon: const Icon(Symbols.search),
              hintText: 'Search ${_listed.length + _bundled.length + 1} fonts',
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (q) => setState(() => _query = q.trim().toLowerCase()),
          ),
        ),
        if (!_known)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              'Google Fonts has no fonts listed for '
              '${widget.language.script}, so every font is shown.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        Expanded(
          child: ListenableBuilder(
            listenable: widget.fonts,
            builder: (context, _) => ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              itemCount: rows.length,
              itemBuilder: (context, i) {
                final value = rows[i];
                final selected = value == current;
                final state = widget.fonts.stateOf(value);
                final subtitle = value == fallback
                    ? 'Default, ${status(value)}'
                    : status(value);
                final preview = widget.fonts.previewOf(value, widget.sample);
                return SheetOption(
                  title: value,
                  detail: Text(
                    widget.sample,
                    maxLines: 1,
                    overflow: .ellipsis,
                    textDirection: widget.language.rtl ? .rtl : .ltr,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontFamily: preview ?? appFontFamily,
                      fontFamilyFallback: fallbackFonts,
                      color: preview == null
                          ? theme.colorScheme.outlineVariant
                          : null,
                    ),
                  ),
                  subtitle: subtitle[0].toUpperCase() + subtitle.substring(1),
                  selected: selected,
                  trailing: selected
                      ? null
                      : switch (state) {
                          FontState.missing ||
                          FontState.failed => const Icon(Symbols.download),
                          _ => null,
                        },
                  onTap: () => Navigator.pop(context, value),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
