final _dateSuffix = RegExp(r'^\d{8}$');
final _number = RegExp(r'^\d+$');

/// A readable name for the model [id], without its release date.
String modelDisplayName(String id) {
  final words = <String>[];
  final parts = id.split('-');
  for (var i = 0; i < parts.length; i++) {
    final part = parts[i];
    if (part.isEmpty || _dateSuffix.hasMatch(part)) continue;
    if (_number.hasMatch(part) &&
        words.isNotEmpty &&
        _number.hasMatch(parts[i - 1]) &&
        !_dateSuffix.hasMatch(parts[i - 1])) {
      words.last = '${words.last}.$part';
      continue;
    }
    if (part == 'lite' && words.isNotEmpty) {
      words.last = '${words.last}-Lite';
      continue;
    }
    if (part == 'tts') {
      words.add('TTS');
      continue;
    }
    words.add(
      RegExp(r'^[a-z]').hasMatch(part)
          ? '${part[0].toUpperCase()}${part.substring(1)}'
          : part,
    );
  }
  return words.isEmpty ? id : words.join(' ');
}

/// A readable name for the OpenAI model [id]. Ids of other families stay as
/// they are.
String openAIModelName(String id) {
  if (!id.startsWith('gpt-')) return id;
  final parts = id.substring(4).split('-');
  final words = [
    'GPT-${parts.first}',
    for (final part in parts.skip(1))
      RegExp(r'^[a-z]').hasMatch(part)
          ? '${part[0].toUpperCase()}${part.substring(1)}'
          : part,
  ];
  return words.join(' ');
}
