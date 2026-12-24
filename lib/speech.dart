import 'dart:math' as math;
import 'dart:typed_data';

import 'srt.dart';
import 'voices.dart';

/// The samples in a second of speech from Gemini, in 16-bit mono.
const speechRate = 24000;

/// The longest silence inside a passage, in seconds.
const _maxGap = 1.0;

/// The longest passage made by joining lines, in seconds.
const _maxPassage = 8.0;

/// How long a passage is before it ends with its sentence, in seconds.
const _fullPassage = 4.0;

/// The loudest sample that counts as silence.
const _quiet = 300;

/// The fastest a passage is sped up to.
const maxSpeechSpeed = 1.25;

/// The silence kept between two passages, in seconds.
const _breath = 0.1;

/// A stretch of subtitles by one speaker, spoken in one go.
class Passage {
  const Passage({
    required this.start,
    required this.end,
    required this.speaker,
    required this.text,
    this.voice = '',
  });

  /// When its subtitles start and end, in seconds.
  final double start;
  final double end;

  /// The speaker's number, or [noSpeaker].
  final String speaker;
  final String text;
  final String voice;

  Passage withVoice(String voice) => Passage(
    start: start,
    end: end,
    speaker: speaker,
    text: text,
    voice: voice,
  );
}

final _sentenceEnd = RegExp(r'''[.!?…。！？؟۔।]["'”’」』)）]*$''');
final _notSpoken = RegExp(r'\[[^\]]*\]|<[^>]*>');
final _spoken = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// The passages [cues] are spoken as, in the order they start, each in its
/// speaker's voice from [chosen] or an automatic one. [overrides] are the
/// speakers of lines keyed by "cue:line". A line that starts at one of
/// [breaks], in seconds, starts a passage. Text in square or angle brackets is
/// left out.
List<Passage> passagesOf(
  List<Cue> cues, {
  Map<String, String> overrides = const {},
  Map<String, String> chosen = const {},
  List<double> breaks = const [],
}) {
  final starts = {for (final at in breaks) (at * 100).round()};
  bool breaksAt(double start) {
    final at = (start * 100).round();
    return starts.contains(at) ||
        starts.contains(at - 1) ||
        starts.contains(at + 1);
  }

  final lines = <Passage>[];
  for (final (ci, cue) in cues.indexed) {
    final turns = <(String, String)>[];
    for (final (ii, item) in cue.items.indexed) {
      final text = item.text
          .replaceAll(_notSpoken, ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (!_spoken.hasMatch(text)) continue;
      final speaker = overrides['$ci:$ii'] ?? item.speaker ?? noSpeaker;
      if (turns.isNotEmpty && turns.last.$1 == speaker) {
        turns.last = (speaker, '${turns.last.$2} $text');
      } else {
        turns.add((speaker, text));
      }
    }
    final letters = turns.fold(0, (sum, turn) => sum + turn.$2.length);
    var start = cue.start;
    for (final (speaker, text) in turns) {
      final end = start + (cue.end - cue.start) * text.length / letters;
      lines.add(Passage(start: start, end: end, speaker: speaker, text: text));
      start = end;
    }
  }
  lines.sort((a, b) => a.start.compareTo(b.start));
  final joined = <Passage>[];
  for (final line in lines) {
    final last = joined.lastOrNull;
    if (last != null &&
        last.speaker == line.speaker &&
        !breaksAt(line.start) &&
        line.start - last.end <= _maxGap &&
        line.end - last.start <= _maxPassage &&
        !(last.end - last.start >= _fullPassage &&
            _sentenceEnd.hasMatch(last.text))) {
      joined.last = Passage(
        start: last.start,
        end: math.max(last.end, line.end),
        speaker: last.speaker,
        text: '${last.text} ${line.text}',
      );
    } else {
      joined.add(line);
    }
  }
  final voiceOf = voicesFor([for (final p in joined) p.speaker], chosen);
  return [for (final p in joined) p.withVoice(voiceOf[p.speaker]!)];
}

/// [sound] without the silence before and after its speech, or null when it
/// is all silence.
Int16List? trimSilence(Int16List sound) {
  final first = sound.indexWhere((s) => s.abs() > _quiet);
  if (first < 0) return null;
  final last = sound.lastIndexWhere((s) => s.abs() > _quiet);
  return Int16List.sublistView(
    sound,
    math.max(0, first - speechRate ~/ 30),
    math.min(sound.length, last + speechRate ~/ 20),
  );
}

/// Where a passage goes in the voice-over: when it starts, and how much it
/// is sped up.
typedef Placement = ({double at, double speed});

/// Where to put each of [passages], whose speech lasts [lengths] seconds
/// and is already sped up by [speeds], in a voice-over of [total] seconds.
/// Each starts with its subtitles, or once the one before has ended, and is
/// sped up when it would run into the next.
List<Placement> placementsOf(
  List<Passage> passages,
  List<double> lengths,
  double total, {
  List<double>? speeds,
}) {
  final placed = <Placement>[];
  var free = 0.0;
  for (final (i, passage) in passages.indexed) {
    final at = math.max(passage.start, free);
    final next = i + 1 < passages.length
        ? passages[i + 1].start
        : math.max(total, passage.end);
    final room = math.max(next - _breath - at, 0.1);
    final most = math.max(1.0, maxSpeechSpeed / (speeds?[i] ?? 1));
    final wanted = (lengths[i] / room).clamp(1.0, most);
    final speed = wanted > 1.01 ? wanted : 1.0;
    placed.add((at: at, speed: speed));
    free = at + lengths[i] / speed + _breath;
  }
  return placed;
}
