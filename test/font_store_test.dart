import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:thoth/languages/font_store.dart';

const _css = '''
@font-face {
  font-family: 'Sample Sans';
  font-style: normal;
  font-weight: 400;
  src: url(https://fonts.gstatic.com/s/sample/400.ttf) format('truetype');
}
@font-face {
  font-family: 'Sample Sans';
  font-style: italic;
  font-weight: 400;
  src: url(https://fonts.gstatic.com/s/sample/400i.ttf) format('truetype');
}
@font-face {
  font-family: 'Sample Sans';
  font-style: normal;
  font-weight: 700;
  src: url(https://fonts.gstatic.com/s/sample/700.ttf) format('truetype');
}
''';

void main() {
  late Directory dir;
  late List<String> requests;
  late Map<String, List<int>> registered;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('fonts');
    requests = [];
    registered = {};
  });
  tearDown(() => dir.deleteSync(recursive: true));

  http.Client server({bool fail = false, bool onlyDefault = false}) =>
      MockClient((request) async {
        requests.add(request.url.toString());
        if (fail) return http.Response('', 503);
        final url = request.url;
        if (url.host == 'fonts.googleapis.com') {
          if (onlyDefault && url.query.contains('wght')) {
            return http.Response('', 400);
          }
          return http.Response(_css, 200);
        }
        return http.Response.bytes(
          Uint8List.fromList(url.pathSegments.last.codeUnits),
          200,
        );
      });

  FontStore store(http.Client Function() client) => FontStore(
    dir: dir,
    client: client,
    register: (family, files) async =>
        registered[family] = [for (final f in files) f.length],
  );

  test('the stylesheet gives each upright weight', () {
    expect(parseFontCss(_css), {
      400: Uri.parse('https://fonts.gstatic.com/s/sample/400.ttf'),
      700: Uri.parse('https://fonts.gstatic.com/s/sample/700.ttf'),
    });
  });

  test('a font downloads once and loads from the folder after', () async {
    final fonts = store(server);
    expect(fonts.stateOf('Sample Sans'), FontState.missing);
    expect(fonts.stateOf('Faruma'), FontState.bundled);
    await fonts.ready('Sample Sans');
    expect(fonts.stateOf('Sample Sans'), FontState.ready);
    expect(registered['Sample Sans'], [7, 7]);
    expect(requests.first, contains('family=Sample+Sans:wght@400;700'));
    expect(
      File(p.join(dir.path, 'Sample Sans', '700.ttf')).readAsStringSync(),
      '700.ttf',
    );

    requests.clear();
    final again = store(() => server(fail: true));
    await again.ready('Sample Sans');
    expect(again.stateOf('Sample Sans'), FontState.ready);
    expect(requests, isEmpty);
  });

  test('a family without the weights takes its default', () async {
    final fonts = store(() => server(onlyDefault: true));
    await fonts.ready('Sample Sans');
    expect(fonts.stateOf('Sample Sans'), FontState.ready);
    expect(requests[1], endsWith('family=Sample+Sans'));
  });

  test('a failed download leaves nothing and can be tried again', () async {
    final fonts = store(() => server(fail: true));
    fonts.fetch(['Sample Sans', 'Noto Sans']);
    expect(fonts.stateOf('Sample Sans'), FontState.downloading);
    await fonts.ready('Sample Sans');
    expect(fonts.stateOf('Sample Sans'), FontState.failed);
    expect(dir.listSync(), isEmpty);
    expect(requests.where((r) => r.contains('Noto')), isEmpty);
  });

  test('download progress counts the bytes of every weight', () async {
    final fonts = store(server);
    final seen = <(int, int)?>[];
    fonts.addListener(() => seen.add(fonts.progressOf('Sample Sans')));
    await fonts.ready('Sample Sans');
    expect(seen.whereType<(int, int)>().last, (14, 14));
    expect(fonts.progressOf('Sample Sans'), isNull);
  });

  test('progress has no total when a size is unknown', () async {
    final fonts = store(
      () => MockClient.streaming((request, _) async {
        if (request.url.host == 'fonts.googleapis.com') {
          return http.StreamedResponse(Stream.value(_css.codeUnits), 200);
        }
        return http.StreamedResponse(
          Stream.value([1, 2, 3]),
          200,
          contentLength: request.url.path.contains('700') ? 3 : null,
        );
      }),
    );
    final seen = <(int, int)?>[];
    fonts.addListener(() => seen.add(fonts.progressOf('Sample Sans')));
    await fonts.ready('Sample Sans');
    expect(seen.whereType<(int, int)>().last, (6, 0));
  });

  test('a preview loads only the characters of its text', () async {
    final fonts = store(server);
    expect(fonts.previewOf('Faruma', 'abc'), 'Faruma');
    expect(fonts.previewOf('Sample Sans', 'Sample'), isNull);
    await pumpEventQueue();
    final name = fonts.previewOf('Sample Sans', 'Sample');
    expect(name, endsWith('Sample Sans'));
    expect(registered[name], [7]);
    expect(requests.first, endsWith('family=Sample+Sans&text=Sample'));
    expect(fonts.stateOf('Sample Sans'), FontState.missing);
    expect(dir.listSync(), isEmpty);

    await fonts.ready('Sample Sans');
    expect(fonts.previewOf('Sample Sans', 'Sample'), 'Sample Sans');
  });

  test('without a folder nothing downloads', () async {
    final fonts = FontStore(client: server);
    await fonts.ready('Sample Sans');
    expect(fonts.stateOf('Sample Sans'), FontState.missing);
    expect(requests, isEmpty);
  });
}
