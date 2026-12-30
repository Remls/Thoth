import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:thoth/ai/ai_client.dart';
import 'package:thoth/ai/model_names.dart';
import 'package:thoth/ai/openai.dart';

const _base = 'https://openai.test';

OpenAIClient _client(MockClientHandler handler) {
  return OpenAIClient(
    apiKey: 'test-key',
    client: MockClient(handler),
    baseUrl: _base,
  );
}

http.Response _json(Object body, [int status = 200]) {
  return http.Response.bytes(utf8.encode(jsonEncode(body)), status);
}

http.Response _sse(List<Map<String, Object?>> events) {
  final body = events
      .map((e) => 'event: ${e['type']}\ndata: ${jsonEncode(e)}\n\n')
      .join();
  return http.Response.bytes(utf8.encode(body), 200);
}

Map<String, Object?> _text(String text) => {
  'type': 'response.output_text.delta',
  'delta': text,
};

Map<String, Object?> _completed(int tokens) => {
  'type': 'response.completed',
  'response': {
    'status': 'completed',
    'usage': {'total_tokens': tokens},
  },
};

void main() {
  test('listModels keeps text models, newest first', () async {
    late http.Request sent;
    final openai = _client((req) async {
      sent = req;
      return _json({
        'data': [
          {'id': 'gpt-5', 'created': 30},
          {'id': 'gpt-5-2026-01-01', 'created': 20},
          {'id': 'o9-mini', 'created': 40},
          {'id': 'gpt-4o-transcribe', 'created': 50},
          {'id': 'text-embedding-3-large', 'created': 60},
          {'id': 'dall-e-3', 'created': 70},
        ],
      });
    });

    final models = await openai.listModels();

    expect(sent.headers['Authorization'], 'Bearer test-key');
    expect(
      [for (final m in models) m.id],
      ['o9-mini', 'gpt-5', 'gpt-5-2026-01-01'],
    );
    expect([for (final m in models) m.main], [true, true, false]);
    expect(models[1].name, 'GPT-5');
  });

  test('generateStream sends the prompt and images, and yields text', () async {
    late Map<String, dynamic> body;
    final openai = _client((req) async {
      body = jsonDecode(req.body) as Map<String, dynamic>;
      return _sse([
        {'type': 'response.created'},
        _text('Hello '),
        _text('ދިވެހި'),
        _completed(10),
      ]);
    });

    final chunks = await openai
        .generateStream(
          model: 'gpt-x',
          prompt: 'the prompt',
          input: 'text',
          images: const [
            PromptImage(label: 'Photo 1', bytes: [1, 2], mimeType: 'image/png'),
          ],
        )
        .toList();

    expect(chunks.join(), 'Hello ދިވެހި');
    expect(body['model'], 'gpt-x');
    expect(body['instructions'], 'the prompt');
    expect(body['stream'], isTrue);
    expect(body.containsKey('reasoning'), isFalse);
    expect(body['input'], [
      {
        'role': 'user',
        'content': [
          {'type': 'input_text', 'text': 'text'},
          {'type': 'input_text', 'text': 'Photo 1'},
          {'type': 'input_image', 'image_url': 'data:image/png;base64,AQI='},
        ],
      },
    ]);
  });

  test('generateStream reports reasoning headings and tokens', () async {
    late Map<String, dynamic> body;
    final openai = _client((req) async {
      body = jsonDecode(req.body) as Map<String, dynamic>;
      return _sse([
        {
          'type': 'response.reasoning_summary_text.delta',
          'output_index': 0,
          'summary_index': 0,
          'delta': '**Reading the',
        },
        {
          'type': 'response.reasoning_summary_text.delta',
          'output_index': 0,
          'summary_index': 0,
          'delta': ' transcript**\n\nIt has',
        },
        {
          'type': 'response.reasoning_summary_text.delta',
          'output_index': 0,
          'summary_index': 1,
          'delta': '**Choosing words**',
        },
        _text('text'),
        _completed(4321),
      ]);
    });

    final headings = <String>[];
    final tokens = <int>[];
    final chunks = await openai
        .generateStream(
          model: 'm',
          prompt: 's',
          input: 'i',
          onThought: headings.add,
          onTokens: tokens.add,
        )
        .toList();

    expect(chunks, ['text']);
    expect(headings, ['Reading the transcript', 'Choosing words']);
    expect(tokens, [4321]);
    expect(body['reasoning'], {'summary': 'auto'});
  });

  test(
    'generateStream asks again without reasoning when it is refused',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final openai = _client((req) async {
        bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
        if (bodies.length == 1) {
          return _json({
            'error': {
              'message':
                  "Unsupported parameter: 'reasoning.summary' is not "
                  'supported with this model.',
            },
          }, 400);
        }
        return _sse([_text('text'), _completed(5)]);
      });

      final chunks = await openai
          .generateStream(
            model: 'm',
            prompt: 's',
            input: 'i',
            onThought: (_) {},
          )
          .toList();

      expect(chunks, ['text']);
      expect(bodies, hasLength(2));
      expect(bodies.last.containsKey('reasoning'), isFalse);
    },
  );

  test('generateStream fails on errors, truncation and refusals', () async {
    Future<Object?> failure(http.Response response) async {
      try {
        await _client((_) async => response)
            .generateStream(model: 'm', prompt: 's', input: 'i')
            .drain<void>();
      } on AiException catch (e) {
        return e.message;
      }
      return null;
    }

    expect(
      await failure(
        _json({
          'error': {'message': 'Incorrect API key provided'},
        }, 401),
      ),
      'Incorrect API key provided',
    );
    expect(
      await failure(
        _sse([
          _text('part'),
          {
            'type': 'response.incomplete',
            'response': {
              'incomplete_details': {'reason': 'max_output_tokens'},
            },
          },
        ]),
      ),
      'the response was cut off at the output limit',
    );
    expect(
      await failure(
        _sse([
          {
            'type': 'response.failed',
            'response': {
              'error': {'message': 'The server had an error'},
            },
          },
        ]),
      ),
      'The server had an error',
    );
    expect(
      await failure(
        _sse([
          {'type': 'error', 'message': 'Rate limit reached'},
        ]),
      ),
      'Rate limit reached',
    );
    expect(
      await failure(
        _sse([
          {'type': 'response.refusal.delta', 'delta': "I can't help"},
          _completed(3),
        ]),
      ),
      'ChatGPT declined this request',
    );
  });

  test('openAIModelName reads like OpenAI writes it', () {
    expect(openAIModelName('gpt-5'), 'GPT-5');
    expect(openAIModelName('gpt-5.1-mini'), 'GPT-5.1 Mini');
    expect(openAIModelName('gpt-4o'), 'GPT-4o');
    expect(openAIModelName('o3-mini'), 'o3-mini');
  });
}
