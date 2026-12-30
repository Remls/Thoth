import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/export/share_sheet.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/library_actions.dart';
import 'package:thoth/library/trash.dart';
import 'package:thoth/recording/recording_actions.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';
import 'package:thoth/ui/notice.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

class _BusySession extends Session {
  _BusySession(super.library, super.prefs, super.settings, super.media)
    : super(player: FakePlayback());

  final busy = <String>{};

  @override
  bool recordingBusy(String relPath) => busy.contains(relPath);
}

void main() {
  late Directory root;
  late Library library;
  late _BusySession session;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('library_actions_test');
    library = Library(root);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    session = _BusySession(
      library,
      prefs,
      await Settings.load(prefs, MemorySecretStore()),
      FakeMediaTools(),
    );
  });

  tearDown(() {
    appNotices.dismiss();
    root.deleteSync(recursive: true);
  });

  Recording add(String relPath) => library.describe(
    File(p.join(root.path, relPath))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('x'),
  );

  bool exists(String relPath) => File(p.join(root.path, relPath)).existsSync();

  Future<BuildContext> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox())),
    );
    return tester.element(find.byType(SizedBox).first);
  }

  testWidgets(
    'trashing several skips busy ones and undo brings back the rest',
    (tester) async {
      final all = [add('a/one.mp3'), add('b/one.mp3'), add('b/two.mp3')];
      final older = add('a/older.mp3');
      Trash(library).trashRecording(older.file);
      session.busy.add('b/two.mp3');
      final context = await pump(tester);
      var changes = 0;

      expect(
        await trashRecordings(context, session, all, () => changes++),
        isTrue,
      );
      expect(exists('a/one.mp3') || exists('b/one.mp3'), isFalse);
      expect(exists('b/two.mp3'), isTrue);
      final notice = appNotices.current!;
      expect(notice.text, 'Moved 2 recordings to trash');
      expect(notice.detail, 'Skipped 1 recording with a running job');

      notice.action!.onPressed();
      expect(exists('a/one.mp3') && exists('b/one.mp3'), isTrue);
      expect(exists('a/older.mp3'), isFalse);
      expect(changes, 1);
    },
  );

  testWidgets('trashing does nothing when every recording is busy', (
    tester,
  ) async {
    final one = add('a/one.mp3');
    session.busy.add('a/one.mp3');
    final context = await pump(tester);
    expect(await trashRecordings(context, session, [one], () {}), isFalse);
    expect(exists('a/one.mp3'), isTrue);
  });

  testWidgets('moving several skips busy ones and taken names', (tester) async {
    add('to/one.mp3');
    final all = [
      add('a/one.mp3'),
      add('a/two.mp3'),
      add('b/three.mp3'),
      add('b/two.mp3'),
      add('to/four.mp3'),
    ];
    session.busy.add('b/three.mp3');
    final context = await pump(tester);

    bool? done;
    unawaited(
      moveRecordings(context, session, all).then((value) => done = value),
    );
    await tester.pumpAndSettle();
    expect(find.text('Move 5 recordings'), findsOneWidget);
    await tester.tap(find.text('to'));
    await tester.pump();
    await tester.tap(find.text('Move'));
    await tester.pumpAndSettle();

    expect(done, isTrue);
    expect(exists('to/two.mp3') && exists('to/four.mp3'), isTrue);
    expect(exists('a/two.mp3'), isFalse);
    expect(
      exists('a/one.mp3') && exists('b/two.mp3') && exists('b/three.mp3'),
      isTrue,
    );
    expect(appNotices.current!.text, 'Moved 1 recording to to');
    expect(
      appNotices.current!.detail,
      'Skipped 1 recording with a running job and '
      '2 recordings whose name is taken there',
    );
  });

  testWidgets('undo brings back the folder it trashed', (tester) async {
    add('set/one.mp3');
    final context = await pump(tester);
    final folder = Directory(p.join(root.path, 'set'));
    var changes = 0;

    await trashFolder(context, session, folder, () => changes++);
    final undo = appNotices.current!.action!.onPressed;
    add('set/two.mp3');
    Trash(library).trashFolder(folder);
    undo();
    expect(exists('set/one.mp3'), isTrue);
    expect(exists('set/two.mp3'), isFalse);
    expect(changes, 1);

    undo();
    expect(Trash(library).items().single.name, 'set');
  });

  test('two or more recordings combine only within one folder', () {
    final one = add('a/one.mp3');
    final two = add('a/two.mp3');
    final other = add('b/one.mp3');
    expect(combineFolderOf([one, two])?.path, p.join(root.path, 'a'));
    expect(combineFolderOf([add('x.mp3'), add('y.mp3')])?.path, root.path);
    expect(combineFolderOf([one]), isNull);
    expect(combineFolderOf([one, other]), isNull);
  });

  testWidgets('a zip waits for a running job', (tester) async {
    final all = [add('a/one.mp3'), add('a/two.mp3')];
    session.busy.add('a/two.mp3');
    final context = await pump(tester);
    expect(await shareRecordingsZip(context, session, all), isFalse);
    expect(appNotices.current!.text, 'Wait for the running job to finish');
  });
}
