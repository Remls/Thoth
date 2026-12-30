import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../ai/ai_client.dart';
import '../ai/gemini.dart';
import '../jobs/job.dart';
import '../library/library.dart';
import '../library/recording_meta.dart';
import '../media/media_tools.dart';
import '../subtitles/srt.dart';
import '../ui/dates.dart';
import 'speech.dart';

/// How many requests run at once.
const _atOnce = 3;

/// The longest wait for the API's request limit that is sat out.
const _longestWait = Duration(minutes: 2);

/// The tries a request gets while the API's request limit is reached.
const _limitTries = 10;

/// A passage as it is spoken in a voice-over.
class SpokenPassage {
  const SpokenPassage({
    required this.start,
    required this.at,
    required this.length,
    required this.speed,
    required this.voice,
    required this.text,
    this.cut = false,
  });

  /// The spoken passage [json] describes, or null when it lacks a value.
  static SpokenPassage? tryParse(Object? json) => switch (json) {
    {
      'start': final num start,
      'at': final num at,
      'length': final num length,
      'speed': final num speed,
      'voice': final String voice,
      'text': final String text,
    } =>
      SpokenPassage(
        start: start.toDouble(),
        at: at.toDouble(),
        length: length.toDouble(),
        speed: speed.toDouble(),
        voice: voice,
        text: text,
        cut: json['cut'] == true,
      ),
    _ => null,
  };

  /// When its subtitles start, when it is heard and for how long, in
  /// seconds.
  final double start;
  final double at;
  final double length;

  /// How much it is sped up.
  final double speed;
  final String voice;
  final String text;

  /// Whether its sound was cut, so that it does not say just [text].
  final bool cut;

  /// This passage [by] seconds later. With [within], its sound is cut to
  /// between zero and that many seconds.
  SpokenPassage moved(double by, {double? within}) {
    var from = at + by;
    var to = from + length;
    if (within != null) {
      from = from.clamp(0, within);
      to = to.clamp(0, within);
    }
    return SpokenPassage(
      start: start + by,
      at: from,
      length: to - from,
      speed: speed,
      voice: voice,
      text: text,
      cut: cut || to - from < length - 0.01,
    );
  }

  Map<String, Object?> toJson() => {
    'start': _rounded(start),
    'at': _rounded(at),
    'length': _rounded(length),
    'speed': _rounded(speed),
    'voice': voice,
    'text': text,
    if (cut) 'cut': true,
  };
}

double _rounded(double value) => (value * 1000).round() / 1000;

/// What [recording]'s voice-over in [lang] says, or null when it has none
/// or that is not known.
List<SpokenPassage>? readVoiceOver(
  Library library,
  File recording,
  String lang,
) {
  if (!library.voiceOverFile(recording, lang).existsSync()) return null;
  final passages = _readInfo(library, recording, lang)?['passages'];
  if (passages is! List) return null;
  return [for (final passage in passages) ?SpokenPassage.tryParse(passage)];
}

/// The model that spoke [recording]'s voice-over in [lang], or null when
/// that is not known.
String? voiceOverModel(Library library, File recording, String lang) =>
    switch (_readInfo(library, recording, lang)?['model']) {
      final String model => model,
      _ => null,
    };

/// Writes what [recording]'s voice-over in [lang] says, spoken by [model].
void writeVoiceOverInfo(
  Library library,
  File recording,
  String lang, {
  required String? model,
  required List<SpokenPassage> passages,
}) => library
    .voiceOverInfoFile(recording, lang)
    .writeAsStringSync(
      jsonEncode({
        'version': 1,
        'model': ?model,
        'passages': [for (final s in passages) s.toJson()],
      }),
    );

Map<Object?, Object?>? _readInfo(Library library, File recording, String lang) {
  try {
    final json = jsonDecode(
      library.voiceOverInfoFile(recording, lang).readAsStringSync(),
    );
    return json is Map ? json : null;
  } on FormatException {
    return null;
  } on FileSystemException {
    return null;
  }
}

/// The passages of [recording]'s translation into [lang], in the voices
/// chosen for it. They start where the passages of its voice-over do, or at
/// [breaks].
List<Passage> voiceOverPassages(
  Library library,
  File recording,
  String lang, {
  List<double>? breaks,
}) {
  final srt = library.translationFile(recording, lang);
  if (!srt.existsSync()) return const [];
  final meta = readMeta(library, recording);
  return passagesOf(
    parseSrt(srt.readAsStringSync()),
    overrides: meta.speakerOverrides,
    chosen: meta.voices,
    breaks:
        breaks ??
        [
          for (final s
              in readVoiceOver(library, recording, lang) ??
                  const <SpokenPassage>[])
            s.start,
        ],
  );
}

