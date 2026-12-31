import 'package:flutter/foundation.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/text_generator.dart';
import '../jobs/job.dart';
import '../library/library.dart';
import '../session.dart';
import '../ui/confirm_dialog.dart';
import '../ui/notice.dart';
import '../ui/offer_bar.dart';
import '../ui/sheet.dart';
import 'find_text_job.dart';
import 'frame_screen.dart';
import 'ignored_areas_screen.dart';
import 'on_screen_text_icon.dart';
import 'screen_text.dart';
import 'screen_text_editor.dart';

/// The running job that finds text in [recording], or null.
FindTextJob? runningFindText(Session session, Recording recording) =>
    switch (session.jobFor(JobKind.screenText, recording.relPath)) {
      final FindTextJob job when job.state == JobState.running => job,
      _ => null,
    };

const _replaced =
    'Text you added stays. Other edits and translations are replaced when it '
    'finishes.';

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
      hasReadings: hasReadings(session.library, recording.file),
      hasLasting: !listEquals(session.textsWithoutLasting, session.screenTexts),
    ),
  );
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case .find:
      findOnScreenText(session, recording, onSettings: onSettings);
    case .findMissing:
      if (found) {
        final confirmed = await confirmAction(
          context,
          title: 'Find missing text?',
          body:
              '${ignored > 0 ? 'Only text outside the ignored areas' : 'Only text'} '
              "that hasn't been read yet is sent to the AI model. $_replaced",
          action: 'Find',
        );
        if (!confirmed || !context.mounted) return;
      }
      findOnScreenText(session, recording, onSettings: onSettings);
    case .rerun:
      final confirmed = await confirmAction(
        context,
        title: 'Rerun on-screen text?',
        body: [
          ignored > 0
              ? 'All text outside the ignored areas is read again.'
              : 'All text is read again.',
          if (found) _replaced,
        ].join(' '),
        action: 'Rerun',
      );
      if (!confirmed || !context.mounted) return;
      findOnScreenText(
        session,
        recording,
        fromScratch: true,
        onSettings: onSettings,
      );
    case .addFromFrame:
      final navigator = Navigator.of(context);
      if (session.player.playing) await session.player.pause();
      final chosen = await chooseFrameArea(navigator, session, recording, at);
      if (chosen == null || !context.mounted) return;
      findOnScreenText(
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

/// Finds the text shown in [recording], or only what shows at second [at], in
/// all of the picture or in [area] of it, and says how it ended when there is
/// nothing new to see. With [fromScratch], what
/// earlier runs read is read again. With a [navigator], text that is not found
/// can be typed.
void findOnScreenText(
  Session session,
  Recording recording, {
  double? at,
  ScreenBox? area,
  bool fromScratch = false,
  NavigatorState? navigator,
  required VoidCallback onSettings,
}) {
  final problem = session.startFindText(
    recording,
    at: at,
    area: area,
    fromScratch: fromScratch,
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
      session.jobFor(JobKind.screenText, recording.relPath)! as FindTextJob;
  void ended() {
    if (job.state == JobState.running) return;
    job.removeListener(ended);
    if (job.state == JobState.failed) {
      showFailure('Finding on-screen text failed', detail: job.error);
    } else if (job.state == JobState.done && job.found.isEmpty) {
      showNotice(
        at == null
            ? 'No on-screen text found'
            : 'No new text found in this ${area == null ? 'frame' : 'box'}',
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
  find,
  findMissing,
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
    required this.hasReadings,
    required this.hasLasting,
  });

  /// Whether there is on-screen text already.
  final bool found;

  /// How many ignored areas there are.
  final int ignored;

  /// Whether what the model read is saved.
  final bool hasReadings;

  /// Whether some of it shows for much of the video.
  final bool hasLasting;

  @override
  Widget build(BuildContext context) {
    void choose(_Choice choice) => Navigator.pop(context, choice);
    return SheetBody(
      title: 'On-screen text',
      header: found
          ? null
          : const Text(
              'Finds text shown in the video and adds it to the transcript.',
            ),
      children: [
        if (!found && !hasReadings) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: FilledButton(
              onPressed: () => choose(.find),
              child: const Text('Find text'),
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
        if (hasReadings)
          SheetOption(
            leading: const OnScreenTextIcon(),
            title: 'Find missing text',
            onTap: () => choose(.findMissing),
          ),
        if (found || hasReadings)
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

/// The choice to find on-screen text after transcribing.
class FindTextSwitch extends StatelessWidget {
  const FindTextSwitch({
    super.key,
    required this.session,
    required this.value,
    required this.onChanged,
  });

  final Session session;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final problem = TextGenerator.forScreenText(session.settings).$2;
    return SwitchListTile(
      value: value && problem == null,
      onChanged: problem == null ? onChanged : null,
      secondary: const OnScreenTextIcon(),
      title: const Text('On-screen text'),
      subtitle: problem == null ? null : Text(problem),
      contentPadding: EdgeInsets.zero,
    );
  }
}

/// How far [job] is, with a button to cancel it.
class OnScreenTextBar extends StatelessWidget {
  const OnScreenTextBar(this.job, {super.key});

  final FindTextJob job;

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
