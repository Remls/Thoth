import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../library/library.dart';
import 'found_text.dart';
import 'screen_text.dart';
import 'text_patch.dart';
import 'text_scan.dart';

/// Text detected in a video, which may not be read yet.
class DetectedText {
  const DetectedText({
    required this.id,
    required this.times,
    required this.at,
    required this.box,
    required this.pictures,
  });

  final String id;

  /// When it shows, from and to in seconds. There are more than one when it
  /// comes back.
  final List<(double, double)> times;

  /// When it shows best, in seconds.
  final double at;
  final ScreenBox box;

  /// How many pictures are cut out of it.
  final int pictures;

  DetectedText shownAgain(double start, double end) {
    final (from, to) = times.last;
    return DetectedText(
      id: id,
      times: start - to <= joinGap
          ? [...times.take(times.length - 1), (from, end > to ? end : to)]
          : [...times, (start, end)],
      at: at,
      box: box,
      pictures: pictures,
    );
  }

  /// The id of what this text says the [time]th time it shows.
  String idOf(int time) => '$id.$time';

  static DetectedText? tryParse(Object? json) {
    if (json case {
      'id': final String id,
      'times': final List times,
      'at': final num at,
      'box': [final num left, final num top, final num width, final num height],
      'pictures': final int pictures,
    }) {
      final shown = [
        for (final time in times)
          if (time case [final num start, final num end])
            (start.toDouble(), end.toDouble()),
      ];
      if (shown.isEmpty || pictures < 1) return null;
      return DetectedText(
        id: id,
        times: shown,
        at: at.toDouble(),
        box: (
          left: left.toDouble(),
          top: top.toDouble(),
          width: width.toDouble(),
          height: height.toDouble(),
        ),
        pictures: pictures,
      );
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'times': [
      for (final (start, end) in times) [start, end],
    ],
    'at': at,
    'box': [box.left, box.top, box.width, box.height],
    'pictures': pictures,
  };
}

Directory _folderIn(Library library, File recording, String name) =>
    Directory(p.join(library.sidecarDir(recording).path, name));

/// Where the detected texts of [recording] are kept.
Directory detectedFolder(Library library, File recording) =>
    _folderIn(library, recording, '.onscreen.tmp');

/// Where those of an unfinished run are kept.
Directory unfinishedFolder(Library library, File recording) =>
    _folderIn(library, recording, '.onscreen.parts.tmp');

/// Whether text was detected in [recording] and can be chosen from.
bool hasDetected(Library library, File recording) =>
    _listIn(detectedFolder(library, recording)).existsSync();

/// Deletes what was detected in [recording], also by an unfinished run.
void deleteDetected(Library library, File recording) {
  for (final folder in [
    detectedFolder(library, recording),
    unfinishedFolder(library, recording),
  ]) {
    if (folder.existsSync()) folder.deleteSync(recursive: true);
  }
}

File _listIn(Directory folder) => File(p.join(folder.path, 'detected.json'));

/// The texts detected in a video, with the choice of which to read.
class DetectedTexts {
  DetectedTexts._(this._folder, this.texts, this.left, this.read);

  /// Null when there are none, or the video is another one by now.
  static DetectedTexts? load(Library library, File recording) {
    final folder = detectedFolder(library, recording);
    try {
      final saved = jsonDecode(_listIn(folder).readAsStringSync()) as Map;
      if (saved['source'] != sourceStamp(recording)) return null;
      final (:left, :read) = _loadChoice(folder);
      return DetectedTexts._(
        folder,
        [
          for (final text in saved['texts'] as List)
            ?DetectedText.tryParse(text),
        ],
        left,
        read,
      );
    } on Object {
      return null;
    }
  }

  final Directory _folder;

  /// In the order they show.
  final List<DetectedText> texts;

  /// The ids of those that are not chosen.
  final Set<String> left;

  /// The ids of those that were read.
  final Set<String> read;

  /// The ids of those that are chosen.
  Set<String> get chosen => {
    for (final text in texts)
      if (!left.contains(text.id)) text.id,
  };

  File picture(DetectedText text, [int number = 0]) =>
      _pictureIn(_folder, text.id, number);

  void choose(Set<String> chosen) {
    left
      ..clear()
      ..addAll([
        for (final text in texts)
          if (!chosen.contains(text.id)) text.id,
      ]);
    _saveChoice();
  }

  void markRead(Iterable<String> ids) {
    read.addAll(ids);
    left.addAll(ids);
    _saveChoice();
  }

  void _saveChoice() {
    if (_folder.existsSync()) _writeChoice(_folder, left: left, read: read);
  }

