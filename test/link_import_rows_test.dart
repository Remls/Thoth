import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/importing/craig.dart';
import 'package:thoth/importing/craig_import.dart';
import 'package:thoth/importing/link_import.dart';
import 'package:thoth/importing/link_read.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/jobs/job_keeper.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/library_list.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'fake_video_downloader.dart';
import 'settings_test.dart' show MemorySecretStore;

const link = (id: 'AbCdEf123456', key: 'k');

class _Keeper implements BackgroundKeeper {
  final titles = <String>[];
  (String, String?)? announced;

  @override
  Future<void> keepAlive(List<JobNote> jobs) async =>
      titles.addAll([for (final job in jobs) job.title]);

  @override
  Future<void> release() async {}

  @override
  Future<void> announce(String title, String text, {String? open}) async =>
      announced = (text, open);
}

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

  testWidgets('a download shows in its folder and opens on tap', (
    tester,
  ) async {
    final folder = Directory(p.join(root.path, 'calls'));
    final job = CraigImportJob(
      library: library,
      link: link,
      folder: folder,
      outputStem: 'Weekly call',
      media: FakeMediaTools(),
    )..setStatus('Downloading the tracks', progress: 0.25);
    var failed = false;
    PendingImport pending() => (
      relPath: 'calls/Weekly call.opus',
      name: 'Weekly call',
      craig: true,
      video: false,
      status: () => failed
          ? 'Step 1 of 2 failed'
          : 'Step 1 of 2: downloading (${(job.progress! * 100).floor()}%)',
      failed: failed,
      job: failed ? null : job,
    );
    PendingImport? tapped;
    Widget list() => MaterialApp(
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
          importsIn: (_) => [pending()],
          onImportTap: (i) => tapped = i,
        ),
      ),
    );
    await tester.pumpWidget(list());

    expect(find.text('Weekly call'), findsOneWidget);
    expect(find.text('Step 1 of 2: downloading (25%)'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNWidgets(2));

    job.setStatus('Mixing 2 tracks', progress: 0.5);
    await tester.pump();
    expect(find.text('Step 1 of 2: downloading (50%)'), findsOneWidget);

    await tester.tap(find.text('Weekly call'));
    expect(tapped?.relPath, 'calls/Weekly call.opus');

    failed = true;
    await tester.pumpWidget(list());
    expect(find.text('Step 1 of 2 failed'), findsOneWidget);
    expect(find.byIcon(Symbols.error), findsOneWidget);
  });

  Future<Session> session(Future<http.Response> answer) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    return Session(
      library,
      prefs,
      await Settings.load(prefs, MemorySecretStore()),
      FakeMediaTools(),
      player: FakePlayback(),
      httpClient: () => MockClient((_) => answer),
      downloader: FakeVideoDownloader(),
    );
  }

  final craig = CraigCheckedLink(
    link,
    const CraigInfo(startTime: null, tracks: 2, duration: 60, live: false),
  );

  test('a download is listed under its recording path', () async {
    final answer = Completer<http.Response>();
    final s = await session(answer.future);
    final job = s.linkImports.start(
      craig,
      Directory(p.join(root.path, 'calls')),
      'call',
    );
    await pumpEventQueue();

    final run = s.imports.downloading.single;
    expect(run.relPath, 'calls/call.opus');
    expect(s.imports.jobOf(run, 0), job);
    expect(s.jobFor(JobKind.linkImport, 'calls/call.opus'), job);
    expect(s.folderBusy(Directory(p.join(root.path, 'calls'))), isTrue);

    answer.complete(http.Response('', 500));
    await pumpEventQueue();
    expect(job.state, JobState.failed);
    expect(s.imports.downloading, [run]);
    expect(run.failedAt, 0);
  });

  test('a video download lands in its folder', () async {
    final s = await session(Completer<http.Response>().future);
    final calls = Directory(p.join(root.path, 'calls'));
    final job = s.linkImports.start(
      const VideoLink('https://example.com/v', (
        title: 'Clip',
        description: null,
        duration: null,
        ext: 'mp4',
        site: null,
        formats: [],
        saved: null,
      )),
      calls,
      'Clip',
    );
    await pumpEventQueue();

    expect(job.state, JobState.done);
    expect(File(p.join(calls.path, 'Clip.mp4')).existsSync(), isTrue);
    expect(s.imports.all, isEmpty);
  });

  test('a link still being read is named once its title is known', () async {
    final s = await session(Completer<http.Response>().future);
    final downloader = s.downloader as FakeVideoDownloader
      ..hold = Completer<void>();
    final read = LinkRead(downloader, 'https://www.example.com/v');
    final notes = <String>[];
    final keeper = _Keeper();
    JobKeeper(keeper, isOnScreen: () => false).attach(s);
    final job = s.linkImports.start(
      ReadingLink(read),
      root,
      'example.com',
      named: false,
    );
    final run = s.imports.downloading.single;
    s.imports.addListener(() => notes.add(run.name));
    expect(run.name, 'example.com');

    downloader.hold!.complete();
    await pumpEventQueue();
    expect(job.state, JobState.done);
    expect(notes, contains('Clip'));
    expect(run.relPath, 'Clip.mp4');
    expect(keeper.titles, contains('Downloading: Clip'));
    expect(keeper.announced, ('Clip, 0:00', 'recording:Clip.mp4'));
  });

  test('newNameProblem refuses a name in use or being imported', () async {
    final answer = Completer<http.Response>();
    final s = await session(answer.future);
    final calls = Directory(p.join(root.path, 'calls'))..createSync();
    File(p.join(calls.path, 'old.mp3')).writeAsStringSync('x');

    expect(s.linkImports.newNameProblem(calls, 'new'), isNull);
    expect(s.linkImports.newNameProblem(calls, '.new'), isNotNull);
    expect(
      s.linkImports.newNameProblem(calls, 'old'),
      'A recording with that name already exists here',
    );

    s.linkImports.start(craig, calls, 'new');
    await pumpEventQueue();
    const taken = 'A recording with that name is already being imported here';
    expect(s.linkImports.newNameProblem(calls, ' new '), taken);
    expect(s.linkImports.newNameProblem(root, 'new'), isNull);

    expect(s.linkImports.freeName(calls, 'fresh'), 'fresh');
    expect(s.linkImports.freeName(calls, 'old'), 'old (2)');
    expect(s.linkImports.freeName(calls, 'new'), 'new (2)');
    File(p.join(calls.path, 'old (2).mp4')).writeAsStringSync('x');
    expect(s.linkImports.freeName(calls, 'old'), 'old (3)');
    expect(s.linkImports.freeName(calls, '.new'), '.new');

    answer.complete(http.Response('', 500));
    await pumpEventQueue();
    expect(s.linkImports.newNameProblem(calls, 'new'), taken);

    s.imports.stop(s.imports.downloading.single);
    expect(s.linkImports.newNameProblem(calls, 'new'), isNull);
  });
}
