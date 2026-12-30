import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../languages/languages.dart';
import '../session.dart';
import '../ui/notice.dart';
import '../ui/sheet.dart';

/// Plays the open recording with its voice-over in [lang], or its own sound
/// when null, with a message when that fails.
Future<void> _play(Session session, String? lang) async {
  try {
    await session.audio.play(lang);
  } on Exception catch (e) {
    showFailure('Could not play the voice-over', detail: '$e');
  }
}

/// The name of the sound [lang] stands for: a voice-over, or the recording's
/// own when null.
String audioName(LanguageList languages, String? lang) =>
    lang == null ? 'Original' : '${languages.resolve(lang).name} voice-over';

/// The icon of the sound [lang] stands for.
IconData audioIcon(String? lang) =>
    lang == null ? Symbols.graphic_eq : Symbols.text_to_speech;

/// Lets the user choose what the open recording plays: its own sound or a
/// voice-over.
Future<void> showAudioSheet(BuildContext context, Session session) =>
    showSheet<void>(
      context,
      builder: (context) => ListenableBuilder(
        listenable: Listenable.merge([session, session.settings]),
        builder: (context, _) {
          final chosen = session.audio.chosen;
          void choose(String? lang) {
            Navigator.pop(context);
            unawaited(_play(session, lang));
          }

          return SheetBody(
            title: 'Audio',
            trailing: chosen == null
                ? null
                : SheetSwitch(
                    label: 'Original underneath',
                    value: session.settings.originalUnderneath,
                    onChanged: (value) async {
                      await session.settings.setOriginalUnderneath(value);
                      await _play(session, chosen);
                    },
                  ),
            children: [
              SheetOption(
                leading: Icon(audioIcon(null)),
                title: audioName(session.languages, null),
                selected: chosen == null,
                onTap: () => choose(null),
              ),
              for (final lang in session.languages.sorted(
                session.recording?.voiceOvers ?? const [],
              ))
                SheetOption(
                  leading: Icon(audioIcon(lang)),
                  title: audioName(session.languages, lang),
                  selected: chosen == lang,
                  trailing: chosen == lang && session.audio.preparing
                      ? _PreparingRing(session)
                      : null,
                  onTap: () => choose(lang),
                ),
            ],
          );
        },
      ),
    );

/// How far the chosen voice-over of [session] is while it is prepared.
class _PreparingRing extends StatelessWidget {
  const _PreparingRing(this.session);

  final Session session;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 20,
    child: ValueListenableBuilder(
      valueListenable: session.audio.progress,
      builder: (context, done, _) => CircularProgressIndicator(
        value: done == null || done <= 0 ? null : done,
        strokeWidth: 2,
      ),
    ),
  );
}

/// Opens the audio choices of the open recording, and is a ring while the
/// chosen one is prepared. Nothing when it has no voice-over.
class AudioButton extends StatelessWidget {
  const AudioButton({
    super.key,
    required this.session,
    this.onOpen,
    this.onClose,
  });

  final Session session;

  /// Called when the sheet opens and closes.
  final VoidCallback? onOpen;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      if (session.recording?.voiceOvers.isEmpty ?? true) {
        return const SizedBox.shrink();
      }
      return IconButton(
        tooltip: 'Audio',
        onPressed: !session.playable
            ? null
            : () async {
                onOpen?.call();
                await showAudioSheet(context, session);
                onClose?.call();
              },
        icon: session.audio.preparing
            ? _PreparingRing(session)
            : Icon(
                Symbols.headphones,
                fill: session.audio.lang == null ? 0 : 1,
                color: session.audio.lang == null
                    ? null
                    : Theme.of(context).colorScheme.primary,
              ),
      );
    },
  );
}
