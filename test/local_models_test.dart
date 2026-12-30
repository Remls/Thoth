import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/transcription/local_models.dart';

void main() {
  late Directory dir;
  late List<http.BaseRequest> requests;

  final modelText = List.generate(4000, (i) => 'line $i ${i * i}').join();
  final modelGz = gzip.encode(modelText.codeUnits);
  final finderGz = gzip.encode('finder'.codeUnits);
  final model = LocalModel(
    'aa-bb',
    'Aa, Bb',
    const {'aa', 'bb'},
    bytes: modelGz.length,
    sha256: '${sha256.convert(modelGz)}',
  );
  final other = LocalModel(
    'bb-cc',
    'Bb, Cc',
    const {'bb', 'cc'},
    bytes: modelGz.length,
    sha256: '${sha256.convert(modelGz)}',
  );
  final finder = ModelFile(
    'finder.onnx',
    bytes: finderGz.length,
    sha256: '${sha256.convert(finderGz)}',
  );

  setUp(() {
    dir = Directory.systemTemp.createTempSync('models');
    requests = [];
  });
  tearDown(() => dir.deleteSync(recursive: true));

  List<String> files() =>
      [for (final f in dir.listSync()) f.uri.pathSegments.last]..sort();

  /// Answers with [body] for the model, as a server that takes ranges when
  /// [ranges], sending only the first [until] bytes of it.
  http.Client server({List<int>? body, int? until, bool ranges = true}) =>
      MockClient.streaming((request, _) async {
        requests.add(request);
        if (request.url.path.contains('finder')) {
          return http.StreamedResponse(Stream.value(finderGz), 200);
        }
        final range = request.headers['Range'];
        final from = ranges && range != null
            ? int.parse(RegExp(r'\d+').firstMatch(range)![0]!)
            : 0;
        final sent = (body ?? modelGz).sublist(from, until);
        return http.StreamedResponse(Stream.value(sent), from > 0 ? 206 : 200);
      });

  LocalModelStore store(http.Client Function() client) => LocalModelStore(
    dir: dir,
    client: client,
    models: [model, other],
    finder: finder,
  );

  test('a model is unpacked and kept, with the speech finder', () async {
    final models = store(server);
    expect(models.has(model), isFalse);
    expect(await models.download(model), isTrue);
    expect(models.downloaded, [model]);
    expect(files(), unorderedEquals([model.savedName, finder.savedName]));
    expect(
      File('${dir.path}/${model.savedName}').readAsStringSync(),
      modelText,
    );
    expect(requests.first.url.host, 'huggingface.co');

    await models.download(other);
    expect(requests.where((r) => r.url.path.contains('finder')), hasLength(1));

    models.delete(model);
    expect(models.downloaded, [other]);
  });

  test('a download that stopped early carries on', () async {
    final models = store(() => server(until: 100));
    await expectLater(
      models.download(model),
      throwsA(isA<LocalModelException>()),
    );
    expect(models.received(model), 100);
    expect(models.isDownloading(model), isFalse);

    final again = store(server);
    expect(again.received(model), 100);
    expect(await again.download(model), isTrue);
    expect(requests.last.headers['Range'], 'bytes=100-');
    expect(
      File('${dir.path}/${model.savedName}').readAsStringSync(),
      modelText,
    );
  });

  test('a server without ranges sends the model from the start', () async {
    await expectLater(
      store(() => server(until: 100)).download(model),
      throwsA(anything),
    );
    final models = store(() => server(ranges: false));
    expect(await models.download(model), isTrue);
    expect(models.has(model), isTrue);
  });

  test('a damaged download is dropped', () async {
    final damaged = Uint8List.fromList(modelGz)..[50] ^= 1;
    final models = store(() => server(body: damaged));
    await expectLater(
      models.download(model),
      throwsA(
        isA<LocalModelException>().having(
          (e) => e.message,
          'message',
          'The download was damaged.',
        ),
      ),
    );
    expect(models.has(model), isFalse);
    expect(models.received(model), 0);
  });

  test('an error from the server fails the download', () async {
    final models = store(() => MockClient((_) async => http.Response('', 503)));
    await expectLater(models.download(model), throwsA(anything));
    expect(files(), isEmpty);
  });

  test('a cancelled download leaves nothing behind', () async {
    final body = StreamController<List<int>>();
    final models = store(
      () => MockClient.streaming((request, _) async {
        return request.url.path.contains('finder')
            ? http.StreamedResponse(Stream.value(finderGz), 200)
            : http.StreamedResponse(body.stream, 200);
      }),
    );
    final started = Completer<void>();
    models.addListener(() {
      if (models.received(model) > 0 && !started.isCompleted) {
        started.complete();
      }
    });
    final result = models.download(model);
    body.add(modelGz.sublist(0, 100));
    await started.future;
    expect(models.isDownloading(model), isTrue);
    models.cancel(model);
    body.addError(http.ClientException('closed'));
    expect(await result, isFalse);
    expect(models.isDownloading(model), isFalse);
    expect(files(), [finder.savedName]);
  });

  test('a download job follows the model and ends with it', () async {
    final job = ModelDownloadJob(store(server), model);
    final progress = <double?>[];
    job.addListener(() => progress.add(job.progress));
    await job.run();
    expect(job.state, JobState.done);
    expect(progress, contains(1));

    final failed = ModelDownloadJob(
      LocalModelStore(
        dir: Directory('${dir.path}/other'),
        client: () => MockClient((_) async => http.Response('', 503)),
        models: [model],
        finder: finder,
      ),
      model,
    );
    await failed.run();
    expect(failed.state, JobState.failed);
    expect(failed.error, 'HTTP 503');
  });

  test('a lost connection fails the job and keeps what came', () async {
    Stream<List<int>> cut() async* {
      yield modelGz.sublist(0, 100);
      throw http.ClientException('lost');
    }

    final models = store(
      () => MockClient.streaming(
        (request, _) async => http.StreamedResponse(
          request.url.path.contains('finder') ? Stream.value(finderGz) : cut(),
          200,
        ),
      ),
    );
    final job = ModelDownloadJob(models, model);
    await job.run();
    expect(job.error, 'Network error. Check the internet connection.');
    expect(models.received(model), 100);
  });

  test('cancelling the model cancels its job', () async {
    final models = store(
      () => MockClient((_) => Completer<http.Response>().future),
    );
    final job = ModelDownloadJob(models, model);
    final ended = job.run();
    models.cancel(model);
    await ended;
    expect(job.state, JobState.cancelled);
    expect(models.isDownloading(model), isFalse);
  });

  test(
    'a language takes a downloaded model before the preferred one',
    () async {
      final models = store(server);
      expect(models.modelFor('bb'), model);
      expect(models.modelFor('zz'), isNull);
      await models.download(other);
      expect(models.modelFor('bb'), other);
      expect(models.modelFor('aa'), model);
    },
  );

  test('the listed models are complete and distinct', () {
    expect({for (final m in localModels) m.id}, hasLength(localModels.length));
    expect({
      for (final m in localModels) m.sha256,
    }, hasLength(localModels.length));
    for (final m in [...localModels, speechFinder]) {
      expect(m.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
    }
    expect(
      localModels.firstWhere((m) => m.languages.contains('en')).id,
      'en-es-it-pt',
    );
    expect(localModels.where((m) => m.languages.contains('dv')), isEmpty);
  });
}
