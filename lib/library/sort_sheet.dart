import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../settings/settings.dart';
import '../ui/sheet.dart';
import 'library.dart';

/// The library order [settings] holds: what it is by, and whether smallest
/// first.
(LibrarySort, bool) librarySortOf(Settings settings) {
  final sort = LibrarySort.values.firstWhere(
    (s) => s.name == settings.librarySort,
    orElse: () => LibrarySort.name,
  );
  return (sort, settings.librarySortAscending ?? sort.ascending);
}

/// Shows a sheet for choosing the library order in [settings].
Future<void> showSortSheet(BuildContext context, Settings settings) =>
    showSheet<void>(context, builder: (_) => _SortSheet(settings));

const _options = [
  (LibrarySort.name, Symbols.sort_by_alpha, 'Name', 'A to Z', 'Z to A'),
  (
    LibrarySort.size,
    Symbols.database,
    'Size',
    'Smallest first',
    'Largest first',
  ),
  (
    LibrarySort.duration,
    Symbols.timer,
    'Duration',
    'Shortest first',
    'Longest first',
  ),
  (
    LibrarySort.imported,
    Symbols.calendar_today,
    'Date imported',
    'Oldest first',
    'Newest first',
  ),
];

class _SortSheet extends StatelessWidget {
  const _SortSheet(this.settings);

  final Settings settings;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final (current, ascending) = librarySortOf(settings);
        final (_, _, _, up, down) = _options.firstWhere((o) => o.$1 == current);
        return SheetBody(
          title: 'Sort',
          children: [
            for (final (sort, icon, label, _, _) in _options)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: Icon(icon),
                title: Text(label),
                trailing: sort == current ? const Icon(Symbols.check) : null,
                selected: sort == current,
                onTap: () => settings.setLibrarySort(
                  sort.name,
                  ascending: sort == current ? ascending : sort.ascending,
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
              child: SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: true,
                    label: Text(up),
                    icon: const Icon(Symbols.arrow_upward),
                  ),
                  ButtonSegment(
                    value: false,
                    label: Text(down),
                    icon: const Icon(Symbols.arrow_downward),
                  ),
                ],
                selected: {ascending},
                onSelectionChanged: (s) =>
                    settings.setLibrarySort(current.name, ascending: s.single),
              ),
            ),
          ],
        );
      },
    );
  }
}
