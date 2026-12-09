import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoth/craig.dart';
import 'package:thoth/craig_import.dart';
import 'package:thoth/craig_import_dialog.dart';
import 'package:thoth/job.dart';
import 'package:thoth/library.dart';

import 'fake_media_tools.dart';

const url = 'https://craig.horse/rec/AbCdEf123456?key=k';

CraigClient craigAnswering({
  bool live = false,
  String? error,
  List<Uri>? asked,
}) => CraigClient(
  MockClient((req) async {
    asked?.add(req.url);
    if (error != null) return http.Response(jsonEncode({'code': error}), 401);
    return http.Response(
      jsonEncode({
        'recording': {'startTime': '2026-01-02T03:04:05Z'},
        'users': [
          {'track': 1},
          {'track': 2},
        ],
        'duration': 88.4,
        'live': live,
      }),
      200,
    );
  }),
);

void main() {
  test('craigRecordingName uses the start time', () {
    expect(
      craigRecordingName(DateTime(2026, 1, 2, 3, 4)),
      'Craig 2026-01-02 03.04',
    );
    expect(craigRecordingName(null), 'Craig recording');
  });

  Future<Future<({CraigLink link, String name})?> Function()> openDialog(
    WidgetTester tester,
    CraigClient craig, {
    String text = '',
  }) async {
    late Future<({CraigLink link, String name})?> result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                result = askCraigLink(context, craig: craig, text: text),
            child: const Text('open'),
          ),
        ),
      ),
    );
    return () => result;
  }

  testWidgets('pastes a link and checks it', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? {'text': ' Join: $url '} : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await openDialog(tester, craigAnswering());
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Paste'));
    await tester.pumpAndSettle();
    expect(find.text('Join: $url'), findsOneWidget);
    expect(find.textContaining('2 tracks'), findsOneWidget);
    expect(find.byTooltip('Paste'), findsNothing);

    await tester.tap(find.byTooltip('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('Join: $url'), findsNothing);
    expect(find.textContaining('2 tracks'), findsNothing);
    expect(find.byTooltip('Paste'), findsOneWidget);
  });

  testWidgets('checks the link, names the recording and returns both', (
    tester,
  ) async {
    final result = await openDialog(tester, craigAnswering());
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'not a link');
    await tester.pumpAndSettle();
    expect(find.text('This is not a Craig recording link'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'See $url');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('2 tracks, 1:28'), findsOneWidget);
    final name = craigRecordingName(
      DateTime.utc(2026, 1, 2, 3, 4, 5).toLocal(),
    );
    expect(find.text(name), findsOneWidget);

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(await result(), (link: (id: 'AbCdEf123456', key: 'k'), name: name));
  });

  testWidgets('shows why a link cannot be imported', (tester) async {
    for (final (craig, message) in [
      (craigAnswering(live: true), 'This recording is still going'),
      (craigAnswering(error: 'invalid_key'), "The link's key is wrong"),
    ]) {
      await openDialog(tester, craig, text: url);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      final next = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Next'),
      );
      expect(next.onPressed, isNull);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('asks Craig once about a link typed a key at a time', (
    tester,
  ) async {
    final asked = <Uri>[];
    await openDialog(tester, craigAnswering(asked: asked));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    for (final key in ['k', 'ke', 'key']) {
      await tester.enterText(
        find.byType(TextField).first,
        'https://craig.horse/rec/AbCdEf123456?key=$key',
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(asked, isEmpty);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(asked, hasLength(1));
    expect(asked.single.queryParameters['key'], 'key');
    expect(find.text('2 tracks, 1:28'), findsOneWidget);
  });

  test('craigImportEnding says what became of an import', () async {
    final root = Directory.systemTemp.createTempSync('craig_ending_test');
    addTearDown(() => root.deleteSync(recursive: true));
    CraigImportJob importing(String name) => CraigImportJob(
      library: Library(root),
      link: (id: 'AbCdEf123456', key: 'k'),
      folder: root,
      outputStem: name,
      media: FakeMediaTools(),
      clientFactory: () => MockClient(
        (_) async => http.Response(jsonEncode({'code': 'invalid_key'}), 401),
      ),
    );

    final failed = importing('call');
    await failed.run();
    expect(failed.state, JobState.failed);
    expect(craigImportEnding(failed), "Import failed: The link's key is wrong");

    final cancelled = importing('call')..cancel();
    await cancelled.run();
    expect(craigImportEnding(cancelled), 'Import cancelled');

    final done = importing('call')..state = JobState.done;
    expect(craigImportEnding(done), 'Imported call');
  });
}
