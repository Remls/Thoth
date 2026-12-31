import 'package:flutter/foundation.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../jobs/job.dart';
import '../library/library.dart';
import '../session.dart';
import '../ui/confirm_dialog.dart';
import '../ui/notice.dart';
import '../ui/offer_bar.dart';
import '../ui/sheet.dart';
import 'choose_text_screen.dart';
import 'detected_texts.dart';
import 'frame_screen.dart';
import 'ignored_areas_screen.dart';
import 'on_screen_text_icon.dart';
import 'read_text_job.dart';
import 'screen_text.dart';
import 'screen_text_editor.dart';

/// The running job that detects or reads text in [recording], or null.
Job? runningTextJob(Session session, Recording recording) {
  for (final kind in [JobKind.screenText, JobKind.readText]) {
    final job = session.jobFor(kind, recording.relPath);
    if (job?.state == JobState.running) return job;
  }
  return null;
}

/// What can be done with the text shown in the open video.
Future<void> showOnScreenTextSheet(
  BuildContext context,
  Session session, {
  required VoidCallback onSettings,
}) async {
  final recording = session.recording!;
  final at = session.position.inMilliseconds / 1000;
  final found = session.screenTexts.isNotEmpty;
  final ignored = session.ignoredAreas.length;
  final choice = await showSheet<_Choice>(
    context,
    builder: (_) => _OnScreenTextSheet(
      found: found,
      ignored: ignored,
      detected: hasDetected(session.library, recording.file),
      hasLasting: !listEquals(session.textsWithoutLasting, session.screenTexts),
    ),
  );
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case .detect:
      detectOnScreenText(session, recording);
    case .choose:
      await chooseText(context, session, recording, onSettings: onSettings);
    case .rerun:
      final confirmed = await confirmAction(
        context,
        title: 'Rerun on-screen text?',
        body: [
          ignored > 0
              ? 'Text outside the ignored areas is detected again.'
              : 'Text is detected again.',
          if (found)
            'Text you added stays. The rest is replaced when you read what '
                'was detected.',
        ].join(' '),
        action: 'Rerun',
      );
      if (confirmed) detectOnScreenText(session, recording);
    case .addFromFrame:
      final navigator = Navigator.of(context);
      if (session.player.playing) await session.player.pause();
      final chosen = await chooseFrameArea(navigator, session, recording, at);
      if (chosen == null || !context.mounted) return;
      readOnScreenText(
        session,
        recording,
        at: at,
        area: chosen.area,
        navigator: navigator,
        onSettings: onSettings,
      );
    case .ignoredAreas:
      await showIgnoredAreas(context, session, at: at);
    case .removeLasting:
      final confirmed = await confirmAction(
        context,
        title: 'Remove text that stays on screen?',
        body:
            'Text shown for much of the video, such as a banner, is removed '
            'with its translations. This cannot be undone.',
        action: 'Remove',
        destructive: true,
      );
      if (!confirmed) return;
      if (blockedByJob(session.recordingBusy(recording.relPath))) return;
      session.removeLastingTexts();
    case .deleteAll:
      final confirmed = await confirmAction(
        context,
        title: 'Delete all on-screen text?',
        body: 'This cannot be undone.',
        action: 'Delete',
        destructive: true,
      );
      if (!confirmed) return;
      if (blockedByJob(session.recordingBusy(recording.relPath))) return;
      session.deleteOutput(JobKind.screenText);
  }
}

/// Detects the text shown in [recording].
void detectOnScreenText(Session session, Recording recording) {
  final problem = session.startDetectText(recording);
  if (problem != null) return showNotice(problem);
  final job = session.jobFor(JobKind.screenText, recording.relPath)!;
  void ended() {
    if (job.state == JobState.running) return;
    job.removeListener(ended);
    if (job.state == JobState.failed) {
      showFailure('Detecting on-screen text failed', detail: job.error);
    }
  }

  job.addListener(ended);
}

/// Lets the user choose which of the texts detected in [recording] to read,
/// and reads them.
Future<void> chooseText(
  BuildContext context,
  Session session,
  Recording recording, {
  required VoidCallback onSettings,
}) async {
  final texts = DetectedTexts.load(session.library, recording.file);
  if (texts == null) {
    return showNotice('The detected text is gone. Detect it again.');
  }
  if (texts.texts.isEmpty) return showNotice('No on-screen text detected');
  final chosen = await showTextChoice(context, session, recording, texts);
  if (chosen == null) return;
  readOnScreenText(session, recording, chosen: chosen, onSettings: onSettings);
}

