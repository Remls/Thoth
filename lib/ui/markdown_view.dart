import 'package:material_ui/material_ui.dart';

final _heading = RegExp(r'^(#{1,3})\s+(.+)$');
final _item = RegExp(r'^(?:[-*+]|(\d{1,3})[.)])\s+(.+)$');
final _indent = RegExp(r'^\s*');

const _bullets = ['•', '◦', '▪'];
final _inline = RegExp(
  r'\*\*(.+?)\*\*'
  r'|__(.+?)__'
  r'|(?<=^|[\s(])\*([^*\n]+?)\*(?=[\s.,;:!?)]|$)'
  r'|(?<=^|[\s(])_([^_\n]+?)_(?=[\s.,;:!?)]|$)'
  r'|`([^`\n]+?)`',
);

List<InlineSpan> markdownSpans(String text) {
  final spans = <InlineSpan>[];
  var last = 0;
  for (final m in _inline.allMatches(text)) {
    if (m.start > last) {
      spans.add(TextSpan(text: text.substring(last, m.start)));
    }
    final bold = m[1] ?? m[2];
    final italic = m[3] ?? m[4];
    if (bold != null) {
      spans.add(
        TextSpan(
          text: bold,
          style: const TextStyle(fontWeight: .w700),
        ),
      );
    } else if (italic != null) {
      spans.add(
        TextSpan(
          text: italic,
          style: const TextStyle(fontStyle: .italic),
        ),
      );
    } else {
      spans.add(
        TextSpan(
          text: m[5],
          style: const TextStyle(fontFamily: 'monospace'),
        ),
      );
    }
    last = m.end;
  }
  if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
  return spans;
}

/// A list that later lines may add to. [indent] is that of its markers, [start]
/// is how far its text is from the edge, and [number] is its last item's, or
/// null for bullets.
class _OpenList {
  _OpenList({required this.indent, required this.start, this.number});

  final int indent;
  final double start;
  int? number;
}

/// The markdown the summaries use: headings, nested bullet and numbered lists,
/// paragraphs, and bold, italic and code spans.
class MarkdownView extends StatelessWidget {
  const MarkdownView(
    this.markdown, {
    super.key,
    this.padding = const EdgeInsets.fromLTRB(16, 16, 16, 32),
  });

  final String markdown;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = theme.textTheme.bodyLarge?.copyWith(height: 1.5);
    final scaler = MediaQuery.textScalerOf(context);
    final bulletWidth = scaler.scale(20);
    final numberWidth = scaler.scale(28);
    final blocks = <Widget>[];
    final lists = <_OpenList>[];
    final lines = <String>[];

    /// The marker of the item [lines] belong to, until it is written.
    String? marker;

    void flush() {
      if (lines.isEmpty) return;
      final text = Text.rich(
        TextSpan(children: markdownSpans(lines.join(' '))),
        style: body,
      );
      lines.clear();
      final mark = marker;
      marker = null;
      final start = lists.lastOrNull?.start ?? 0;
      if (mark == null) {
        blocks.add(
          Padding(
            padding: EdgeInsetsDirectional.only(start: start, bottom: 12),
            child: text,
          ),
        );
        return;
      }
      final width = lists.last.number == null ? bulletWidth : numberWidth;
      blocks.add(
        Padding(
          padding: EdgeInsetsDirectional.only(start: start - width, bottom: 8),
          child: Row(
            crossAxisAlignment: .start,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(minWidth: width),
                child: Text(mark, style: body),
              ),
              Expanded(child: text),
            ],
          ),
        ),
      );
    }

    /// Closes the lists that a line indented by [indent] is not in.
    void closeLists(int indent) {
      while (lists.isNotEmpty && indent < lists.last.indent) {
        lists.removeLast();
      }
    }

    for (final raw in markdown.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) {
        flush();
        continue;
      }
      var indent = _indent
          .stringMatch(raw.trimRight())!
          .replaceAll('\t', '    ')
          .length;
      final heading = _heading.firstMatch(line);
      if (heading != null) {
        flush();
        lists.clear();
        final style = switch (heading[1]!.length) {
          1 => theme.textTheme.titleLarge,
          2 => theme.textTheme.titleMedium,
          _ => theme.textTheme.titleSmall,
        };
        blocks.add(
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 8),
            child: Text.rich(
              TextSpan(children: markdownSpans(heading[2]!)),
              style: style?.copyWith(fontWeight: .w600),
            ),
          ),
        );
        continue;
      }
      final item = _item.firstMatch(line);
      final number = int.tryParse(item?[1] ?? '');
      final inParagraph = lines.isNotEmpty && lists.isEmpty;
      if (item != null && !(inParagraph && number != null && number != 1)) {
        flush();
        closeLists(indent);
        final numbered = number != null;
        final sibling = lists.isNotEmpty && indent <= lists.last.indent + 1;
        if (sibling && numbered != (lists.last.number != null)) {
          indent = lists.removeLast().indent;
        } else if (sibling && numbered) {
          lists.last.number = lists.last.number! + 1;
        }
        if (lists.isEmpty || indent > lists.last.indent + 1) {
          lists.add(
            _OpenList(
              indent: indent,
              start:
                  (lists.lastOrNull?.start ?? 0) +
                  (numbered ? numberWidth : bulletWidth),
              number: number,
            ),
          );
        }
        final depth = lists.where((list) => list.number == null).length;
        marker = numbered
            ? '${lists.last.number}.'
            : _bullets[(depth - 1) % _bullets.length];
        lines.add(item[2]!);
        continue;
      }
      if (indent < 2) {
        if (lists.isNotEmpty) flush();
        lists.clear();
      } else if (lines.isEmpty) {
        while (lists.isNotEmpty && indent <= lists.last.indent) {
          lists.removeLast();
        }
      }
      lines.add(line);
    }
    flush();

    return SelectionArea(
      child: ListView(padding: padding, children: blocks),
    );
  }
}