/// Whether a voice-over that says [spoken] no longer matches [passages].
bool voiceOverIsOld(List<Passage> passages, List<SpokenPassage>? spoken) =>
    spoken == null ||
    passages.length != spoken.length ||
    passages.indexed.any((entry) {
      final (i, passage) = entry;
      return passage.voice != spoken[i].voice ||
          passage.text != spoken[i].text ||
          (passage.start - spoken[i].start).abs() > 0.01;
    });

/// Whether passages of a voice-over that says [spoken] start late although
/// the speech before them can be faster.
bool voiceOverIsLate(List<SpokenPassage> spoken) => spoken.indexed.any((entry) {
  final (i, passage) = entry;
  return i > 0 &&
      passage.at - passage.start > latestStart + 0.1 &&
      spoken[i - 1].speed < maxSpeechSpeed - 0.01;
});

/// How long [message], the API's answer when its request limit is reached,
/// asks to wait, and a little more. 15 seconds when it does not say.
Duration limitWait(String message) {
  final asked = RegExp(
    r'retry in (?:(\d+)h)?(?:(\d+)m(?!s))?(?:(\d+(?:\.\d+)?)(m?)s)?',
  ).firstMatch(message);
  if (asked == null || asked[0] == 'retry in ') {
    return const Duration(seconds: 15);
  }
  final seconds = double.parse(asked[3] ?? '0') / (asked[4] == 'm' ? 1000 : 1);
  return Duration(
    hours: int.parse(asked[1] ?? '0'),
    minutes: int.parse(asked[2] ?? '0'),
    seconds: seconds.ceil() + 1,
  );
}

/// How many requests a day [message], the API's answer when its request limit
/// is reached, says there can be, or null when it names no daily limit.
int? dailyLimitIn(String message) {
  final limit = RegExp(
    r'limit: (\d[\d,]*) requests per day',
    caseSensitive: false,
  ).firstMatch(message)?[1];
  return limit == null ? null : int.parse(limit.replaceAll(',', ''));
}

/// The passages of [passages] to ask the model for when the voices and texts
/// in [had] are already spoken. One that is said more than once is asked for
/// once.
List<Passage> passagesToSpeak(
  List<Passage> passages,
  Set<(String, String)> had,
) {
  final known = {...had};
  return [
    for (final passage in passages)
      if (known.add((passage.voice, passage.text))) passage,
  ];
}

/// Says that a voice-over takes [requests], and for how many days when that
/// is more than the daily [limit].
String requestsText(int requests, int? limit) {
  final count = requests == 1 ? '1 request.' : '$requests requests.';
  if (limit == null || limit < 1 || requests <= limit) return count;
  return '$count Your limit was $limit a day, so this may take '
      '${(requests / limit).ceil()} days.';
}

/// How many of [passages] are among the voices and texts in [had].
int passagesSaved(List<Passage> passages, Set<(String, String)> had) => passages
    .where((passage) => had.contains((passage.voice, passage.text)))
    .length;

/// Says that [saved] of [total] passages are saved.
String savedPassagesText(int saved, int total) =>
    '$saved of $total passages ${saved == 1 ? 'is' : 'are'} saved.';

/// Deletes [recording]'s voice-over in [lang].
void deleteVoiceOver(Library library, File recording, String lang) {
  for (final file in [
    library.voiceOverFile(recording, lang),
    library.voiceOverInfoFile(recording, lang),
  ]) {
    if (file.existsSync()) file.deleteSync();
  }
  deleteSavedSpeech(library, recording, lang);
}

/// The finished speech of an unfinished voice-over in [lang], and the file
/// that says what is in it.
List<File> _partsFiles(Library library, File recording, String lang) => [
  for (final ext in ['pcm', 'json'])
    File(
      p.join(
        library.sidecarDir(recording).path,
        '.voiceover.$lang.parts.tmp.$ext',
      ),
    ),
];

