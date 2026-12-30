import 'dart:ui';

import '../library/notes.dart';
import '../on_screen_text/screen_text.dart';
import '../subtitles/srt.dart';

/// One match: in line [item] of cue [cue], or in a note or on-screen text when
/// [cue] is null. [row] is its row in [transcriptRows], and [start] and [end]
/// are code-unit offsets.
class SearchMatch {
  const SearchMatch({
    required this.row,
    required this.cue,
    required this.item,
    required this.start,
    required this.end,
  });

  final int row;
  final int? cue;
  final int? item;
  final int start;
  final int end;
}

/// [text] with case and full-width forms folded, one code unit for one.
String foldForSearch(String text) {
  final units = text.codeUnits;
  final out = List<int>.filled(units.length, 0);
  for (var i = 0; i < units.length; i++) {
    var c = units[i];
    if (c >= 0xFF01 && c <= 0xFF5E) {
      c -= 0xFEE0;
    } else if (c == 0x3000) {
      c = 0x20;
    }
    if (c < 0xD800 || c > 0xDFFF) {
      final lower = String.fromCharCode(c).toLowerCase();
      if (lower.length == 1) c = lower.codeUnitAt(0);
    }
    out[i] = c;
  }
  return String.fromCharCodes(out);
}

/// Start and end offsets, without overlaps.
List<(int, int)> _find(String text, String folded) {
  final hay = foldForSearch(text);
  final found = <(int, int)>[];
  var from = 0;
  while (true) {
    final at = hay.indexOf(folded, from);
    if (at < 0) return found;
    found.add((at, at + folded.length));
    from = at + folded.length;
  }
}

/// Every match of [query] in [rows], in reading order. Rows are laid out by
/// [transcriptRows].
List<SearchMatch> findMatches(List<Object> rows, List<Cue> cues, String query) {
  if (query.trim().isEmpty) return const [];
  final folded = foldForSearch(query);
  final matches = <SearchMatch>[];
  for (final (row, entry) in rows.indexed) {
    final text = switch (entry) {
      Note(:final text) || ScreenText(:final text) => text,
      _ => null,
    };
    if (text != null) {
      for (final (start, end) in _find(text, folded)) {
        matches.add(
          SearchMatch(row: row, cue: null, item: null, start: start, end: end),
        );
      }
    } else if (entry is int) {
      for (final (item, line) in cues[entry].items.indexed) {
        for (final (start, end) in _find(line.text, folded)) {
          matches.add(
            SearchMatch(
              row: row,
              cue: entry,
              item: item,
              start: start,
              end: end,
            ),
          );
        }
      }
    }
  }
  return matches;
}

/// The matches of an open search and the index of the current one.
class SearchHighlight {
  const SearchHighlight(this.matches, this.current);

  final List<SearchMatch> matches;
  final int current;

  SearchMatch? get currentMatch =>
      current >= 0 && current < matches.length ? matches[current] : null;
}

const matchColor = Color(0x66FFD54F);
const currentMatchColor = Color(0xFFFFB300);
