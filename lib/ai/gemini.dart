import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../voice_over/voices.dart';
import 'ai_client.dart';

class GeminiFile {
  const GeminiFile({
    required this.name,
    required this.uri,
    required this.mimeType,
    required this.state,
  });

  factory GeminiFile.fromJson(Map<String, dynamic> json) {
    return GeminiFile(
      name: json['name'] as String,
      uri: json['uri'] as String? ?? '',
      mimeType: json['mimeType'] as String? ?? '',
      state: json['state'] as String? ?? '',
    );
  }

  final String name;
  final String uri;
  final String mimeType;
  final String state;
}

/// Words in the ids of Gemini models that are not for transcribing or writing
/// text.
const _specialGeminiWords = [
  'tts',
  'image',
  'live',
  'native-audio',
  'embedding',
  'computer-use',
  'robotics',
  'gemma',
  'aqa',
  'learnlm',
];

/// The Gemini models before version 3, which have other picture sizes and no
/// thinking levels.
final _oldGemini = RegExp(r'^gemini-[12]\b');

final _geminiLine = RegExp(r'^gemini-(\d+(?:\.\d+)?)-(pro|flash-lite|flash)\b');

/// Whether [id] is a Gemini Pro, Flash or Flash-Lite model for general use.
bool isMainGeminiModel(String id) =>
    _geminiLine.hasMatch(id) && !_specialGeminiWords.any(id.contains);

/// The main models first, newest version first, then the rest by id.
int compareGeminiModels(ModelInfo a, ModelInfo b) {
  if (a.main != b.main) return a.main ? -1 : 1;
  final x = _geminiLine.firstMatch(a.id);
  final y = _geminiLine.firstMatch(b.id);
  if (x != null && y != null) {
    final byVersion = double.parse(y[1]!).compareTo(double.parse(x[1]!));
    if (byVersion != 0) return byVersion;
    const tiers = ['pro', 'flash', 'flash-lite'];
    final byTier = tiers.indexOf(x[2]!).compareTo(tiers.indexOf(y[2]!));
    if (byTier != 0) return byTier;
  }
  return a.id.compareTo(b.id);
}

/// The sound in [reply], a reply to [GeminiClient.speak], as 16-bit mono
/// samples.
Int16List speechIn(Uint8List reply) {
  final json = jsonDecode(utf8.decode(reply)) as Map<String, dynamic>;
  if (json['status'] == 'incomplete') {
    throw const AiException('the speech was cut off');
  }
  final sounds = [
    for (final step in (json['steps'] as List? ?? const []).whereType<Map>())
      if (step['type'] == 'model_output')
        for (final part
            in (step['content'] as List? ?? const []).whereType<Map>())
          if (part['type'] == 'audio' && part['data'] is String)
            wavSamples(base64Decode(part['data'] as String)),
  ];
  if (sounds.isEmpty) throw const AiException('the reply has no speech');
  final all = Int16List(sounds.fold(0, (sum, s) => sum + s.length));
  var at = 0;
  for (final sound in sounds) {
    all.setAll(at, sound);
    at += sound.length;
  }
  return all;
}

/// The samples in the 16-bit mono WAV file [bytes], or all of [bytes] when it
/// has no WAV header.
Int16List wavSamples(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  bool named(int at, String name) =>
      at + 4 <= bytes.length && String.fromCharCodes(bytes, at, at + 4) == name;
  var from = 0;
  var to = bytes.length;
  if (named(0, 'RIFF')) {
    var at = 12;
    while (at + 8 <= bytes.length && !named(at, 'data')) {
      final size = data.getUint32(at + 4, Endian.little);
      at += 8 + size + size % 2;
    }
    from = at + 8;
    if (from > bytes.length) return Int16List(0);
    to = min(to, from + data.getUint32(at + 4, Endian.little));
  }
  return Int16List.fromList([
    for (var i = from; i + 1 < to; i += 2) data.getInt16(i, Endian.little),
  ]);
}

class GeminiClient extends AiClient {
  GeminiClient({
    required super.apiKey,
    required super.client,
    super.baseUrl = 'https://generativelanguage.googleapis.com',
  });

  @override
  Map<String, String> get headers => {'x-goog-api-key': apiKey};