/// What was said for [recording]'s unfinished voice-over in [lang], and the
/// model that said it: the voice, text, start and length in samples of each
/// passage. Null when there is none.
({String model, List<Map<String, Object?>> parts})? _readParts(
  Library library,
  File recording,
  String lang,
) {
  final [pcm, info] = _partsFiles(library, recording, lang);
  try {
    final json = jsonDecode(info.readAsStringSync());
    if (json
        case {'model': final String model, 'parts': final List<Object?> parts}
        when pcm.existsSync()) {
      return (
        model: model,
        parts: [
          for (final part in parts)
            if (part case {
              'voice': final String voice,
              'text': final String text,
              'from': final int from,
              'length': final int length,
            })
              {'voice': voice, 'text': text, 'from': from, 'length': length},
        ],
      );
    }
    return null;
  } on FormatException {
    return null;
  } on FileSystemException {
    return null;
  }
}

/// The speech saved for an unfinished voice-over: the voice and text of each
/// passage, and the model that said them.
typedef SavedSpeech = ({String model, Set<(String, String)> said});

/// The saved speech that [recording]'s unfinished voice-over in [lang] can
/// carry on from, or null when none of [passages] is in it.
SavedSpeech? savedSpeech(
  Library library,
  File recording,
  String lang,
  List<Passage> passages,
) {
  final saved = _readParts(library, recording, lang);
  if (saved == null) return null;
  final said = {
    for (final part in saved.parts)
      (part['voice'] as String, part['text'] as String),
  };
  return passagesSaved(passages, said) == 0
      ? null
      : (model: saved.model, said: said);
}

/// Deletes the speech saved for [recording]'s unfinished voice-over in
/// [lang].
void deleteSavedSpeech(Library library, File recording, String lang) {
  for (final file in _partsFiles(library, recording, lang)) {
    if (file.existsSync()) file.deleteSync();
  }
}

/// Speech saved in [file]: [length] samples from [from], already sped up by
/// [speed].
typedef _Clip = ({File file, int from, int length, double speed});

/// The speech in [reply], or null when it is silent.
Future<Int16List?> _speechOf(Uint8List reply) => Isolate.run(() {
  final speech = trimSilence(speechIn(reply));
  return speech == null ? null : Int16List.fromList(speech);
});

/// Reads [recording]'s translation into [lang] aloud and lines the speech up
/// with its subtitles. Speech is saved as it comes, so a failed run carries
/// on where it stopped.
class VoiceOverJob extends Job {
  VoiceOverJob({
    required this.library,
    required this.recording,
    required this.lang,
    required this.apiKey,
    required this.model,
    required this.media,
    this.keepUnchanged = false,
    this.dailyLimit,
    this.onDailyLimit,
    this.retryDelays = const [Duration(seconds: 3), Duration(seconds: 10)],
    super.clientFactory,
  }) {
    onCancel = () {
      media.cancel();
      if (!_stopped.isCompleted) _stopped.complete();
    };
  }

  final Library library;
  final File recording;
  final String lang;
  final String apiKey;
  final String model;
  final MediaTools media;

  /// Whether passages the current voice-over already says are taken from it.
  final bool keepUnchanged;

  /// How many requests a day [model] was last known to take, if known.
  final int? dailyLimit;

  /// Called with the daily limit when it is reached, and with null when the
  /// job gets past [dailyLimit].
  final void Function(int? limit)? onDailyLimit;

  /// How long to wait before each new try of a request that failed in a way
  /// that may pass.
  final List<Duration> retryDelays;

  final _stopped = Completer<void>();

  /// The speech there is for each voice and text.
  final _clips = <(String, String), List<_Clip>>{};
  final _saved = <Map<String, Object?>>[];

  /// When requests may go out again after the API's limit was reached.
  DateTime? _resumeAt;
  int _answered = 0;
  double _done = 0;
  double _total = 0;

  File _temp(String name) => File(
    p.join(library.sidecarDir(recording).path, '.voiceover.$lang.$name'),
  );
  late final _parts = _partsFiles(library, recording, lang);

  @override
  Future<void> perform() async {
    final passages = voiceOverPassages(library, recording, lang);
    if (passages.isEmpty) {
      throw const JobFailure('the translation has no lines to read');
    }
    final old = _temp('old.tmp.pcm');
    final track = _temp('track.tmp.pcm');
    final piece = _temp('piece.tmp.pcm');
    final fast = _temp('fast.tmp.pcm');
    final encoded = _temp('new.tmp.m4a');
    try {
      _loadParts();
      if (keepUnchanged) await _loadCurrent(old);
      await _speakMissing(passages);
      if (isCancelled) throw const JobFailure('cancelled');
      final spoken = await _lineUp(passages, track, piece, fast);
      setStatus('Saving the voice-over');
      await media.encodeSpeech(track, encoded);
      encoded.renameSync(library.voiceOverFile(recording, lang).path);
      writeVoiceOverInfo(
        library,
        recording,
        lang,
        model: model,
        passages: spoken,
      );
      deleteSavedSpeech(library, recording, lang);
    } finally {
      for (final file in [old, track, piece, fast, encoded]) {
        if (file.existsSync()) file.deleteSync();
      }
    }
  }

