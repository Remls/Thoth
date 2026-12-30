import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../library/library.dart';

/// A place in the picture, in fractions of its width and height.
typedef ScreenBox = ({double left, double top, double width, double height});

/// Text shown in a video from [start] to [end] seconds.
class ScreenText {
  const ScreenText({
    required this.id,
    required this.start,
    required this.end,
    required this.text,
    this.box,
  });

  /// Null when [json] lacks an id, times in order, or text.
  static ScreenText? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final start = json['start'];
    final end = json['end'];
    final text = json['text'];
    if (id is! String || start is! num || end is! num || text is! String) {
      return null;
    }
    if (end < start || text.trim().isEmpty) return null;
    return ScreenText(
      id: id,
      start: start.toDouble(),
      end: end.toDouble(),
      text: text.trim(),
      box: switch (json['box']) {
        [num left, num top, num width, num height] => (
          left: left.toDouble(),
          top: top.toDouble(),
          width: width.toDouble(),
          height: height.toDouble(),
        ),
        _ => null,
      },
    );
  }

  final String id;
  final double start;
  final double end;

  /// As it is written on screen.
  final String text;

  /// Null when it is not known.
  final ScreenBox? box;

  Map<String, Object?> toJson() => {
    'id': id,
    'start': _rounded(start, 100),
    'end': _rounded(end, 100),
    'text': text,
    if (box case final b?)
      'box': [
        for (final side in [b.left, b.top, b.width, b.height])
          _rounded(side, 1000),
      ],
  };
}

num _rounded(double value, int parts) {
  final r = (value * parts).round() / parts;
  return r == r.roundToDouble() ? r.round() : r;
}

/// The on-screen text stored for [recording], ordered by start. Empty when
/// there is none or it cannot be read.
List<ScreenText> readScreenTexts(Library library, File recording) {
  final file = library.sidecarFile(recording, Sidecar.screenText);
  if (!file.existsSync()) return const [];
  try {
    final json = jsonDecode(file.readAsStringSync());
    final texts = json is Map ? json['texts'] : null;
    return _sorted([
      if (texts is List)
        for (final entry in texts) ?ScreenText.tryParse(entry),
    ]);
  } on FormatException {
    return const [];
  } on FileSystemException {
    return const [];
  }
}

/// Without [texts], the file is removed.
void writeScreenTexts(Library library, File recording, List<ScreenText> texts) {
  final file = library.sidecarFile(recording, Sidecar.screenText);
  if (texts.isEmpty) {
    if (file.existsSync()) file.deleteSync();
    return;
  }
  file.parent.createSync(recursive: true);
  final json = {
    'version': 1,
    'texts': [for (final text in _sorted(texts)) text.toJson()],
  };
  File(p.join(file.parent.path, '.onscreen.tmp.json'))
    ..writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(json)}\n')
    ..renameSync(file.path);
}

List<ScreenText> _sorted(List<ScreenText> texts) => [...texts]
  ..sort((a, b) {
    final order = a.start.compareTo(b.start);
    return order != 0 ? order : a.end.compareTo(b.end);
  });
