import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoth/craig.dart';
import 'package:thoth/link_field.dart';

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
  late List<CheckedLink?> checked;

  setUp(() => checked = []);

  Future<void> show(
    WidgetTester tester,
    CraigClient craig, {
    String text = '',
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: LinkField(
          key: UniqueKey(),
          craig: craig,
          text: text,
          onChecked: checked.add,
        ),
      ),
    ),
  );

  test('linkProblem tells other links from text that is not a link', () {
    expect(linkProblem(''), isNull);
    expect(linkProblem('See $url'), isNull);
    expect(linkProblem('not a link'), 'This is not a link');
    expect(
      linkProblem('https://example.com/watch?v=1'),
      'Only Craig recording links can be imported',
    );
  });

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
    await show(tester, craigAnswering());
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Paste'));
    await tester.pumpAndSettle();
    expect(find.text('Join: $url'), findsOneWidget);
    expect(find.textContaining('2 tracks'), findsOneWidget);
    expect(find.byTooltip('Paste'), findsNothing);
    expect(checked.single?.link, (id: 'AbCdEf123456', key: 'k'));

    await tester.tap(find.byTooltip('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('Join: $url'), findsNothing);
    expect(find.textContaining('2 tracks'), findsNothing);
    expect(find.byTooltip('Paste'), findsOneWidget);
    expect(checked.last, isNull);
  });

  testWidgets('checks a typed link and reports it', (tester) async {
    await show(tester, craigAnswering());
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'not a link');
    await tester.pumpAndSettle();
    expect(find.text('This is not a link'), findsOneWidget);
    expect(checked, isEmpty);

    await tester.enterText(find.byType(TextField), 'See $url');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('2 tracks, 1:28'), findsOneWidget);
    expect(checked.single?.info.tracks, 2);
  });

  testWidgets('shows why a link cannot be imported', (tester) async {
    for (final (craig, message) in [
      (craigAnswering(live: true), 'This recording is still going'),
      (craigAnswering(error: 'invalid_key'), "The link's key is wrong"),
    ]) {
      await show(tester, craig, text: url);
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      expect(checked, isEmpty);
    }
  });

  testWidgets('asks Craig once about a link typed a key at a time', (
    tester,
  ) async {
    final asked = <Uri>[];
    await show(tester, craigAnswering(asked: asked));
    await tester.pumpAndSettle();

    for (final key in ['k', 'ke', 'key']) {
      await tester.enterText(
        find.byType(TextField),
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
}