  /// Uploads [file] with the resumable protocol, streaming it from disk.
  /// [onProgress] receives the fraction sent, from 0 to 1.
  Future<GeminiFile> upload(
    File file,
    String mimeType, {
    void Function(double fraction)? onProgress,
  }) async {
    final size = await file.length();
    final start =
        http.Request('POST', Uri.parse('$baseUrl/upload/v1beta/files'))
          ..headers.addAll({
            ...headers,
            'X-Goog-Upload-Protocol': 'resumable',
            'X-Goog-Upload-Command': 'start',
            'X-Goog-Upload-Header-Content-Length': '$size',
            'X-Goog-Upload-Header-Content-Type': mimeType,
            'Content-Type': 'application/json',
          })
          ..body = '{"file": {}}';
    final startRes = await http.Response.fromStream(await client.send(start));
    check(startRes);
    final uploadUrl = startRes.headers['x-goog-upload-url'];
    if (uploadUrl == null) {
      throw const AiException('upload did not return a session URL');
    }

    final put = http.StreamedRequest('POST', Uri.parse(uploadUrl))
      ..contentLength = size
      ..headers.addAll({
        'X-Goog-Upload-Offset': '0',
        'X-Goog-Upload-Command': 'upload, finalize',
      });
    var sent = 0;
    final body = file.openRead().map((chunk) {
      sent += chunk.length;
      if (size > 0) onProgress?.call(sent / size);
      return chunk;
    });
    unawaited(
      put.sink.addStream(body).then((_) => put.sink.close()).catchError((
        Object e,
      ) {
        put.sink.addError(e);
        put.sink.close();
      }),
    );
    final res = await http.Response.fromStream(await client.send(put));
    check(res);
    return GeminiFile.fromJson(jsonOf(res)['file'] as Map<String, dynamic>);
  }

  Future<GeminiFile> getFile(String name) async =>
      GeminiFile.fromJson(await getJson('/v1beta/$name'));

  /// Polls until [file] is ACTIVE, and fails when it cannot be.
  Future<GeminiFile> waitUntilActive(
    GeminiFile file, {
    Duration interval = const Duration(seconds: 2),
  }) async {
    var current = file;
    while (current.state == 'PROCESSING') {
      await Future<void>.delayed(interval);
      current = await getFile(current.name);
    }
    if (current.state != 'ACTIVE') {
      throw AiException('file processing failed (state=${current.state})');
    }
    return current;
  }

  Future<void> deleteFile(String name) async {
    check(
      await client.delete(Uri.parse('$baseUrl/v1beta/$name'), headers: headers),
    );
  }