/// Reads the detected texts of [recording] in [chosen], or what shows at second
/// [at], in all of the picture or in [area] of it, and says how it ended when
/// there is nothing new to see. With a [navigator], text that is not found can
/// be typed.
void readOnScreenText(
  Session session,
  Recording recording, {
  Set<String> chosen = const {},
  double? at,
  ScreenBox? area,
  NavigatorState? navigator,
  required VoidCallback onSettings,
}) {
  final problem = session.startReadText(
    recording,
    chosen: chosen,
    at: at,
    area: area,
  );
  if (problem != null) {
    showNotice(
      problem,
      action: problem == Session.busyMessage
          ? null
          : (label: 'Settings', onPressed: onSettings),
    );
    return;
  }
  final job =
      session.jobFor(JobKind.readText, recording.relPath)! as ReadTextJob;
  void ended() {
    if (job.state == JobState.running) return;
    job.removeListener(ended);
    if (job.state == JobState.failed) {
      showFailure('Reading on-screen text failed', detail: job.error);
    } else if (job.state == JobState.done && job.found.isEmpty) {
      showNotice(
        at == null
            ? 'No new text in what you chose'
            : 'No new text detected in this ${area == null ? 'frame' : 'box'}',
        action: at == null || navigator == null
            ? null
            : (
                label: 'Type it',
                onPressed: () {
                  if (!navigator.mounted) return;
                  if (session.recording?.relPath != recording.relPath) return;
                  editScreenText(navigator.context, session, at: at);
                },
              ),
      );
    }
  }

  job.addListener(ended);
}

enum _Choice {
  detect,
  choose,
  rerun,
  addFromFrame,
  ignoredAreas,
  removeLasting,
  deleteAll,
}

class _OnScreenTextSheet extends StatelessWidget {
  const _OnScreenTextSheet({
    required this.found,
    required this.ignored,
    required this.detected,
    required this.hasLasting,
  });

  /// Whether there is on-screen text already.
  final bool found;

  /// How many ignored areas there are.
  final int ignored;

  /// Whether there is detected text to choose from.
  final bool detected;

  /// Whether some of it shows for much of the video.
  final bool hasLasting;

  @override
  Widget build(BuildContext context) {
    void choose(_Choice choice) => Navigator.pop(context, choice);
    return SheetBody(
      title: 'On-screen text',
      header: found || detected
          ? null
          : const Text('Detects text shown in the video.'),
      children: [
        if (!found && !detected) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: FilledButton(
              onPressed: () => choose(.detect),
              child: const Text('Auto-detect'),
            ),
          ),
          const SizedBox(height: 6),
          const SheetDivider(),
        ],
        SheetOption(
          leading: const Icon(Symbols.add),
          title: 'Add from this frame',
          onTap: () => choose(.addFromFrame),
        ),
        if (detected)
          SheetOption(
            leading: const OnScreenTextIcon(),
            title: 'Choose text to read',
            onTap: () => choose(.choose),
          ),
        if (found || detected)
          SheetOption(
            leading: const Icon(Symbols.refresh),
            title: 'Rerun',
            onTap: () => choose(.rerun),
          ),
        SheetOption(
          leading: const Icon(Symbols.hide_image),
          title: 'Ignored areas',
          subtitle: switch (ignored) {
            0 => null,
            1 => '1 area',
            _ => '$ignored areas',
          },
          onTap: () => choose(.ignoredAreas),
        ),
        if (found) ...[
          if (hasLasting)
            SheetOption(
              leading: const Icon(Symbols.layers_clear),
              title: 'Remove text that stays on screen',
              destructive: true,
              onTap: () => choose(.removeLasting),
            ),
          SheetOption(
            leading: const Icon(Symbols.delete),
            title: 'Delete all',
            destructive: true,
            onTap: () => choose(.deleteAll),
          ),
        ],
      ],
    );
  }
}

/// The choice to detect on-screen text along with transcribing.
class DetectTextSwitch extends StatelessWidget {
  const DetectTextSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => SwitchListTile(
    value: value,
    onChanged: onChanged,
    secondary: const OnScreenTextIcon(),
    title: const Text('On-screen text'),
    contentPadding: EdgeInsets.zero,
  );
}

/// How far [job] is, with a button to cancel it.
class OnScreenTextBar extends StatelessWidget {
  const OnScreenTextBar(this.job, {super.key});

  final Job job;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: job,
    builder: (context, _) => OfferBar(
      icon: const OnScreenTextIcon(),
      busy: true,
      progress: job.progress,
      text: job.status,
      actions: [TextButton(onPressed: job.cancel, child: const Text('Cancel'))],
    ),
  );
}