  void _addClip(String voice, String text, _Clip clip) =>
      _clips.putIfAbsent((voice, text), () => []).add(clip);

  /// Takes in the speech a failed run with the same model saved.
  void _loadParts() {
    final pcm = _parts.first;
    final saved = _readParts(library, recording, lang);
    if (saved != null && saved.model == model) _saved.addAll(saved.parts);
    for (final part in _saved) {
      _addClip(part['voice'] as String, part['text'] as String, (
        file: pcm,
        from: part['from'] as int,
        length: part['length'] as int,
        speed: 1,
      ));
    }
    if (_saved.isEmpty && pcm.existsSync()) pcm.deleteSync();
  }

  /// Takes in what the current voice-over says, decoded into [pcm].
  Future<void> _loadCurrent(File pcm) async {
    final spoken = readVoiceOver(library, recording, lang);
    if (spoken == null) return;
    await media.decodeSpeech(library.voiceOverFile(recording, lang), pcm);
    final samples = pcm.lengthSync() ~/ 2;
    for (final s in spoken) {
      if (s.cut) continue;
      final from = (s.at * speechRate).round();
      final length = math.min((s.length * speechRate).round(), samples - from);
      if (length <= 0) continue;
      _addClip(s.voice, s.text, (
        file: pcm,
        from: from,
        length: length,
        speed: s.speed,
      ));
    }
  }

  /// Asks for the speech of every passage that has none.
  Future<void> _speakMissing(List<Passage> passages) async {
    final missing = passagesToSpeak(passages, _clips.keys.toSet());
    if (missing.isEmpty) return;
    double seconds(Iterable<Passage> some) =>
        some.fold(0, (sum, p) => sum + p.end - p.start);
    _total = seconds(passages);
    _done = _total - seconds(missing);
    _showSpeaking();
    final gemini = GeminiClient(apiKey: apiKey, client: openClient());
    final waiting = Queue.of(missing);
    Object? failure;
    Future<void> work() async {
      while (waiting.isNotEmpty && failure == null) {
        final passage = waiting.removeFirst();
        try {
          await _speak(gemini, passage);
        } on Object catch (e) {
          failure ??= e;
        }
      }
    }

    await Future.wait([for (var i = 0; i < _atOnce; i++) work()]);
    if (failure case AiException(statusCode: 429, :final message)) {
      if (dailyLimitIn(message) case final limit?) {
        onDailyLimit?.call(limit);
        throw JobFailure(_limitText(limit, limitWait(message), passages));
      }
    }
    if (failure case final failure?) throw failure;
    if (_clips.isEmpty) throw const JobFailure('the model sent no speech');
  }

  /// What the job says when the daily [limit] is reached and [wait] is left
  /// of it.
  String _limitText(int limit, Duration wait, List<Passage> passages) {
    final now = DateTime.now();
    final when = minuteAfter(now.add(wait), now);
    final reached = 'Daily limit of $limit requests reached.';
    if (_saved.isEmpty) return '$reached Try again after $when.';
    final saved = passagesSaved(passages, _clips.keys.toSet());
    return '$reached ${savedPassagesText(saved, passages.length)} '
        'Continue after $when.';
  }

  double? get _share => _total == 0 ? null : (_done / _total).clamp(0, 1);

  void _showSpeaking() => setStatus('Speaking with $model', progress: _share);

  /// Whether the job is sitting out the API's request limit.
  bool get isLimited => _resumeAt != null;

  /// Asks for the speech of [passage]. One the model does not speak is left
  /// out.
  Future<void> _speak(GeminiClient gemini, Passage passage) async {
    Int16List? speech;
    try {
      final reply = await _patiently(
        () => gemini.speak(
          model: model,
          voice: passage.voice,
          text: passage.text,
        ),
      );
      if (++_answered - 1 == dailyLimit) onDailyLimit?.call(null);
      speech = await _speechOf(reply);
    } on AiException catch (e) {
      if (e.statusCode != null) rethrow;
    }
    if (isCancelled) throw const JobFailure('cancelled');
    if (speech != null) _save(passage, speech);
    _done += passage.end - passage.start;
    if (!isLimited) _showSpeaking();
  }

