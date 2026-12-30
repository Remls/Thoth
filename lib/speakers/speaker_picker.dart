import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../recording/transcript_view.dart';
import '../session.dart';
import '../ui/sheet.dart';
import 'speakers.dart';

/// A speaker's colored circle, with their name's first letter or their
/// number.
class SpeakerAvatar extends StatelessWidget {
  const SpeakerAvatar({
    super.key,
    required this.session,
    required this.speaker,
    this.radius = 18,
  });

  final Session session;
  final String speaker;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final color = speakerColor(speaker);
    final name = session.speakerNames[speaker]?.trim();
    final mark = name == null || name.isEmpty
        ? speaker
        : name.characters.first.toUpperCase();
    return CircleAvatar(
      radius: radius,
      backgroundColor: color,
      child: Text(
        mark,
        style: TextStyle(
          color: color.computeLuminance() > 0.5 ? Colors.black : Colors.white,
          fontSize: radius * 0.9,
          fontWeight: .w600,
        ),
      ),
    );
  }
}

/// One sheet row per speaker of the open recording, leaving out [exclude],
/// with [current] ticked, and a row for a new speaker when [allowNew] is set.
List<Widget> speakerOptions(
  Session session, {
  String? current,
  String? exclude,
  bool allowNew = false,
  required ValueChanged<String> onPick,
}) {
  final counts = speakerLineCounts(session.cues, session.speakerOverrides);
  final speakers = counts.keys.where((s) => s != exclude).toList();
  return [
    for (final s in speakers)
      SheetOption(
        leading: SpeakerAvatar(session: session, speaker: s),
        title: speakerLabel(session.speakerNames, s),
        subtitle: '${counts[s]} ${counts[s] == 1 ? 'line' : 'lines'}',
        selected: s == current,
        onTap: () => onPick(s),
      ),
    if (allowNew) ...[
      const SheetDivider(),
      SheetOption(
        leading: const Icon(Symbols.add),
        title: 'New speaker',
        onTap: () => onPick(nextSpeakerId([...counts.keys, ?exclude])),
      ),
    ],
  ];
}

/// Lets the user choose one of the recording's speakers, or a new one when
/// [allowNew] is set. Resolves to the speaker id, or null when cancelled.
Future<String?> pickSpeaker(
  BuildContext context,
  Session session, {
  required String title,
  String? exclude,
  bool allowNew = false,
}) {
  return showSheet<String>(
    context,
    builder: (context) => SheetBody(
      title: title,
      children: speakerOptions(
        session,
        exclude: exclude,
        allowNew: allowNew,
        onPick: (s) => Navigator.pop(context, s),
      ),
    ),
  );
}
