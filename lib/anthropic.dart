import 'dart:convert';

import 'ai_client.dart';

const _streamMaxTokens = 64000;

class AnthropicClient extends AiClient {
  AnthropicClient({
    required super.apiKey,
    required super.client,
    super.baseUrl = 'https://api.anthropic.com',
  });

  @override
  Map<String, String> get headers => {
    'x-api-key': apiKey,
    'anthropic-version': '2026-10-21',
  };

  /// The models, newest first as the API lists them.
  @override
  Future<List<ModelInfo>> listModels() async {
    final json = await getJson('/v1/models?limit=1000');
    final data = json['data'] as List? ?? const [];
    return [
      for (final m in data.cast<Map<String, dynamic>>())
        (
          id: m['id'] as String,
          name: (m['display_name'] as String?)?.trim().isNotEmpty == true
              ? (m['display_name'] as String).trim()
              : m['id'] as String,
          main: true,
        ),
    ];
  }

  /// The most output tokens [model] can produce in one response.
  Future<int> maxOutputTokens(String model) async {
    final json = await getJson('/v1/models/$model');
    return json['max_tokens'] as int? ?? _streamMaxTokens;
  }

  /// Claude sends no thoughts, so [onThought] is never called.
  @override
  Stream<String> generateStream({
    required String model,
    required String prompt,
    required String input,
    List<PromptImage> images = const [],
    void Function(String heading)? onThought,
    void Function(int tokens)? onTokens,
  }) async* {
    final limit = await maxOutputTokens(model);
    final reply = events('/v1/messages', {
      'model': model,
      'max_tokens': limit < _streamMaxTokens ? limit : _streamMaxTokens,
      'stream': true,
      'system': prompt,
      'messages': [
        {
          'role': 'user',
          'content': images.isEmpty
              ? input
              : [
                  {'type': 'text', 'text': input},
                  for (final image in images) ...[
                    {'type': 'text', 'text': image.label},
                    {
                      'type': 'image',
                      'source': {
                        'type': 'base64',
                        'media_type': image.mimeType,
                        'data': base64Encode(image.bytes),
                      },
                    },
                  ],
                ],
        },
      ],
    });
    final usage = <String, int>{};
    void count(Object? counts) {
      if (counts is! Map) return;
      for (final MapEntry(:key, :value) in counts.entries) {
        if (key is String && key.endsWith('_tokens') && value is int) {
          usage[key] = value;
        }
      }
    }

    await for (final event in reply) {
      switch (event['type']) {
        case 'message_start':
          count((event['message'] as Map?)?['usage']);
        case 'content_block_delta':
          final delta = event['delta'] as Map?;
          final text = delta?['text'];
          if (delta?['type'] == 'text_delta' && text is String) yield text;
        case 'message_delta':
          count(event['usage']);
          final reason = (event['delta'] as Map?)?['stop_reason'];
          if (reason == 'refusal') {
            throw const AiException('Claude declined this request');
          }
          if (reason == 'max_tokens') {
            throw const AiException(
              'the response was cut off at the output limit',
            );
          }
        case 'error':
          final error = event['error'] as Map?;
          throw AiException('${error?['message'] ?? 'stream failed'}');
      }
    }
    final tokens = usage.values.fold(0, (sum, n) => sum + n);
    if (tokens > 0) onTokens?.call(tokens);
  }
}
