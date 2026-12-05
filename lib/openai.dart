import 'dart:convert';

import 'package:http/http.dart' as http;

import 'gemini.dart';
import 'text_generator.dart';

class OpenAIException implements Exception {
  const OpenAIException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Words in the ids of OpenAI models that do not write text replies.
const _notText = [
  'audio',
  'realtime',
  'tts',
  'transcribe',
  'image',
  'search',
  'embedding',
  'moderation',
  'instruct',
];

/// A readable name for the OpenAI model [id]: `gpt-5-mini` becomes
/// "GPT-5 Mini". Ids of other families stay as they are.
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

class OpenAIClient {
  OpenAIClient({
    required this.apiKey,
    required this.client,
    this.baseUrl = 'https://api.openai.com',
  });

  final String apiKey;
  final http.Client client;
  final String baseUrl;

  Map<String, String> get _headers => {
    'Authorization': 'Bearer $apiKey',
    'Content-Type': 'application/json',
  };

  /// The models that write text replies, newest first. Ids without a date
  /// on the end are the [ModelInfo.main] ones.
  Future<List<ModelInfo>> listModels() async {
    final res = await client.get(
      Uri.parse('$baseUrl/v1/models'),
      headers: _headers,
    );
    _check(res);
    final data =
        (_json(res)['data'] as List? ?? const [])
            .cast<Map<String, dynamic>>()
            .where((m) {
              final id = m['id'];
              if (id is! String) return false;
              if (!RegExp(r'^(gpt-|o\d)').hasMatch(id)) return false;
              return !_notText.any(id.contains);
            })
            .toList()
          ..sort(
            (a, b) => (b['created'] as int? ?? 0).compareTo(
              a['created'] as int? ?? 0,
            ),
          );
    return [
      for (final m in data)
        (
          id: m['id'] as String,
          name: openAIModelName(m['id'] as String),
          main: !RegExp(r'-\d{4}-\d{2}-\d{2}$').hasMatch(m['id'] as String),
        ),
    ];
  }

  /// The text of a streamed response to [input] under the [system] prompt.
  /// While a reasoning model thinks, [onThought] gets the heading of each
  /// summary of its reasoning. [onTokens] gets the tokens the call used once
  /// the response ends.
  Stream<String> generateStream({
    required String model,
    required String system,
    required String input,
    List<PromptImage> images = const [],
    void Function(String heading)? onThought,
    void Function(int tokens)? onTokens,
  }) async* {
    http.Request request({required bool thoughts}) =>
        http.Request('POST', Uri.parse('$baseUrl/v1/responses'))
          ..headers.addAll(_headers)
          ..body = jsonEncode({
            'model': model,
            'instructions': system,
            'stream': true,
            if (thoughts) 'reasoning': {'summary': 'auto'},
            'input': [
              {
                'role': 'user',
                'content': [
                  {'type': 'input_text', 'text': input},
                  for (final image in images) ...[
                    {'type': 'input_text', 'text': image.label},
                    {
                      'type': 'input_image',
                      'image_url':
                          'data:${image.mimeType};base64,'
                          '${base64Encode(image.bytes)}',
                    },
                  ],
                ],
              },
            ],
          });
    var res = await client.send(request(thoughts: onThought != null));
    if (res.statusCode == 400 && onThought != null) {
      final rejected = await http.Response.fromStream(res);
      if (!rejected.body.toLowerCase().contains('reasoning')) _check(rejected);
      res = await client.send(request(thoughts: false));
    }
    if (res.statusCode != 200) {
      _check(await http.Response.fromStream(res));
    }
    final lines = res.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    final summaries = <Object?, StringBuffer>{};
    var refused = false;
    await for (final line in lines) {
      if (!line.startsWith('data:')) continue;
      final payload = line.substring(5).trim();
      if (payload.isEmpty || payload == '[DONE]') continue;
      final event = jsonDecode(payload) as Map<String, dynamic>;
      final response = event['response'] as Map?;
      switch (event['type']) {
        case 'response.output_text.delta':
          final delta = event['delta'];
          if (delta is String && delta.isNotEmpty) yield delta;
        case 'response.reasoning_summary_text.delta':
          final delta = event['delta'];
          if (delta is! String) continue;
          final summary = summaries.putIfAbsent((
            event['output_index'],
            event['summary_index'],
          ), StringBuffer.new)..write(delta);
          final heading = thoughtHeading(summary.toString());
          if (heading != null) onThought?.call(heading);
        case 'response.refusal.delta':
          refused = true;
        case 'response.completed':
          _report(response, onTokens);
        case 'response.incomplete':
          _report(response, onTokens);
          final reason = (response?['incomplete_details'] as Map?)?['reason'];
          throw OpenAIException(
            reason == 'max_output_tokens'
                ? 'the response was cut off at the output limit'
                : 'the response stopped early ($reason)',
          );
        case 'response.failed':
          final error = response?['error'] as Map?;
          throw OpenAIException('${error?['message'] ?? 'generation failed'}');
        case 'error':
          throw OpenAIException('${event['message'] ?? 'stream failed'}');
      }
    }
    if (refused) throw const OpenAIException('ChatGPT declined this request');
  }

  void _report(Map? response, void Function(int tokens)? onTokens) {
    final tokens = (response?['usage'] as Map?)?['total_tokens'];
    if (tokens is int && tokens > 0) onTokens?.call(tokens);
  }

  Map<String, dynamic> _json(http.Response res) {
    return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  }

  void _check(http.Response res) {
    if (res.statusCode >= 200 && res.statusCode < 300) return;
    var message = 'HTTP ${res.statusCode}';
    try {
      final error = _json(res)['error'];
      if (error is Map && error['message'] is String) {
        message = error['message'] as String;
      }
    } on FormatException {
      // Keeps the status code as the message.
    }
    throw OpenAIException(message);
  }
}