  Future<ScannedText> scanOf(DetectedText text) async => ScannedText(
    start: text.times.first.$1,
    end: text.times.first.$2,
    at: text.at,
    box: text.box,
    pictures: [
      for (var i = 0; i < text.pictures; i++)
        await picture(text, i).readAsBytes(),
    ],
    patches: _patchesIn(_folder, text.id),
  );
}

File _pictureIn(Directory folder, String id, int number) =>
    File(p.join(folder.path, '$id-$number.png'));

File _patchFile(Directory folder, String id) =>
    File(p.join(folder.path, '$id.json'));

List<TextPatch> _patchesIn(Directory folder, String id) => [
  for (final patch
      in jsonDecode(_patchFile(folder, id).readAsStringSync()) as List)
    TextPatch.fromJson(patch as Map<String, Object?>),
];

File _choiceIn(Directory folder) => File(p.join(folder.path, 'choice.json'));

({Set<String> left, Set<String> read}) _loadChoice(Directory folder) {
  try {
    final saved = jsonDecode(_choiceIn(folder).readAsStringSync()) as Map;
    return (
      left: {...(saved['left'] as List).cast<String>()},
      read: {...(saved['read'] as List).cast<String>()},
    );
  } on Object {
    return (left: {}, read: {});
  }
}

void _writeChoice(
  Directory folder, {
  required Set<String> left,
  Set<String> read = const {},
}) => _choiceIn(folder).writeAsStringSync(
  jsonEncode({
    'left': [...left],
    'read': [...read],
  }),
);

/// The texts a run detects, saved after each of the video's [parts]. They
/// replace those of the last run once it is done.
class DetectingTexts {
  DetectingTexts(
    this._library,
    this._recording, {
    required this.parts,
    required this._ignored,
  }) : _folder = unfinishedFolder(_library, _recording);

  final Library _library;
  final File _recording;
  final int parts;

  /// The ignored areas as JSON.
  final Object _ignored;
  final Directory _folder;
  final _texts = <DetectedText>[];
  final _patches = <List<TextPatch>>[];
  var _made = 0;
  final _run = DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  int get count => _texts.length;

  /// Takes up an unfinished run of the same video with the same parts and
  /// ignored areas, or starts over. Returns how many parts are done.
  int start() {
    try {
      final saved = jsonDecode(_listIn(_folder).readAsStringSync()) as Map;
      if (saved['source'] == sourceStamp(_recording) &&
          saved['parts'] == parts &&
          jsonEncode(saved['ignored']) == jsonEncode(_ignored)) {
        for (final json in saved['texts'] as List) {
          final text = DetectedText.tryParse(json)!;
          _patches.add(_patchesIn(_folder, text.id));
          _texts.add(text);
        }
        return saved['done'] as int;
      }
    } on Object {
      _texts.clear();
      _patches.clear();
    }
    if (_folder.existsSync()) _folder.deleteSync(recursive: true);
    _folder.createSync(recursive: true);
    return 0;
  }

  /// Adds [scans], in the order they show. One that looks the same as an
  /// earlier one is that one shown again.
  Future<void> add(List<ScannedText> scans) async {
    for (final scan in scans) {
      final same = _patches.indexWhere(
        (patches) => showSameText(scan.patches, patches),
      );
      if (same >= 0) {
        _texts[same] = _texts[same].shownAgain(scan.start, scan.end);
        continue;
      }
      final id = '$_run-${_made++}';
      for (final (i, png) in scan.pictures.indexed) {
        await _pictureIn(_folder, id, i).writeAsBytes(png);
      }
      await _patchFile(_folder, id).writeAsString(
        jsonEncode([for (final patch in scan.patches) patch.toJson()]),
      );
      _patches.add(scan.patches);
      _texts.add(
        DetectedText(
          id: id,
          times: [(scan.start, scan.end)],
          at: scan.at,
          box: scan.box,
          pictures: scan.pictures.length,
        ),
      );
    }
  }

  void save(int done) => _listIn(_folder).writeAsStringSync(
    jsonEncode({
      'source': sourceStamp(_recording),
      'parts': parts,
      'ignored': _ignored,
      'done': done,
      'texts': [for (final text in _texts) text.toJson()],
    }),
  );

  /// Puts the texts in place of the last run's. All are chosen but those that
  /// show for most of the video's [length] seconds.
  void finish(double length) {
    _writeChoice(
      _folder,
      left: {
        for (final text in _texts)
          if (isLasting(text.times, length)) text.id,
      },
    );
    final folder = detectedFolder(_library, _recording);
    if (folder.existsSync()) folder.deleteSync(recursive: true);
    _folder.renameSync(folder.path);
  }
}

/// Whether each of [patches] shows the same as one of [others].
bool showSameText(List<TextPatch> patches, List<TextPatch> others) =>
    patches.isNotEmpty && patches.every((patch) => others.any(patch.isSameAs));

/// The number of [bytes]' pixels, for a PNG.
int pixelsIn(Uint8List bytes) {
  final header = ByteData.sublistView(bytes);
  return header.getUint32(16) * header.getUint32(20);
}
