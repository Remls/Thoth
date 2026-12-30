import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../on_screen_text/screen_text.dart';
import '../recording/search.dart';
import '../subtitles/srt.dart';
import 'library.dart';
import 'notes.dart';

enum HitSource {
  transcript('Transcript'),
  translation('Translation'),
  note('Note'),
  screenText('On screen');

  const HitSource(this.label);

  final String label;
}

/// [start] and [end] are code-unit offsets in [text].
class LibraryHit {
  const LibraryHit({
    required this.relPath,
    required this.lang,
    required this.source,
    required this.time,
    required this.cue,
    required this.item,
    required this.noteId,
    this.screenTextId,
    required this.text,
    required this.start,
    required this.end,
  });

  final String relPath;

  /// The recording's for a transcript line, the translation's for a translation
  /// line, English for a note. The recording's for on-screen text.
  final String lang;
  final HitSource source;

  /// In seconds.
  final double time;
  final int? cue;
  final int? item;
  final String? noteId;
  final String? screenTextId;
  final String text;
  final int start;
  final int end;
}

class LibrarySearchResult {
  const LibrarySearchResult(this.hits, {required this.capped});

  final List<LibraryHit> hits;

  /// Whether the search stopped at its limit.
  final bool capped;
}

/// Every match of [query] in transcripts, translations, on-screen text and
/// notes, up to [limit]. Subtitle files are read with [readCues] when given.
LibrarySearchResult searchLibrary(
  String rootPath,
  String query, {
  int limit = 500,
  List<Cue> Function(File file)? readCues,
}) {
  if (query.trim().isEmpty) {
    return const LibrarySearchResult([], capped: false);
  }
  final library = Library(Directory(rootPath));
  final hits = <LibraryHit>[];
  for (final section in library.scan()) {
    for (final recording in section.recordings) {
      final found = _searchRecording(
        library,
        recording,
        query,
        readCues ?? (file) => parseSrt(file.readAsStringSync()),
      );
      if (hits.length + found.length > limit) {
        hits.addAll(found.take(limit - hits.length));
        return LibrarySearchResult(hits, capped: true);
      }
      hits.addAll(found);
    }
  }
  return LibrarySearchResult(hits, capped: false);
}

List<LibraryHit> _searchRecording(
  Library library,
  Recording recording,
  String query,
  List<Cue> Function(File file) readCues,
) {
  final hits = <LibraryHit>[];
  void searchCues(File file, HitSource source, String lang) {
    if (!file.existsSync()) return;
    final cues = readCues(file);
    for (final m in findMatches(transcriptRows(cues, const []), cues, query)) {
      final cue = cues[m.cue!];
      hits.add(
        LibraryHit(
          relPath: recording.relPath,
          lang: lang,
          source: source,
          time: cue.start,
          cue: m.cue,
          item: m.item,
          noteId: null,
          text: cue.items[m.item!].text,
          start: m.start,
          end: m.end,
        ),
      );
    }
  }

  searchCues(
    library.sidecarFile(recording.file, Sidecar.transcriptSrt),
    HitSource.transcript,
    recording.lang,
  );
  for (final lang in recording.translations) {
    searchCues(
      library.translationFile(recording.file, lang),
      HitSource.translation,
      lang,
    );
  }
  void searchTexts(List<ScreenText> texts, HitSource source, String lang) {
    final rows = transcriptRows(const [], const [], texts);
    for (final m in findMatches(rows, const [], query)) {
      final text = rows[m.row] as ScreenText;
      hits.add(
        LibraryHit(
          relPath: recording.relPath,
          lang: lang,
          source: source,
          time: text.start,
          cue: null,
          item: null,
          noteId: null,
          screenTextId: text.id,
          text: text.text,
          start: m.start,
          end: m.end,
        ),
      );
    }
  }

  final texts = readScreenTexts(library, recording.file);
  searchTexts(texts, HitSource.screenText, recording.lang);
  for (final lang in recording.textTranslations) {
    searchTexts(textsIn(texts, lang), HitSource.translation, lang);
  }
  final notes = readNotes(library, recording.file);
  final rows = transcriptRows(const [], notes);
  for (final m in findMatches(rows, const [], query)) {
    final note = rows[m.row] as Note;
    hits.add(
      LibraryHit(
        relPath: recording.relPath,
        lang: 'en',
        source: HitSource.note,
        time: note.time,
        cue: null,
        item: null,
        noteId: note.id,
        text: note.text,
        start: m.start,
        end: m.end,
      ),
    );
  }
  return hits;
}