  /// Sends [file] along when given.
  @override
  Stream<String> generateStream({
    required String model,
    required String prompt,
    String? input,
    GeminiFile? file,
    List<PromptImage> images = const [],
    bool smallImages = false,
    bool thinkLess = false,
    void Function(String heading)? onThought,
    void Function(int tokens)? onTokens,
  }) async* {
    final config = {
      if (smallImages && images.isNotEmpty && !_oldGemini.hasMatch(model))
        'mediaResolution': 'MEDIA_RESOLUTION_LOW',
    };
    final thinking = {
      if (onThought != null) 'includeThoughts': true,
      // Flash-Lite models think less than this by default.
      if (thinkLess &&
          !_oldGemini.hasMatch(model) &&
          !model.contains('flash-lite'))
        'thinkingLevel': 'low',
    };
    final reply = events(
      '/v1beta/models/$model:streamGenerateContent?alt=sse',
      {
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': prompt},
              if (input != null) {'text': input},
              for (final image in images) ...[
                {'text': image.label},
                {
                  'inline_data': {
                    'mime_type': image.mimeType,
                    'data': base64Encode(image.bytes),
                  },
                },
              ],
              if (file != null)
                {
                  'file_data': {
                    'mime_type': file.mimeType,
                    'file_uri': file.uri,
                  },
                },
            ],
          },
        ],
        if (config.isNotEmpty) 'generationConfig': config,
      },
      thoughts: thinking.isEmpty
          ? null
          : {
              'generationConfig': {...config, 'thinkingConfig': thinking},
            },
      thoughtWord: 'think',
    );
    var tokens = 0;
    await for (final event in reply) {
      final error = event['error'];
      if (error is Map) {
        throw AiException('${error['message'] ?? 'generation failed'}');
      }
      final blocked = (event['promptFeedback'] as Map?)?['blockReason'];
      if (blocked != null) {
        throw AiException('request blocked ($blocked)');
      }
      final usage = (event['usageMetadata'] as Map?)?['totalTokenCount'];
      if (usage is int) tokens = usage;
      final candidates = event['candidates'] as List?;
      if (candidates == null || candidates.isEmpty) continue;
      final candidate = candidates.first as Map;
      final parts = (candidate['content'] as Map?)?['parts'];
      if (parts is List) {
        for (final part in parts) {
          if (part is! Map) continue;
          final text = part['text'];
          if (text is! String || text.isEmpty) continue;
          if (part['thought'] == true) {
            final heading = thoughtHeading(text);
            if (heading != null) onThought?.call(heading);
          } else {
            yield text;
          }
        }
      }
      final reason = candidate['finishReason'];
      if (reason == null || reason == 'STOP') continue;
      if (reason == 'MAX_TOKENS') throw const AiException.cutOff();
      throw AiException('the response stopped early ($reason)');
    }
    if (tokens > 0) onTokens?.call(tokens);
  }

  /// The models that generate content, in the order of [compareGeminiModels].
  @override
  Future<List<ModelInfo>> listModels() async => [
    for (final m in await _models())
      if ((m['supportedGenerationMethods'] as List? ?? const []).contains(
        'generateContent',
      ))
        _info(m),
  ]..sort(compareGeminiModels);

  /// The models that turn text into speech.
  Future<List<ModelInfo>> listVoiceModels() async => [
    for (final m in await _models())
      if (_info(m) case final info when info.id.contains('tts'))
        (id: info.id, name: info.name, main: _geminiLine.hasMatch(info.id)),
  ]..sort(compareGeminiModels);

  Future<List<LibraryVoice>> listVoices() async {
    final found = <LibraryVoice>[];
    String? page;
    do {
      final res = await client.get(
        Uri.parse('$baseUrl/v1beta/voices').replace(
          queryParameters: {
            'type': 'prebuilt',
            'page_size': '1000',
            'page_token': ?page,
          },
        ),
        headers: headers,
      );
      check(res);
      final reply = jsonOf(res);
      for (final v in (reply['voices'] as List? ?? const []).whereType<Map>()) {
        String of(String key) => switch (v[key]) {
          final String value => value.trim(),
          _ => '',
        };
        final id = of('id');
        if (id.isEmpty) continue;
        String capital(String text) =>
            text.isEmpty ? '' : text[0].toUpperCase() + text.substring(1);
        found.add((
          id: id,
          name: of('display_name').isEmpty ? id : of('display_name'),
          gender: capital(of('gender').toLowerCase()),
          about: capital(
            [
              for (final key in ['accent', 'description'])
                if (of(key) case final value when value.isNotEmpty) value,
            ].join(', '),
          ),
          language: of('language_code'),
        ));
      }
      page = reply['next_page_token'] as String?;
    } while (page != null && page.isNotEmpty);
    return found;
  }

  /// [text] read aloud in [voice], as a reply for [speechIn].
  Future<Uint8List> speak({
    required String model,
    required String voice,
    required String text,
  }) async {
    final res = await client.post(
      Uri.parse('$baseUrl/v1beta/interactions'),
      headers: {...headers, 'Content-Type': 'application/json'},
      body: jsonEncode({
        'model': model,
        'store': false,
        'input': [
          {
            'type': 'user_input',
            'content': [
              {'type': 'text', 'text': text},
            ],
          },
        ],
        'response_format': {'type': 'audio'},
        'generation_config': {
          'speech_config': [
            {'voice': voice},
          ],
        },
      }),
    );
    check(res);
    return res.bodyBytes;
  }

  Future<List<Map<String, dynamic>>> _models() async {
    final json = await getJson('/v1beta/models?pageSize=1000');
    final models = json['models'] as List? ?? const [];
    return models.cast<Map<String, dynamic>>();
  }

  ModelInfo _info(Map<String, dynamic> m) {
    final id = (m['name'] as String).replaceFirst('models/', '');
    final name = (m['displayName'] as String?)?.trim() ?? '';
    return (
      id: id,
      name: name.isEmpty ? id : name,
      main: isMainGeminiModel(id),
    );
  }
}
