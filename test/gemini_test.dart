import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:thoth/ai/ai_client.dart';
import 'package:thoth/ai/gemini.dart';

const _base = 'https://gemini.test';

GeminiClient _client(MockClientHandler handler) {
  return GeminiClient(
    apiKey: 'test-key',
    client: MockClient(handler),
    baseUrl: _base,
  );
}

http.Response _jsonResponse(Object body, [int status = 200]) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

String _sse(List<Object> events) {
  return events.map((e) => 'data: ${jsonEncode(e)}\n\n').join();
}

Map<String, Object> _textEvent(List<Map<String, Object>> parts) {
  return {
    'candidates': [
      {
        'content': {'parts': parts},
      },
    ],
  };
}

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('gemini_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('upload starts a resumable session, then sends the bytes', () async {
    final file = File('${tmp.path}/a.mp3')..writeAsBytesSync([1, 2, 3, 4, 5]);
    final requests = <http.Request>[];
    final progress = <double>[];
    final gemini = _client((req) async {
      requests.add(req);
      if (req.url.path == '/upload/v1beta/files') {
        return http.Response(
          '{}',
          200,
          headers: {'x-goog-upload-url': '$_base/session/1'},
        );
      }
      return _jsonResponse({
        'file': {
          'name': 'files/abc',
          'uri': '$_base/v1beta/files/abc',
          'mimeType': 'audio/mpeg',
          'state': 'PROCESSING',
        },
      });
    });

    final uploaded = await gemini.upload(
      file,
      'audio/mpeg',
      onProgress: progress.add,
    );

    expect(requests[0].headers['x-goog-api-key'], 'test-key');
    expect(requests[0].headers['X-Goog-Upload-Command'], 'start');
    expect(requests[0].headers['X-Goog-Upload-Header-Content-Length'], '5');
    expect(
      requests[0].headers['X-Goog-Upload-Header-Content-Type'],
      'audio/mpeg',
    );
    expect(requests[1].url.toString(), '$_base/session/1');
    expect(requests[1].headers['X-Goog-Upload-Command'], 'upload, finalize');
    expect(requests[1].bodyBytes, [1, 2, 3, 4, 5]);
    expect(progress.last, 1.0);
    expect(uploaded.name, 'files/abc');
    expect(uploaded.state, 'PROCESSING');
  });

  test('upload reports the API error message', () async {
    final file = File('${tmp.path}/a.mp3')..writeAsBytesSync([1]);
    final gemini = _client(
      (req) async => _jsonResponse({
        'error': {'message': 'API key not valid'},
      }, 400),
    );
    expect(
      () => gemini.upload(file, 'audio/mpeg'),
      throwsA(
        isA<AiException>().having(
          (e) => e.message,
          'message',
          'API key not valid',
        ),
      ),
    );
  });

  test('waitUntilActive polls until the file is ready', () async {
    var polls = 0;
    final gemini = _client((req) async {
      polls++;
      return _jsonResponse({
        'name': 'files/abc',
        'uri': 'u',
        'mimeType': 'audio/mpeg',
        'state': polls < 3 ? 'PROCESSING' : 'ACTIVE',
      });
    });
    final ready = await gemini.waitUntilActive(
      const GeminiFile(
        name: 'files/abc',
        uri: 'u',
        mimeType: 'audio/mpeg',
        state: 'PROCESSING',
      ),
      interval: Duration.zero,
    );
    expect(ready.state, 'ACTIVE');
    expect(polls, 3);
  });

  test('waitUntilActive fails on any other final state', () async {
    final gemini = _client((req) async => _jsonResponse({}));
    expect(
      () => gemini.waitUntilActive(
        const GeminiFile(name: 'f', uri: 'u', mimeType: 'm', state: 'FAILED'),
      ),
      throwsA(isA<AiException>()),
    );
  });

  test('generateStream yields text parts and skips thoughts', () async {
    late http.Request sent;
    final gemini = _client((req) async {
      sent = req;
      return http.Response.bytes(
        utf8.encode(
          _sse([
            _textEvent([
              {'text': 'thinking', 'thought': true},
              {'text': '1\n00:00:01,000 --> '},
            ]),
            {'candidates': <Object>[]},
            _textEvent([
              {'text': '00:00:02,000\nދިވެހި\n'},
            ]),
          ]),
        ),
        200,
      );
    });

    final chunks = await gemini
        .generateStream(
          model: 'model-x',
          prompt: 'the prompt',
          file: const GeminiFile(
            name: 'files/abc',
            uri: 'file-uri',
            mimeType: 'audio/mpeg',
            state: 'ACTIVE',
          ),
        )
        .toList();

    expect(chunks.join(), '1\n00:00:01,000 --> 00:00:02,000\nދިވެހި\n');
    expect(sent.url.path, '/v1beta/models/model-x:streamGenerateContent');
    expect(sent.url.queryParameters, {'alt': 'sse'});
    final parts =
        (jsonDecode(sent.body) as Map)['contents'][0]['parts'] as List;
    expect(parts[0], {'text': 'the prompt'});
    expect(parts[1], {
      'file_data': {'mime_type': 'audio/mpeg', 'file_uri': 'file-uri'},
    });
  });

  test('generateStream fails on an error status or a blocked prompt', () async {
    final denied = _client(
      (req) async => _jsonResponse({
        'error': {'message': 'quota exceeded'},
      }, 429),
    );
    expect(
      denied.generateStream(model: 'm', prompt: 'p').toList(),
      throwsA(
        isA<AiException>().having(
          (e) => e.message,
          'message',
          'quota exceeded',
        ),
      ),
    );

    final blocked = _client(
      (req) async => http.Response(
        _sse([
          {
            'promptFeedback': {'blockReason': 'SAFETY'},
          },
        ]),
        200,
      ),
    );
    expect(
      blocked.generateStream(model: 'm', prompt: 'p').toList(),
      throwsA(isA<AiException>()),
    );
  });

  test('generateStream fails when the response stops early', () async {
    GeminiClient ending(String reason) => _client(
      (req) async => http.Response(
        _sse([
          _textEvent([
            {'text': 'Half a '},
          ]),
          {
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': 'line'},
                  ],
                },
                'finishReason': reason,
              },
            ],
          },
        ]),
        200,
      ),
    );
    expect(
      await ending('STOP').generateStream(model: 'm', prompt: 'p').toList(),
      ['Half a ', 'line'],
    );
    expect(
      ending('MAX_TOKENS').generateStream(model: 'm', prompt: 'p').toList(),
      throwsA(
        isA<AiException>().having(
          (e) => e.message,
          'message',
          'the response was cut off at the output limit',
        ),
      ),
    );
    expect(
      ending('SAFETY').generateStream(model: 'm', prompt: 'p').toList(),
      throwsA(
        isA<AiException>().having(
          (e) => e.message,
          'message',
          'the response stopped early (SAFETY)',
        ),
      ),
    );
  });

  test('listModels keeps the models that generate content', () async {
    final gemini = _client(
      (req) async => _jsonResponse({
        'models': [
          {
            'name': 'models/zeta',
            'supportedGenerationMethods': ['generateContent'],
          },
          {
            'name': 'models/embedder',
            'supportedGenerationMethods': ['embedContent'],
          },
          {
            'name': 'models/gemini-3.8-flash',
            'displayName': 'Gemini 3.8 Flash',
            'supportedGenerationMethods': ['generateContent', 'countTokens'],
          },
        ],
      }),
    );
    expect(await gemini.listModels(), [
      (id: 'gemini-3.8-flash', name: 'Gemini 3.8 Flash', main: true),
      (id: 'zeta', name: 'zeta', main: false),
    ]);
  });

  test('listVoiceModels keeps the models that speak', () async {
    final gemini = _client(
      (req) async => _jsonResponse({
        'models': [
          {
            'name': 'models/gemini-3.8-flash',
            'supportedGenerationMethods': ['generateContent'],
          },
          {'name': 'models/other-tts'},
          {'name': 'models/gemini-3.8-flash-lite-tts'},
          {
            'name': 'models/gemini-3.8-flash-tts',
            'displayName': 'Gemini 3.8 Flash TTS',
            'supportedGenerationMethods': ['generateContent'],
          },
        ],
      }),
    );
    expect(await gemini.listVoiceModels(), [
      (id: 'gemini-3.8-flash-tts', name: 'Gemini 3.8 Flash TTS', main: true),
      (
        id: 'gemini-3.8-flash-lite-tts',
        name: 'gemini-3.8-flash-lite-tts',
        main: true,
      ),
      (id: 'other-tts', name: 'other-tts', main: false),
    ]);
  });

  test('main Gemini models come first, newest and largest first', () {
    ModelInfo m(String id) => (id: id, name: id, main: isMainGeminiModel(id));
    final ids = [
      'gemini-3.8-flash-lite',
      'gemini-2.5-pro',
      'gemini-3.8-flash-preview-tts',
      'gemini-3.8-pro',
      'gemma-4-27b',
      'gemini-3.8-flash',
      'gemini-3.8-flash-image',
      'gemini-3.8-flash-live',
    ];
    expect(
      [
        for (final x in [
          for (final id in ids) m(id),
        ]..sort(compareGeminiModels))
          x.id,
      ],
      [
        'gemini-3.8-pro',
        'gemini-3.8-flash',
        'gemini-3.8-flash-lite',
        'gemini-2.5-pro',
        'gemini-3.8-flash-image',
        'gemini-3.8-flash-live',
        'gemini-3.8-flash-preview-tts',
        'gemma-4-27b',
      ],
    );
  });

  test('generateStream reports thought headings and the tokens used', () async {
    late Map<String, dynamic> body;
    final gemini = _client((req) async {
      body = jsonDecode(req.body) as Map<String, dynamic>;
      return http.Response.bytes(
        utf8.encode(
          _sse([
            _textEvent([
              {
                'text': '**Listening closely**\n\nThe audio has',
                'thought': true,
              },
            ]),
            _textEvent([
              {'text': ' two voices.', 'thought': true},
            ]),
            _textEvent([
              {'text': '**Lining up times**\n\nNext', 'thought': true},
            ]),
            {
              ..._textEvent([
                {'text': 'text'},
              ]),
              'usageMetadata': {'totalTokenCount': 1234},
            },
          ]),
        ),
        200,
      );
    });

    final headings = <String>[];
    final tokens = <int>[];
    final chunks = await gemini
        .generateStream(
          model: 'm',
          prompt: 'p',
          onThought: headings.add,
          onTokens: tokens.add,
        )
        .toList();

    expect(chunks, ['text']);
    expect(headings, ['Listening closely', 'Lining up times']);
    expect(tokens, [1234]);
    expect(body['generationConfig'], {
      'thinkingConfig': {'includeThoughts': true},
    });
  });

  test(
    'generateStream asks again without thoughts when they are refused',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final gemini = _client((req) async {
        bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
        if (bodies.length == 1) {
          return _jsonResponse({
            'error': {'message': 'Thinking is not supported by this model.'},
          }, 400);
        }
        return http.Response.bytes(
          utf8.encode(
            _sse([
              _textEvent([
                {'text': 'text'},
              ]),
            ]),
          ),
          200,
        );
      });

      final chunks = await gemini
          .generateStream(model: 'm', prompt: 'p', onThought: (_) {})
          .toList();

      expect(chunks, ['text']);
      expect(bodies, hasLength(2));
      expect(bodies.last.containsKey('generationConfig'), isFalse);
    },
  );

  test(
    'generateStream asks for small images, except from old models',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final gemini = _client((req) async {
        bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
        if (bodies.length == 1) {
          return _jsonResponse({
            'error': {'message': 'Thinking is not supported by this model.'},
          }, 400);
        }
        return http.Response(
          _sse([
            _textEvent([
              {'text': 'text'},
            ]),
          ]),
          200,
        );
      });
      Future<void> send(String model, {bool small = true}) => gemini
          .generateStream(
            model: model,
            prompt: 'p',
            images: const [
              PromptImage(label: 'Text 1:', bytes: [1], mimeType: 'image/png'),
            ],
            smallImages: small,
            onThought: (_) {},
          )
          .drain<void>();

      await send('gemini-3-flash');
      await send('gemini-2.5-flash');
      await send('gemini-3-flash', small: false);

      const small = {'mediaResolution': 'MEDIA_RESOLUTION_LOW'};
      const thinking = {
        'thinkingConfig': {'includeThoughts': true},
      };
      expect(
        [for (final body in bodies) body['generationConfig']],
        [
          {...small, ...thinking},
          small,
          thinking,
          thinking,
        ],
      );
    },
  );

  test('generateStream asks to think less where that is less', () async {
    final configs = <Object?>[];
    var refuse = false;
    final gemini = _client((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      configs.add((body['generationConfig'] as Map?)?['thinkingConfig']);
      if (refuse && configs.length == 1) {
        return _jsonResponse({
          'error': {'message': 'Thinking level LOW is not supported.'},
        }, 400);
      }
      return http.Response(
        _sse([
          _textEvent([
            {'text': 'text'},
          ]),
        ]),
        200,
      );
    });
    Future<List<String>> send(String model, {bool thoughts = true}) => gemini
        .generateStream(
          model: model,
          prompt: 'p',
          thinkLess: true,
          onThought: thoughts ? (_) {} : null,
        )
        .toList();

    await send('gemini-4-hydrogen');
    await send('gemini-4-hydrogen', thoughts: false);
    await send('gemini-3.5-flash-lite');
    await send('gemini-2.5-flash');
    expect(configs, [
      {'includeThoughts': true, 'thinkingLevel': 'low'},
      {'thinkingLevel': 'low'},
      {'includeThoughts': true},
      {'includeThoughts': true},
    ]);

    configs.clear();
    refuse = true;
    expect(await send('gemini-4-hydrogen'), ['text']);
    expect(configs.last, isNull);
  });

  test('thoughtHeading takes the bold opening of a summary', () {
    expect(
      thoughtHeading('**Checking speakers**\n\nMore'),
      'Checking speakers',
    );
    expect(thoughtHeading('no heading here'), isNull);
    expect(thoughtHeading('****'), isNull);
  });
}