/// Searches on an isolate that keeps parsed subtitle files until they change.
/// Queries that arrive while one runs get the result of the newest.
class LibrarySearcher {
  LibrarySearcher(this.rootPath);

  final String rootPath;

  Isolate? _isolate;
  Future<SendPort>? _port;
  bool _busy = false;
  String? _next;
  final _waiting = <Completer<LibrarySearchResult>>[];

  Future<LibrarySearchResult> search(String query) {
    final done = Completer<LibrarySearchResult>();
    _waiting.add(done);
    if (_busy) {
      _next = query;
    } else {
      unawaited(_run(query));
    }
    return done.future;
  }

  Future<void> _run(String query) async {
    _busy = true;
    try {
      final port = await (_port ??= _spawn());
      final answer = ReceivePort();
      port.send((query, answer.sendPort));
      final result = await answer.first as LibrarySearchResult;
      answer.close();
      final next = _next;
      _next = null;
      if (next != null) {
        await _run(next);
        return;
      }
      for (final done in _waiting) {
        done.complete(result);
      }
      _waiting.clear();
      _busy = false;
    } on Object catch (e) {
      for (final done in _waiting) {
        done.completeError(e);
      }
      _waiting.clear();
      _next = null;
      _busy = false;
    }
  }

  Future<SendPort> _spawn() async {
    final ready = ReceivePort();
    _isolate = await Isolate.spawn(_serve, (rootPath, ready.sendPort));
    final port = await ready.first as SendPort;
    ready.close();
    return port;
  }

  void dispose() {
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
  }
}

/// Keeps parsed subtitle files by path, size and modification time.
void _serve((String, SendPort) start) {
  final (rootPath, reply) = start;
  final cache = <String, (int, int, List<Cue>)>{};
  List<Cue> readCues(File file) {
    final stat = file.statSync();
    final stamp = stat.modified.millisecondsSinceEpoch;
    final kept = cache[file.path];
    if (kept != null && kept.$1 == stat.size && kept.$2 == stamp) {
      return kept.$3;
    }
    final cues = parseSrt(file.readAsStringSync());
    cache[file.path] = (stat.size, stamp, cues);
    return cues;
  }

  final requests = ReceivePort();
  reply.send(requests.sendPort);
  requests.listen((message) {
    final (query, answer) = message as (String, SendPort);
    answer.send(searchLibrary(rootPath, query, readCues: readCues));
  });
}

/// Up to [context] characters of [text] on each side of a match, on one line,
/// with the match's offsets in it.
(String, int, int) snippet(
  String text,
  int start,
  int end, {
  int context = 40,
}) {
  final from = (start - context).clamp(0, text.length);
  final to = (end + context).clamp(0, text.length);
  final lead = from > 0 ? '…' : '';
  final body = text.substring(from, to).replaceAll('\n', ' ');
  final tail = to < text.length ? '…' : '';
  final offset = lead.length - from;
  return ('$lead$body$tail', start + offset, end + offset);
}

/// The folder is [looseSectionTitle] for a recording at the library root.
(String folder, String name) recordingTitle(String relPath) {
  final dir = p.posix.dirname(relPath);
  return (
    dir == '.' ? looseSectionTitle : dir,
    p.posix.basenameWithoutExtension(relPath),
  );
}
