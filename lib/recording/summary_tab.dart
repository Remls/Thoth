import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/prompts.dart';
import '../jobs/job.dart';
import '../languages/language_picker.dart';
import '../library/library.dart';
import '../session.dart';
import '../subtitles/ruby.dart';
import '../ui/markdown_view.dart';
import 'job_panel.dart';
import 'recording_view.dart';
import 'tab_strip.dart';

class SummaryTab extends StatelessWidget {
  const SummaryTab(this.view, this.recording, {super.key});

  final RecordingView view;
  final Recording recording;

  static const _tab = RecordingTab.summary;

  @override
  Widget build(BuildContext context) {
    final session = view.session;
    final job = view.jobOn(recording, _tab);
    final summary = session.summary;
    if (summary == null || job?.state == JobState.running) {
      return PanelWithMenu(view, recording, _tab, _panel(job));
    }
    return Column(
      children: [
        TabStrip(view, recording, _tab),
        Expanded(
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (n) => _onScroll(n.depth, n.metrics),
            child: NotificationListener<ScrollUpdateNotification>(
              onNotification: (n) => _onScroll(n.depth, n.metrics),
              child: Directionality(
                textDirection:
                    session.languages.resolve(session.summaryLang).rtl
                    ? .rtl
                    : .ltr,
                child: StreamBuilder<Duration?>(
                  stream: session.player.durationStream,
                  builder: (context, snapshot) {
                    final length = snapshot.data ?? session.player.duration;
                    return MarkdownView(
                      summary,
                      onTime: session.seekAndPlay,
                      end: length == null ? null : length.inMilliseconds / 1000,
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  bool _onScroll(int depth, ScrollMetrics metrics) {
    if (depth == 0) view.setScrolledUnder(_tab, metrics.pixels > 0);
    return false;
  }

  Widget _panel(Job? job) {
    final session = view.session;
    final target = session.languages.resolve(view.panelLang(recording, _tab));
    final ready = recording.hasText;
    return JobPanel(
      icon: Symbols.summarize,
      title: 'No summary yet',
      actionLabel: 'Summarize',
      job: job,
      outputRtl: target.rtl,
      showOutput: (output) => stripRuby(splitScreenTexts(output).$1),
      note: ready
          ? view.summaryNote(recording, target.code)
          : 'Transcribe this recording first',
      options: ready
          ? LanguageRow(
              label: 'Language',
              languages: session.languages,
              lookup: session.languageLookup,
              value: target.code,
              running: session.runningLangs(JobKind.summary, recording.relPath),
              onChanged: session.showSummary,
            )
          : null,
      onStart: ready ? () => view.startFromPanel(recording, _tab) : null,
    );
  }
}
