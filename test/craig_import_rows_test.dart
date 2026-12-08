import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/craig_import.dart';
import 'package:thoth/job.dart';
import 'package:thoth/library.dart';
import 'package:thoth/library_list.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

const link = (id: 'AbCdEf123456', key: 'k');

void main() {
  late Directory root;
  late Library library;

  setUp(() {
    root = Directory.systemTemp.createTempSync('craig_import_rows_test');
    library = Library(root);
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('withFolders adds an empty section for a folder without one', () {
    final calls = Directory(p.join(root.path, 'calls'));
    final talks = Directory(p.join(root.path, 'talks'));
    final sections = withFolders(
      [LibrarySection('calls', const [], folder: calls)],
      [calls, talks, root],
      root,
    );
    expect(
      [for (final s in sections) (s.title, s.folder?.path)],
      [('calls', calls.path), ('talks', talks.path), (looseSectionTitle, null)],
    );
  });

  testWidgets('an import shows in its folder and opens on tap', (tester) async {
    final folder = Directory(p.join(root.path, 'calls'));
    final job = CraigImportJob(
      library: library,
      link: link,
      folder: folder,
      outputStem: 'Weekly call',
      media: FakeMediaTools(),
    )..setStatus('Downloading the tracks (1.0 of 4.0 MB)', progress: 0.25);
    CraigImportJob? tapped;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryList(
            sections: [LibrarySection('calls', const [], folder: folder)],
            selected: null,
            expanded: {'calls'},
            durationOf: (_) => null,
            isBusy: (_) => false,
            onSelect: (_) {},
            onFolderAction: (_, _) {},
            onRecordingAction: (_, _) {},
            importsIn: (_) => [job],
            onImportTap: (j) => tapped = j,
          ),
        ),
      ),
    );

    expect(find.text('Weekly call'), findsOneWidget);
    expect(find.text('Downloading the tracks (1.0 of 4.0 MB)'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNWidgets(2));

    job.setStatus('Mixing 2 tracks (0:10 of 1:00)', progress: 0.5);
    await tester.pump();
    expect(find.text('Mixing 2 tracks (0:10 of 1:00)'), findsOneWidget);

    await tester.tap(find.text('Weekly call'));
    expect(tapped, job);
  });

  test('a running import is listed under its recording path', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final answer = Completer<http.Response>();
    final session = Session(
      library,
      prefs,
      await Settings.load(prefs, MemorySecretStore()),
      FakeMediaTools(),
      player: FakePlayback(),
      httpClient: () => MockClient((_) => answer.future),
    );
    final job = session.startCraigImport(
      link,
      Directory(p.join(root.path, 'calls')),
      'call',
    );
    await pumpEventQueue();

    expect(session.craigImports, [job]);
    expect(session.jobFor(JobKind.craigImport, 'calls/call.opus'), job);
    expect(session.folderBusy(Directory(p.join(root.path, 'calls'))), isTrue);

    answer.complete(http.Response('', 500));
    await pumpEventQueue();
    expect(job.state, JobState.failed);
    expect(session.craigImports, isEmpty);
  });

  test('craigImportProblem refuses a name in use or being imported', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final answer = Completer<http.Response>();
    final session = Session(
      library,
      prefs,
      await Settings.load(prefs, MemorySecretStore()),
      FakeMediaTools(),
      player: FakePlayback(),
      httpClient: () => MockClient((_) => answer.future),
    );
    final calls = Directory(p.join(root.path, 'calls'))..createSync();
    File(p.join(calls.path, 'old.mp3')).writeAsStringSync('x');

    expect(session.craigImportProblem(calls, 'new'), isNull);
    expect(session.craigImportProblem(calls, '.new'), isNotNull);
    expect(
      session.craigImportProblem(calls, 'old'),
      'A recording with that name already exists here',
    );

    session.startCraigImport(link, calls, 'new');
    await pumpEventQueue();
    expect(
      session.craigImportProblem(calls, ' new '),
      'A recording with that name is already being imported here',
    );
    expect(session.craigImportProblem(root, 'new'), isNull);

    answer.complete(http.Response('', 500));
    await pumpEventQueue();
    expect(session.craigImportProblem(calls, 'new'), isNull);
  });
}
