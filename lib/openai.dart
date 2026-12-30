import 'dart:convert';

import 'ai_client.dart';
import 'model_names.dart';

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

class OpenAIClient extends AiClient {
  OpenAIClient({
    required super.apiKey,
    required super.client,
    super.baseUrl = 'https://api.openai.com',
  });

  @override
  Map<String, String> get headers => {'Authorization': 'Bearer $apiKey'};

  /// The models that write text replies, newest first. Ids without a date
  /// on the end are the [ModelInfo.main] ones.
  @override
  Future<List<ModelInfo>> listModels() async {
    final json = await getJson('/v1/models');
    final data =
        (json['data'] as List? ?? const []).cast<Map<String, dynamic>>().where((
          m,
        ) {
          final id = m['id'];
          if (id is! String) return false;
          if (!RegExp(r'^(gpt-|o\d)').hasMatch(id)) return false;
          return !_notText.any(id.contains);
        }).toList()..sort(
          (a, b) =>
              (b['created'] as int? ?? 0).compareTo(a['created'] as int? ?? 0),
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

  @override
  Stream<String> generateStream({
    required String model,
    required String prompt,
    required String input,
    List<PromptImage> images = const [],
    void Function(String heading)? onThought,
    void Function(int tokens)? onTokens,
  }) async* {
    final reply = events(
      '/v1/responses',
      {
        'model': model,
        'instructions': prompt,
        'stream': true,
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
      },
      thoughts: onThought == null
          ? null
          : {
              'reasoning': {'summary': 'auto'},
            },
      thoughtWord: 'reasoning',
    );
    final summaries = <Object?, StringBuffer>{};
    var refused = false;
    await for (final event in reply) {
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
          throw AiException(
            reason == 'max_output_tokens'
                ? 'the response was cut off at the output limit'
                : 'the response stopped early ($reason)',
          );
        case 'response.failed':
          final error = response?['error'] as Map?;
          throw AiException('${error?['message'] ?? 'generation failed'}');
        case 'error':
          throw AiException('${event['message'] ?? 'stream failed'}');
      }
    }
    if (refused) throw const AiException('ChatGPT declined this request');
  }

  void _report(Map? response, void Function(int tokens)? onTokens) {
    final tokens = (response?['usage'] as Map?)?['total_tokens'];
    if (tokens is int && tokens > 0) onTokens?.call(tokens);
  }
}
