import '../speakers/speakers.dart';

/// A voice's gender and character are as Google describes them.
typedef Voice = ({String name, String gender, String about});

/// A voice from Gemini's library. [gender] is empty when it is not known, and
/// [language] is a language tag.
typedef LibraryVoice = ({
  String id,
  String name,
  String gender,
  String about,
  String language,
});

List<LibraryVoice> voicesIn(List<LibraryVoice> library, String code) => [
  for (final voice in library)
    if (voice.language.toLowerCase().split('-').first == code.toLowerCase() &&
        !voices.any((v) => v.name == voice.id))
      voice,
];

/// [all] by [genderOf], women first, then men, then the rest under "Other",
/// each sorted by [nameOf].
Map<String, List<T>> byGender<T>(
  Iterable<T> all, {
  required String Function(T) genderOf,
  required String Function(T) nameOf,
}) {
  final groups = <String, List<T>>{'Female': [], 'Male': [], 'Neutral': []};
  final other = <T>[];
  for (final voice in all) {
    (groups[genderOf(voice)] ?? other).add(voice);
  }
  groups['Other'] = other;
  return {
    for (final MapEntry(key: gender, value: group) in groups.entries)
      if (group.isNotEmpty)
        gender: group
          ..sort(
            (a, b) =>
                nameOf(a).toLowerCase().compareTo(nameOf(b).toLowerCase()),
          ),
  };
}

/// Gemini's studio voices, in the order speakers are given them.
const voices = <Voice>[
  (name: 'Kore', gender: 'Female', about: 'Firm'),
  (name: 'Puck', gender: 'Male', about: 'Upbeat'),
  (name: 'Charon', gender: 'Male', about: 'Informative'),
  (name: 'Aoede', gender: 'Female', about: 'Breezy'),
  (name: 'Fenrir', gender: 'Male', about: 'Excitable'),
  (name: 'Leda', gender: 'Female', about: 'Youthful'),
  (name: 'Orus', gender: 'Male', about: 'Firm'),
  (name: 'Zephyr', gender: 'Female', about: 'Bright'),
  (name: 'Callirrhoe', gender: 'Female', about: 'Easy-going'),
  (name: 'Autonoe', gender: 'Female', about: 'Bright'),
  (name: 'Enceladus', gender: 'Male', about: 'Breathy'),
  (name: 'Iapetus', gender: 'Male', about: 'Clear'),
  (name: 'Umbriel', gender: 'Male', about: 'Easy-going'),
  (name: 'Algieba', gender: 'Male', about: 'Smooth'),
  (name: 'Despina', gender: 'Female', about: 'Smooth'),
  (name: 'Erinome', gender: 'Female', about: 'Clear'),
  (name: 'Algenib', gender: 'Male', about: 'Gravelly'),
  (name: 'Rasalgethi', gender: 'Male', about: 'Informative'),
  (name: 'Laomedeia', gender: 'Female', about: 'Upbeat'),
  (name: 'Achernar', gender: 'Female', about: 'Soft'),
  (name: 'Alnilam', gender: 'Male', about: 'Firm'),
  (name: 'Schedar', gender: 'Male', about: 'Even'),
  (name: 'Gacrux', gender: 'Female', about: 'Mature'),
  (name: 'Pulcherrima', gender: 'Female', about: 'Forward'),
  (name: 'Achird', gender: 'Male', about: 'Friendly'),
  (name: 'Zubenelgenubi', gender: 'Male', about: 'Casual'),
  (name: 'Vindemiatrix', gender: 'Female', about: 'Gentle'),
  (name: 'Sadachbia', gender: 'Male', about: 'Lively'),
  (name: 'Sadaltager', gender: 'Male', about: 'Knowledgeable'),
  (name: 'Sulafat', gender: 'Female', about: 'Warm'),
];

/// The key for lines without a speaker.
const noSpeaker = '';

/// The voice of each speaker: the one in [chosen], else one by their place in
/// number order.
Map<String, String> voicesFor(
  Iterable<String> speakers,
  Map<String, String> chosen,
) {
  final ordered = speakers.toSet().toList()..sort(compareSpeakers);
  return {
    for (final (i, speaker) in ordered.indexed)
      speaker: chosen[speaker] ?? voices[i % voices.length].name,
  };
}
