import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoth/playback/fullscreen_video.dart';
import 'package:thoth/subtitles/srt.dart';
import 'package:thoth/subtitles/subtitle_painter.dart';
import 'package:thoth/subtitles/subtitle_tracks.dart';

import 'languages_fixture.dart';

void main() {
  test('the menu offers the transcript and every translation', () {
    expect(
      subtitleChoices(hasTranscript: false, translations: const []),
      isEmpty,
    );
    expect(subtitleChoices(hasTranscript: true, translations: const []), [
      (SubtitleMode.off, null),
      (SubtitleMode.transcript, null),
    ]);
    expect(
      subtitleChoices(hasTranscript: true, translations: const ['en', 'ja']),
      [
        (SubtitleMode.off, null),
        (SubtitleMode.transcript, null),
        (SubtitleMode.translation, 'en'),
        (SubtitleMode.translation, 'ja'),
      ],
    );
  });

  test('the first available subtitles are chosen, or off', () {
    SubtitleMode first(
      List<SubtitleMode> preferred,
      bool transcript,
      bool translated,
    ) => firstSubtitles(
      preferred,
      hasTranscript: transcript,
      hasTranslation: translated,
    );
    const summary = [SubtitleMode.translation, SubtitleMode.transcript];
    expect(first(const [.transcript], true, true), SubtitleMode.transcript);
    expect(first(const [.transcript], false, true), SubtitleMode.off);
    expect(first(const [.translation], true, false), SubtitleMode.off);
    expect(first(summary, true, true), SubtitleMode.translation);
    expect(first(summary, true, false), SubtitleMode.transcript);
    expect(first(summary, false, false), SubtitleMode.off);
  });

  test('subtitle lines drop speaker labels and empty lines', () {
    final cue = Cue(0, 4, const [
      CueItem('1', 'first speaker'),
      CueItem('2', '  second speaker '),
      CueItem(null, ' '),
    ]);
    expect(subtitleLines(cue), ['– first speaker', '– second speaker']);
  });

  test('lines from more than one speaker start with a dash', () {
    final mixed = Cue(0, 4, const [
      CueItem('1', 'first'),
      CueItem('2', 'second'),
    ]);
    expect(subtitleLines(mixed), ['– first', '– second']);
    final one = Cue(0, 4, const [CueItem('1', 'a'), CueItem('1', 'b')]);
    expect(subtitleLines(one), ['a', 'b']);
  });

  test('speaker overrides decide which lines start with a dash', () {
    List<String> lines(Cue cue, Map<String, String> overrides) => subtitleLines(
      subtitleCuesShown([cue], speakerOverrides: overrides).single,
    );
    final mixed = Cue(0, 4, const [
      CueItem('1', 'first'),
      CueItem('2', 'second'),
    ]);
    expect(lines(mixed, {'0:1': '1'}), ['first', 'second']);
    final one = Cue(0, 4, const [CueItem('1', 'a'), CueItem('1', 'b')]);
    expect(lines(one, {'0:1': '3'}), ['– a', '– b']);
  });

  testWidgets('wrapped lines are evened out', (tester) async {
    const style = TextStyle(fontSize: 10);
    const span = TextSpan(text: 'aaaa bbbb cccc dddd eeee f', style: style);
    double width(double max) => balancedWidth(
      span,
      max,
      textScaler: TextScaler.noScaling,
      textDirection: .ltr,
    );
    expect(width(1000), 1000);
    final even = width(220);
    expect(even, lessThan(220));
    final painter = TextPainter(text: span, textDirection: .ltr)
      ..layout(maxWidth: even);
    final lines = painter.computeLineMetrics();
    expect(lines, hasLength(2));
    expect((lines[0].width - lines[1].width).abs(), lessThan(60));
    painter.dispose();
  });

  test('subtitle lines take readings where they match', () {
    final cue = Cue(0, 4, const [CueItem('1', '東京に行く'), CueItem('1', '今日は雨')]);
    final readings = Cue(0, 4, const [
      CueItem('1', ' ｜東京《とうきょう》に行く'),
      CueItem('2', '昨日《きのう》は雨'),
    ]);
    List<String> lines(Cue marked) =>
        subtitleLines(subtitleCuesShown([cue], readings: [marked]).single);
    expect(lines(readings), ['｜東京《とうきょう》に行く', '今日は雨']);
    expect(lines(Cue(0, 4, const [CueItem('1', 'x')])), ['東京に行く', '今日は雨']);
  });

  testWidgets('the subtitle layer leaves the screen its full size', (
    tester,
  ) async {
    const fill = Key('fill');
    Future<void> show(List<Cue> cues, double seconds) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              const Positioned.fill(
                child: ColoredBox(key: fill, color: Colors.black),
              ),
              SubtitleLayer(
                cues: cues,
                seconds: ValueNotifier(seconds),
                language: shipped('en'),
                splitAt: 80,
                raised: false,
              ),
            ],
          ),
        ),
      ),
    );

    await show(const [], 0);
    expect(tester.getSize(find.byKey(fill)), const Size(800, 600));

    await show([
      Cue(0, 4, const [CueItem('1', 'a line')]),
    ], 1);
    expect(tester.getSize(find.byKey(fill)), const Size(800, 600));
    expect(find.text('a line'), findsOneWidget);
  });

  testWidgets('swiped subtitles slide in as the old ones slide out', (
    tester,
  ) async {
    Future<void> show(String text, SubtitleChoice choice, int step) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  SubtitleLayer(
                    cues: [
                      Cue(0, 4, [CueItem('1', text)]),
                    ],
                    seconds: ValueNotifier(1),
                    language: shipped('en'),
                    splitAt: 80,
                    raised: false,
                    choice: choice,
                    step: step,
                  ),
                ],
              ),
            ),
          ),
        );
    double middle(String text) => tester.getCenter(find.text(text)).dx;

    await show('first', (SubtitleMode.transcript, null), 0);
    await tester.pumpAndSettle();
    expect(middle('first'), 400);

    await show('second', (SubtitleMode.translation, 'en'), 1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(middle('first'), lessThan(400));
    expect(middle('second'), greaterThan(400));
    await tester.pumpAndSettle();
    expect(find.text('first'), findsNothing);
    expect(middle('second'), 400);

    await show('first', (SubtitleMode.transcript, null), -1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(middle('second'), greaterThan(400));
    expect(middle('first'), lessThan(400));
    await tester.pumpAndSettle();
    expect(find.text('second'), findsNothing);
  });

  testWidgets('the frame grows the video from the panel to fill the screen', (
    tester,
  ) async {
    const video = Key('video');
    const from = Rect.fromLTWH(0, 100, 400, 225);
    Future<Rect> at(double t, {double drop = 0}) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: .ltr,
          child: FullscreenFrame(
            t: t,
            from: from,
            drop: drop,
            aspectRatio: 16 / 9,
            video: const SizedBox(key: video),
          ),
        ),
      );
      return tester.getRect(find.byKey(video));
    }

    expect(await at(0), from);
    expect(await at(1), const Rect.fromLTWH(0, 75, 800, 450));
    expect(
      await at(0.5),
      Rect.lerp(from, const Rect.fromLTWH(0, 75, 800, 450), 0.5),
    );
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    expect(await at(1), const Rect.fromLTWH(-60, 32.5, 520, 292.5));
    tester.view.reset();
    final dropped = await at(1, drop: 120);
    expect(dropped.center.dy, 300 + 120);
    expect(dropped.width, lessThan(800));
  });

  test('a swipe moves through the subtitles, past off, to each end', () {
    const transcript = (SubtitleMode.transcript, null);
    const english = (SubtitleMode.translation, 'en');
    const korean = (SubtitleMode.translation, 'ko');
    final choices = subtitleChoices(
      hasTranscript: true,
      translations: ['en', 'ko'],
    );
    expect(swipedSubtitles(choices, transcript, 1), english);
    expect(swipedSubtitles(choices, english, 1), korean);
    expect(swipedSubtitles(choices, korean, 1), korean);
    expect(swipedSubtitles(choices, english, -1), transcript);
    expect(swipedSubtitles(choices, transcript, -1), transcript);
    for (final step in [1, -1]) {
      expect(
        swipedSubtitles(choices, (SubtitleMode.off, null), step),
        transcript,
      );
    }
    expect(swipedSubtitles(const [], transcript, 1), isNull);
  });
}
