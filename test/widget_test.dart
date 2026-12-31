import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoth/ai/summary_times.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/library_list.dart';
import 'package:thoth/library/library_screen.dart';
import 'package:thoth/library/mini_player.dart';
import 'package:thoth/library/notes.dart';
import 'package:thoth/recording/transcript_view.dart';
import 'package:thoth/subtitles/srt.dart';
import 'package:thoth/ui/markdown_view.dart';

import 'languages_fixture.dart';

Recording _recording(
  String relPath, {
  bool hasTranscript = false,
  int size = 0,
  DateTime? importedAt,
  String? importedFrom,
  bool hasDescription = false,
}) {
  return Recording(
    file: File('/library/$relPath'),
    relPath: relPath,
    lang: 'en',
    hasTranscript: hasTranscript,
    translations: const [],
    summaries: const [],
    size: size,
    importedAt: importedAt ?? DateTime.utc(2025),
    importedFrom: importedFrom,
    hasDescription: hasDescription,
  );
}

class _StubJob extends Job {
  @override
  Future<void> perform() async {}
}

void main() {
  testWidgets('a row with a running job shows it in place of its length', (
    tester,
  ) async {
    final job = _StubJob()..setStatus('Uploading', progress: 0.4);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryList(
            sections: [
              LibrarySection('a', [
                _recording('a/talk.mp3'),
                _recording('a/other.mp3'),
              ]),
            ],
            selected: null,
            expanded: const {'a'},
            durationOf: (_) => 75,
            isBusy: (r) => r.name == 'talk',
            onSelect: (_) {},
            onFolderAction: (_, _) {},
            onRecordingAction: (_, _) {},
            workOn: (r) => r.name != 'talk'
                ? null
                : (
                    status: () => 'Transcribing, ${job.progress}',
                    failed: false,
                    job: job,
                  ),
          ),
        ),
      ),
    );

    expect(find.text('Transcribing, 0.4'), findsOneWidget);
    expect(find.text('1:15   0 B'), findsOneWidget);
    job.setStatus('Uploading', progress: 0.7);
    await tester.pump();
    expect(find.text('Transcribing, 0.7'), findsOneWidget);
    expect(find.byTooltip('Steps'), findsNothing);
  });

  testWidgets('a row with a running step shows the step\'s progress', (
    tester,
  ) async {
    final job = _StubJob();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryList(
            sections: [
              LibrarySection('a', [_recording('a/talk.mp3')]),
            ],
            selected: null,
            expanded: const {'a'},
            durationOf: (_) => null,
            isBusy: (_) => true,
            onSelect: (_) {},
            onFolderAction: (_, _) {},
            onRecordingAction: (_, _) {},
            stepsOf: (_) => (
              status: () => switch (job.progress) {
                final progress? => 'Step 2 of 4 (${(progress * 100).floor()}%)',
                null => 'Step 2 of 4',
              },
              failed: false,
              job: job,
            ),
          ),
        ),
      ),
    );
    CircularProgressIndicator ring() => tester.widget(
      find.descendant(
        of: find.byTooltip('Steps'),
        matching: find.byType(CircularProgressIndicator),
      ),
    );

    expect(find.text('Step 2 of 4'), findsOneWidget);
    expect(ring().value, isNull);

    job.setStatus('Uploading', progress: 0);
    await tester.pump();
    expect(find.text('Step 2 of 4 (0%)'), findsOneWidget);
    expect(ring().value, isNull);

    job.setStatus('Uploading', progress: 0.4);
    await tester.pump();
    expect(find.text('Step 2 of 4 (40%)'), findsOneWidget);
    expect(ring().value, 0.4);
  });

  testWidgets('a busy folder shows a spinner in place of its icon', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryList(
            sections: [
              LibrarySection('quiet', [
                _recording('quiet/alpha.mp3'),
              ], folder: Directory('/library/quiet')),
              LibrarySection('calls', [
                _recording('calls/beta.mp3'),
              ], folder: Directory('/library/calls')),
              LibrarySection('Other', [_recording('gamma.mp3')]),
            ],
            selected: null,
            expanded: const {},
            durationOf: (_) => null,
            isBusy: (r) => !r.relPath.startsWith('quiet/'),
            onSelect: (_) {},
            onFolderAction: (_, _) {},
            onRecordingAction: (_, _) {},
          ),
        ),
      ),
    );

    final icon = tester.getCenter(find.byIcon(Symbols.folder));
    expect(find.byIcon(Symbols.inbox), findsNothing);
    final spinners = find.byType(CircularProgressIndicator);
    expect(spinners, findsNWidgets(2));
    for (final spinner in spinners.evaluate()) {
      final box = spinner.renderObject! as RenderBox;
      final center = box.localToGlobal(box.size.center(Offset.zero));
      expect(center.dx, icon.dx);
    }
    final rows = [
      for (final name in ['calls', 'Other']) tester.getCenter(find.text(name)),
    ];
    expect(tester.getCenter(spinners.first).dy, closeTo(rows[0].dy, 1));
    expect(tester.getCenter(spinners.last).dy, closeTo(rows[1].dy, 1));
  });

  testWidgets('selecting starts from the menu and taps tick recordings', (
    tester,
  ) async {
    Set<String>? ticked;
    final opened = <Recording>[];
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: LibraryList(
              sections: [
                LibrarySection('calls', [
                  _recording('calls/alpha.mp3'),
                  _recording('calls/beta.mp3'),
                ], folder: Directory('/library/calls')),
              ],
              selected: null,
              expanded: {'calls'},
              durationOf: (_) => null,
              isBusy: (_) => false,
              onSelect: opened.add,
              onFolderAction: (_, _) {},
              onRecordingAction: (_, _) {},
              ticked: ticked,
              onTick: (r) => setState(() {
                final paths = ticked ??= {};
                if (!paths.remove(r.relPath)) paths.add(r.relPath);
              }),
            ),
          ),
        ),
      ),
    );

    expect(find.byTooltip('Folder actions'), findsOneWidget);
    await tester.longPress(find.text('alpha'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Select multiple'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select multiple'));
    await tester.pumpAndSettle();
    expect(ticked, {'calls/alpha.mp3'});
    expect(find.text('1 of 2 selected'), findsOneWidget);
    expect(find.byTooltip('Folder actions'), findsNothing);

    await tester.tap(find.text('beta'));
    await tester.pump();
    expect(find.text('2 of 2 selected'), findsOneWidget);
    await tester.longPress(find.text('alpha'));
    await tester.pumpAndSettle();
    expect(ticked, {'calls/beta.mp3'});
    expect(find.text('Select multiple'), findsNothing);
    expect(opened, isEmpty);
  });

  testWidgets('the library opens the open recording folder and reports taps', (
    tester,
  ) async {
    Recording? tapped;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryList(
            sections: [
              LibrarySection('first', [_recording('first/alpha.mp3')]),
              LibrarySection('second', [
                _recording('second/beta.mp3', hasTranscript: true),
                _recording('second/gamma.mp4'),
              ]),
            ],
            selected: 'second/beta.mp3',
            expanded: {},
            durationOf: (_) => 75,
            isBusy: (r) => r.relPath == 'second/gamma.mp4',
            onSelect: (r) => tapped = r,
            onFolderAction: (_, _) {},
            onRecordingAction: (_, _) {},
          ),
        ),
      ),
    );

    expect(find.text('first'), findsOneWidget);
    expect(find.text('alpha'), findsNothing);
    expect(find.text('beta'), findsOneWidget);
    expect(find.text('1:15   0 B'), findsNWidgets(2));
    expect(find.byType(CircularProgressIndicator), findsNWidgets(2));

    await tester.tap(find.text('gamma'));
    expect(tapped?.relPath, 'second/gamma.mp4');
  });

  testWidgets('an empty library offers to import files or a link', (
    tester,
  ) async {
    var imported = false;
    var craig = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EmptyLibrary(
            onImport: () => imported = true,
            onImportLink: () => craig = true,
          ),
        ),
      ),
    );
    expect(find.text('No recordings yet'), findsOneWidget);
    await tester.tap(find.text('Import files'));
    expect(imported, isTrue);
    await tester.tap(find.text('Import a link'));
    expect(craig, isTrue);
  });

  testWidgets('the mini player names the recording and opens it on tap', (
    tester,
  ) async {
    var opened = false;
    var played = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: MiniPlayer(
            recording: _recording('talks/intro.mp3'),
            playing: Stream.value(false),
            progress: Stream.value(0.25),
            onPlay: () => played = true,
            onPause: () {},
            onOpen: () => opened = true,
          ),
        ),
      ),
    );
    expect(find.text('intro'), findsOneWidget);
    expect(find.text('talks'), findsOneWidget);
    await tester.pump();
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, 0.25);
    await tester.tap(find.byTooltip('Play'));
    expect(played, isTrue);
    await tester.tap(find.text('intro'));
    expect(opened, isTrue);
  });

  testWidgets('transcript applies names and overrides, and seeks on tap', (
    tester,
  ) async {
    double? soughtTo;
    (int, int)? pressed;
    final active = ValueNotifier<int>(-1);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranscriptView(
            cues: [
              Cue(1, 4, const [CueItem('1', 'first line')]),
              Cue(65, 70, const [
                CueItem('1', 'second line'),
                CueItem(null, 'third line'),
              ]),
            ],
            notes: const [],
            onNoteTap: (_) {},
            noteImage: (_) => null,
            onPictureTap: (_) {},
            language: shipped('en'),
            speakerNames: const {'2': 'Named'},
            speakerOverrides: const {'1:0': '2'},
            activeIndex: active,
            onSeek: (s) => soughtTo = s,
            onLineLongPress: (cue, item) => pressed = (cue, item),
          ),
        ),
      ),
    );

    expect(find.text('Sp 1'), findsOneWidget);
    expect(find.text('Named'), findsOneWidget);
    expect(find.text('0:01'), findsOneWidget);
    expect(find.text('1:05'), findsOneWidget);
    expect(find.text('Jump to current'), findsNothing);

    await tester.tap(find.text('second line'));
    expect(soughtTo, 65);

    await tester.longPress(find.text('third line'));
    expect(pressed, (1, 1));

    active.value = 1;
    await tester.pumpAndSettle();
    expect(find.text('Jump to current'), findsNothing);
  });

  testWidgets('selecting outlines runs and taps only select', (tester) async {
    final active = ValueNotifier<int>(1);
    double? soughtTo;
    (int, int)? tapped;
    Widget view(Set<(int, int)>? selected) => MaterialApp(
      home: Scaffold(
        body: TranscriptView(
          cues: [
            Cue(1, 4, const [CueItem('1', 'first line')]),
            Cue(65, 70, const [
              CueItem('1', 'second line'),
              CueItem(null, 'third line'),
            ]),
          ],
          notes: const [],
          onNoteTap: (_) {},
          noteImage: (_) => null,
          onPictureTap: (_) {},
          language: shipped('en'),
          speakerNames: const {},
          speakerOverrides: const {},
          activeIndex: active,
          onSeek: (s) => soughtTo = s,
          onLineLongPress: (_, _) {},
          selected: selected,
          onLineTap: (c, i) => tapped = (c, i),
        ),
      ),
    );
    final scheme = ThemeData().colorScheme;
    bool filled() =>
        tester
            .widgetList<Material>(find.byType(Material))
            .any((m) => m.color == scheme.secondaryContainer) ||
        tester
            .widgetList<DecoratedBox>(find.byType(DecoratedBox))
            .any(
              (b) =>
                  (b.decoration as BoxDecoration?)?.color ==
                  scheme.secondaryContainer,
            );
    int outlines() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .where((p) => '${p.foregroundPainter.runtimeType}' == '_RunOutline')
        .length;

    await tester.pumpWidget(view(null));
    expect(filled(), isTrue);
    expect(outlines(), 0);

    await tester.pumpWidget(view({(0, 0), (1, 0)}));
    expect(filled(), isTrue);
    expect(outlines(), 2);

    await tester.tap(find.text('third line'));
    expect(tapped, (1, 1));
    expect(soughtTo, isNull);
  });

  testWidgets('a line with no right-to-left letters reads left to right', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranscriptView(
            cues: [
              Cue(0, 5, const [CueItem('1', 'ދިވެހި line')]),
              Cue(5, 9, const [CueItem('2', 'English only.')]),
            ],
            notes: const [],
            onNoteTap: (_) {},
            noteImage: (_) => null,
            onPictureTap: (_) {},
            language: shipped('dv'),
            speakerNames: const {},
            speakerOverrides: const {},
            activeIndex: ValueNotifier<int>(-1),
            onSeek: (_) {},
            onLineLongPress: (_, _) {},
          ),
        ),
      ),
    );

    Text line(String text) => tester.widget<Text>(find.text(text));
    expect(line('ދިވެހި line').textDirection, TextDirection.rtl);
    expect(line('English only.').textDirection, TextDirection.ltr);
    expect(line('English only.').textAlign, TextAlign.right);
  });

  testWidgets('while selecting, taps report lines instead of seeking', (
    tester,
  ) async {
    final tapped = <(int, int)>[];
    double? soughtTo;
    Future<void> show(Set<(int, int)>? selected) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranscriptView(
            cues: [
              Cue(0, 4, const [CueItem('1', 'first'), CueItem('2', 'second')]),
            ],
            notes: const [],
            onNoteTap: (_) {},
            noteImage: (_) => null,
            onPictureTap: (_) {},
            language: shipped('en'),
            speakerNames: const {},
            speakerOverrides: const {},
            activeIndex: ValueNotifier<int>(-1),
            onSeek: (s) => soughtTo = s,
            onLineLongPress: (_, _) {},
            selected: selected,
            onLineTap: (cue, item) => tapped.add((cue, item)),
          ),
        ),
      ),
    );

    await show({(0, 1)});
    await tester.tap(find.text('first'));
    expect(tapped, [(0, 0)]);
    expect(soughtTo, isNull);

    await show(null);
    await tester.tap(find.text('first'));
    expect(soughtTo, 0);
  });

  testWidgets('notes sit between the lines and open on tap', (tester) async {
    Note? tapped;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranscriptView(
            cues: [
              Cue(0, 5, const [CueItem('1', 'first')]),
              Cue(5, 9, const [CueItem('1', 'second')]),
            ],
            notes: const [Note(id: 'n', time: 3, text: 'what they mean')],
            onNoteTap: (n) => tapped = n,
            noteImage: (_) => null,
            onPictureTap: (_) {},
            language: shipped('dv'),
            speakerNames: const {},
            speakerOverrides: const {},
            activeIndex: ValueNotifier<int>(-1),
            onSeek: (_) {},
            onLineLongPress: (_, _) {},
          ),
        ),
      ),
    );

    expect(find.text('Note at 0:03'), findsOneWidget);
    final first = tester.getTopLeft(find.text('first')).dy;
    final note = tester.getTopLeft(find.text('what they mean')).dy;
    final second = tester.getTopLeft(find.text('second')).dy;
    expect(first < note && note < second, isTrue);

    await tester.tap(find.text('what they mean'));
    expect(tapped?.id, 'n');
  });

  testWidgets('jump button shows only for an off-screen line, pointing at it', (
    tester,
  ) async {
    final active = ValueNotifier<int>(-1);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranscriptView(
            cues: [
              for (var i = 0; i < 60; i++)
                Cue(i * 2.0, i * 2.0 + 2, [CueItem('1', 'line $i')]),
            ],
            notes: const [],
            onNoteTap: (_) {},
            noteImage: (_) => null,
            onPictureTap: (_) {},
            language: shipped('en'),
            speakerNames: const {},
            speakerOverrides: const {},
            activeIndex: active,
            onSeek: (_) {},
            onLineLongPress: (_, _) {},
          ),
        ),
      ),
    );
    final list = find.byType(TranscriptView);

    active.value = 1;
    await tester.pumpAndSettle();
    await tester.drag(list, const Offset(0, -40));
    await tester.pumpAndSettle();
    expect(find.text('line 1'), findsOneWidget);
    expect(find.text('Jump to current'), findsNothing);

    await tester.drag(list, const Offset(0, -1500));
    await tester.pumpAndSettle();
    expect(find.text('line 1'), findsNothing);
    expect(find.text('Jump to current'), findsOneWidget);
    expect(find.byIcon(Symbols.arrow_upward), findsOneWidget);

    active.value = 58;
    await tester.pumpAndSettle();
    expect(find.text('Jump to current'), findsOneWidget);
    expect(find.byIcon(Symbols.arrow_downward), findsOneWidget);

    await tester.tap(find.text('Jump to current'));
    await tester.pumpAndSettle();
    expect(find.text('line 58'), findsOneWidget);
    expect(find.text('Jump to current'), findsNothing);
  });

  testWidgets('markdown renders headings, bullets and inline styles', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MarkdownView(
            '## Overview\n\nFirst line\nsecond line.\n\n'
            '- a **bold** point\n- snake_case_name stays\n',
          ),
        ),
      ),
    );

    expect(find.text('Overview'), findsOneWidget);
    expect(find.text('First line second line.'), findsOneWidget);
    expect(find.text('a bold point'), findsOneWidget);
    expect(find.text('snake_case_name stays'), findsOneWidget);
    expect(find.text('•'), findsNWidgets(2));

    final spans = markdownSpans('a **b** and *c* with `d`');
    expect(spans.map((s) => s.toPlainText()), [
      'a ',
      'b',
      ' and ',
      'c',
      ' with ',
      'd',
    ]);
    expect((spans[1] as TextSpan).style?.fontWeight, FontWeight.w700);
    expect((spans[3] as TextSpan).style?.fontStyle, FontStyle.italic);
  });

  testWidgets('markdown times play from there', (tester) async {
    final played = <double>[];
    Future<void> show(String markdown, {PlayFrom? onTime, double? end}) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MarkdownView(markdown, onTime: onTime, end: end),
            ),
          ),
        );

    await show(
      '- one [0:05].\n- **two [1:02:05]**\n- three [0:07, 0:09]\n'
      '- four [2:00:00]\n- five [0:75] [1:05](x) [a]',
      onTime: played.add,
      end: 7200,
    );
    for (final time in ['0:05', '1:02:05', '0:07', '0:09']) {
      await tester.tap(find.text(time));
    }
    expect(played, [5, 3725, 7, 9]);
    expect(find.text('four [2:00:00]'), findsOneWidget);
    expect(find.text('five [0:75] [1:05](x) [a]'), findsOneWidget);

    await show('- one [0:05].');
    expect(find.text('one [0:05].'), findsOneWidget);
  });

  testWidgets('markdown times grow with the text size', (tester) async {
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final heights = <double>[];
    for (final scale in [1.0, 2.0]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MarkdownView('[0:05]', onTime: (_) {})),
        ),
      );
      await tester.pumpAndSettle();
      heights.add(tester.getRect(find.text('0:05')).height);
    }
    expect(heights.last, closeTo(heights.first * 2, 1));
  });

  test('withoutTimes leaves the rest of a summary', () {
    expect(
      withoutTimes('- one [0:05].\n- two [0:07, 1:02:05] [0:09]\n- [a] 0:05'),
      '- one.\n- two\n- [a] 0:05',
    );
  });

  group('markdown lists', () {
    Future<void> show(
      WidgetTester tester,
      String markdown, {
      TextDirection direction = TextDirection.ltr,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Directionality(
            textDirection: direction,
            child: MarkdownView(markdown),
          ),
        ),
      ),
    );

    double left(WidgetTester tester, String text) =>
        tester.getTopLeft(find.text(text)).dx;

    for (final (name, step) in [
      ('two spaces', '  '),
      ('four spaces', '    '),
      ('tabs', '\t'),
    ]) {
      testWidgets('nest by $name', (tester) async {
        await show(
          tester,
          '- one\n$step- two\n$step$step- three\n$step- four\n- five',
        );
        expect(left(tester, 'two'), left(tester, 'one') + 20);
        expect(left(tester, 'three'), left(tester, 'two') + 20);
        expect(left(tester, 'four'), left(tester, 'two'));
        expect(left(tester, 'five'), left(tester, 'one'));
        expect(find.text('•'), findsNWidgets(2));
        expect(find.text('◦'), findsNWidgets(2));
        expect(find.text('▪'), findsOneWidget);
      });
    }

    testWidgets('are numbered, also around nested bullets', (tester) async {
      await show(
        tester,
        '1. one\n   - inside\n\n1. two\n3. three\n\nIn 1999\n12. not a list',
      );
      expect(find.text('1.'), findsOneWidget);
      expect(find.text('2.'), findsOneWidget);
      expect(find.text('3.'), findsOneWidget);
      expect(left(tester, 'inside'), greaterThan(left(tester, 'one')));
      expect(find.text('In 1999 12. not a list'), findsOneWidget);
    });

    testWidgets('keep indented lines with their item', (tester) async {
      await show(
        tester,
        '- one\n  goes on\n\n  More on one.\n  - two\n\nAfter\n\n    - new',
      );
      expect(find.text('one goes on'), findsOneWidget);
      expect(left(tester, 'More on one.'), left(tester, 'one goes on'));
      expect(left(tester, 'two'), left(tester, 'one goes on') + 20);
      expect(left(tester, 'After'), 16);
      expect(left(tester, 'new'), left(tester, 'one goes on'));
    });

    testWidgets('nest from the right in right-to-left text', (tester) async {
      await show(tester, '- one\n  - two', direction: TextDirection.rtl);
      expect(
        tester.getTopRight(find.text('two')).dx,
        tester.getTopRight(find.text('one')).dx - 20,
      );
    });
  });

  test('sortSections orders by name, size or duration either way', () {
    final sections = [
      LibrarySection('a', [
        _recording('a/x.mp3', size: 10),
        _recording('a/y.mp3', size: 30),
        _recording('a/z.mp3', size: 20),
      ]),
    ];
    final durations = {'a/x.mp3': 5.0, 'a/z.mp3': 9.0};
    List<String> order(LibrarySort sort, {required bool ascending}) => [
      for (final r in sortSections(
        sections,
        sort,
        ascending: ascending,
        durationOf: (r) => durations[r.relPath],
      ).single.recordings)
        r.relPath,
    ];
    expect(sections.single.size, 60);
    expect(order(LibrarySort.name, ascending: false), [
      'a/z.mp3',
      'a/y.mp3',
      'a/x.mp3',
    ]);
    expect(order(LibrarySort.size, ascending: false), [
      'a/y.mp3',
      'a/z.mp3',
      'a/x.mp3',
    ]);
    expect(order(LibrarySort.size, ascending: true), [
      'a/x.mp3',
      'a/z.mp3',
      'a/y.mp3',
    ]);
    expect(order(LibrarySort.duration, ascending: false), [
      'a/z.mp3',
      'a/x.mp3',
      'a/y.mp3',
    ]);
    expect(order(LibrarySort.duration, ascending: true), [
      'a/x.mp3',
      'a/z.mp3',
      'a/y.mp3',
    ]);
  });

  test('Open link and Description show only when there is one', () {
    List<RecordingAction> actions(Recording r) => [
      for (final group in recordingActionsFor(r))
        for (final (action, _, _) in group) action,
    ];
    expect(
      actions(_recording('a.mp3')),
      isNot(
        anyOf(
          contains(RecordingAction.openLink),
          contains(RecordingAction.description),
        ),
      ),
    );
    expect(
      actions(
        _recording(
          'a.mp3',
          importedFrom: 'https://example.com/v',
          hasDescription: true,
        ),
      ),
      RecordingAction.values,
    );
  });

  test('sortSections orders by date imported, ties A to Z by name', () {
    final sections = [
      LibrarySection('a', [
        _recording('a/b.mp3', importedAt: DateTime.utc(2025, 2)),
        _recording('a/C.mp3', importedAt: DateTime.utc(2025, 1)),
        _recording('a/a.mp3', importedAt: DateTime.utc(2025, 2)),
      ]),
    ];
    List<String> order(LibrarySort sort, {required bool ascending}) => [
      for (final r in sortSections(
        sections,
        sort,
        ascending: ascending,
        durationOf: (_) => null,
      ).single.recordings)
        r.relPath,
    ];
    expect(order(LibrarySort.imported, ascending: false), [
      'a/a.mp3',
      'a/b.mp3',
      'a/C.mp3',
    ]);
    expect(order(LibrarySort.imported, ascending: true), [
      'a/C.mp3',
      'a/a.mp3',
      'a/b.mp3',
    ]);
    expect(order(LibrarySort.name, ascending: true), [
      'a/a.mp3',
      'a/b.mp3',
      'a/C.mp3',
    ]);
    expect(order(LibrarySort.duration, ascending: false), [
      'a/a.mp3',
      'a/b.mp3',
      'a/C.mp3',
    ]);
  });

  testWidgets('a library row shows its length and size under its name', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryList(
            sections: [
              LibrarySection('a', [_recording('a/talk.mp3', size: 5033165)]),
            ],
            selected: null,
            expanded: {'a'},
            durationOf: (_) => 724,
            isBusy: (_) => false,
            onSelect: (_) {},
            onFolderAction: (_, _) {},
            onRecordingAction: (_, _) {},
            folderTotal: (s) => '4.8 MB',
          ),
        ),
      ),
    );
    expect(find.text('talk'), findsOneWidget);
    expect(find.text('12:04   4.8 MB'), findsOneWidget);
    expect(find.text('1, 4.8 MB'), findsOneWidget);
  });
}