  /// Saves the [speech] of [passage] for this run and any that carries on
  /// from it.
  void _save(Passage passage, Int16List speech) {
    final [pcm, info] = _parts;
    final from = pcm.existsSync() ? pcm.lengthSync() ~/ 2 : 0;
    pcm.writeAsBytesSync(Uint8List.sublistView(speech), mode: FileMode.append);
    final Passage(:voice, :text) = passage;
    _saved.add({
      'voice': voice,
      'text': text,
      'from': from,
      'length': speech.length,
    });
    _addClip(voice, text, (
      file: pcm,
      from: from,
      length: speech.length,
      speed: 1,
    ));
    info.writeAsStringSync(jsonEncode({'model': model, 'parts': _saved}));
  }

  Future<void> _wait(Duration length) async {
    await _stopped.future.timeout(length, onTimeout: () {});
    if (isCancelled) throw const JobFailure('cancelled');
  }

  /// Runs [request], trying again when it fails in a way that may pass.
  /// When the API's request limit is reached, every request waits for as
  /// long as it says.
  Future<T> _patiently<T>(Future<T> Function() request) async {
    var limited = 0;
    var failed = 0;
    while (true) {
      while (_resumeAt != null) {
        final left = _resumeAt!.difference(DateTime.now());
        if (left > Duration.zero) {
          await _wait(left);
        } else {
          _resumeAt = null;
          _showSpeaking();
        }
      }
      try {
        return await request();
      } on AiException catch (e) {
        final status = e.statusCode ?? 0;
        if (isCancelled) rethrow;
        if (status == 429) {
          final wait = limitWait(e.message);
          if (limited++ >= _limitTries || wait > _longestWait) rethrow;
          final until = DateTime.now().add(wait);
          if (_resumeAt?.isBefore(until) ?? true) _resumeAt = until;
          setStatus('Waiting for the request limit', progress: _share);
          continue;
        }
        if (status < 500 || failed >= retryDelays.length) rethrow;
      } on http.ClientException {
        if (isCancelled || failed >= retryDelays.length) rethrow;
      } on SocketException {
        if (isCancelled || failed >= retryDelays.length) rethrow;
      }
      await _wait(retryDelays[failed++]);
    }
  }

  /// Writes the speech of [passages] into [track] at its times. [piece] and
  /// [fast] hold a passage being sped up.
  Future<List<SpokenPassage>> _lineUp(
    List<Passage> passages,
    File track,
    File piece,
    File fast,
  ) async {
    setStatus('Lining up the speech');
    final next = <(String, String), int>{};
    final clips = <(Passage, _Clip)>[];
    for (final passage in passages) {
      final key = (passage.voice, passage.text);
      final own = _clips[key];
      if (own == null) continue;
      final i = next[key] ?? 0;
      next[key] = i + 1;
      clips.add((passage, own[math.min(i, own.length - 1)]));
    }
    final total = await media.duration(recording) ?? passages.last.end;
    final placed = placementsOf(
      [for (final (passage, _) in clips) passage],
      [for (final (_, clip) in clips) clip.length / speechRate],
      total,
      speeds: [for (final (_, clip) in clips) clip.speed],
    );
    final spoken = <SpokenPassage>[];
    final out = track.openSync(mode: FileMode.write);
    try {
      for (final (i, (passage, clip)) in clips.indexed) {
        if (isCancelled) throw const JobFailure('cancelled');
        final (:at, :speed) = placed[i];
        var sound = _read(clip);
        if (speed > 1) {
          piece.writeAsBytesSync(sound);
          await media.speedUpSpeech(piece, fast, speed);
          sound = fast.readAsBytesSync();
        }
        out
          ..setPositionSync((at * speechRate).round() * 2)
          ..writeFromSync(sound);
        spoken.add(
          SpokenPassage(
            start: passage.start,
            at: at,
            length: sound.length / 2 / speechRate,
            speed: speed * clip.speed,
            voice: passage.voice,
            text: passage.text,
          ),
        );
        setStatus('Lining up the speech', progress: (i + 1) / clips.length);
      }
      final full = (total * speechRate).round() * 2;
      if (out.lengthSync() < full) out.truncateSync(full);
    } finally {
      out.closeSync();
    }
    return spoken;
  }

  Uint8List _read(_Clip clip) {
    final file = clip.file.openSync();
    try {
      file.setPositionSync(clip.from * 2);
      return file.readSync(clip.length * 2);
    } finally {
      file.closeSync();
    }
  }
}
