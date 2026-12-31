import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../editing/trim.dart';
import '../languages/languages.dart';
import '../library/notes.dart';
import '../session.dart';
import '../ui/confirm_dialog.dart';
import '../ui/notice.dart';
import 'screen_text.dart';
import 'text_scan.dart';

/// How long typed text shows at first, in seconds.
const _typedLength = 4.0;

/// Edits [existing], or new text from second [at] of the open video. Playback
/// pauses until it closes.
Future<void> editScreenText(
  BuildContext context,
  Session session, {
  double at = 0,
  ScreenText? existing,
}) async {
  final recording = session.recording!;
  if (blockedByJob(session.recordingBusy(recording.relPath))) return;
  final player = session.player;
  final wasPlaying = player.playing;
  if (wasPlaying) await player.pause();
  if (!context.mounted) return;
  final edit = await showDialog<_Edit>(
    context: context,
    builder: (_) => _EditorDialog(
      existing: existing,
      start: existing?.start ?? at,
      end: existing?.end ?? at + _typedLength,
      picture: existing == null
          ? null
          : _pictureOf(session, recording.file, existing),
    ),
  );
  if (edit != null && session.recording?.relPath == recording.relPath) {
    if (blockedByJob(session.recordingBusy(recording.relPath))) return;
    if (edit.text case final text?) {
      session.saveScreenText(text);
    } else if (existing != null) {
      session.deleteScreenText(existing);
    }
  }
  if (wasPlaying) player.play();
}

/// Edits the translation of the on-screen [text] into the language shown.
/// Playback pauses until it closes.
Future<void> editTextTranslation(
  BuildContext context,
  Session session,
  ScreenText text,
) async {
  final recording = session.recording!;
  final lang = session.translationLang;
  final original = session.screenTexts.firstWhere((t) => t.id == text.id);
  if (blockedByJob(session.recordingBusy(recording.relPath))) return;
  final player = session.player;
  final wasPlaying = player.playing;
  if (wasPlaying) await player.pause();
  if (!context.mounted) return;
  final translation = await showDialog<String>(
    context: context,
    builder: (_) => _TranslationDialog(
      original: original.text,
      translation: text.text,
      picture: _pictureOf(session, recording.file, original),
    ),
  );
  if (translation != null &&
      session.recording?.relPath == recording.relPath &&
      session.translationLang == lang &&
      !blockedByJob(session.recordingBusy(recording.relPath))) {
    session.saveTextTranslation(original, translation);
  }
  if (wasPlaying) player.play();
}

/// [text] as the video shows it, or null when its place is not known.
Future<Uint8List?>? _pictureOf(Session session, File video, ScreenText text) =>
    switch (text) {
      ScreenText(:final box?, :final start, :final end) => pictureIn(
        session.media.fresh(),
        video,
        box,
        (start + end) / 2,
      ),
      _ => null,
    };

/// What the dialog was closed with. No [text] deletes it.
typedef _Edit = ({ScreenText? text});

class _EditorDialog extends StatefulWidget {
  const _EditorDialog({
    required this.existing,
    required this.start,
    required this.end,
    required this.picture,
  });

  final ScreenText? existing;
  final double start;
  final double end;

  /// The text as the video shows it.
  final Future<Uint8List?>? picture;

  @override
  State<_EditorDialog> createState() => _EditorDialogState();
}

String _time(double seconds) => formatTimeExact((seconds * 1000).round());

class _EditorDialogState extends State<_EditorDialog> {
  late final _text = TextEditingController(text: widget.existing?.text);
  late final _start = TextEditingController(text: _time(widget.start));
  late final _end = TextEditingController(text: _time(widget.end));

  @override
  void dispose() {
    _text.dispose();
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  /// What is wrong with the time in [field], or null.
  String? _errorIn(TextEditingController field) =>
      field.text.isEmpty ? 'Enter a time' : timeError(field.text);

  String? get _startError => _errorIn(_start);

  String? get _endError =>
      _errorIn(_end) ??
      (_startError == null && msFromTime(_end.text) <= msFromTime(_start.text)
          ? 'Ends too early'
          : null);

  void _save() {
    final existing = widget.existing;
    final text = _text.text.trim();
    Navigator.pop(context, (
      text: ScreenText(
        id: existing?.id ?? newNoteId(),
        start: msFromTime(_start.text) / 1000,
        end: msFromTime(_end.text) / 1000,
        text: text,
        box: existing?.box,
        translations: existing != null && existing.text == text
            ? existing.translations
            : const {},
        added: existing?.added ?? true,
      ),
    ));
  }

  Future<void> _delete() async {
    final delete = await confirmAction(
      context,
      title: 'Delete this on-screen text?',
      body: 'This cannot be undone.',
      action: 'Delete',
      destructive: true,
    );
    if (delete && mounted) Navigator.pop(context, (text: null));
  }

  Widget _timeField(
    String label,
    TextEditingController controller,
    String? error,
  ) => Expanded(
    child: TextField(
      controller: controller,
      onChanged: (_) => setState(() {}),
      keyboardType: TextInputType.number,
      inputFormatters: [TimeDigitsFormatter()],
      style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
      decoration: InputDecoration(
        labelText: label,
        errorText: error,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final existing = widget.existing;
    final startError = _startError, endError = _endError;
    return AlertDialog(
      title: Text(
        existing == null ? 'Add on-screen text' : 'Edit on-screen text',
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: .min,
            crossAxisAlignment: .stretch,
            children: [
              if (widget.picture case final picture?) _Picture(picture),
              const SizedBox(height: 8),
              TextField(
                controller: _text,
                autofocus: existing == null,
                minLines: 1,
                maxLines: 6,
                textDirection: lineIsRtl(_text.text, rtl: false) ? .rtl : .ltr,
                decoration: const InputDecoration(
                  labelText: 'Text',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: .start,
                spacing: 12,
                children: [
                  _timeField('From', _start, startError),
                  _timeField('To', _end, endError),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (existing != null)
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: _delete,
            child: const Text('Delete'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed:
              _text.text.trim().isEmpty ||
                  startError != null ||
                  endError != null
              ? null
              : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _TranslationDialog extends StatefulWidget {
  const _TranslationDialog({
    required this.original,
    required this.translation,
    required this.picture,
  });

  final String original;
  final String translation;

  /// The text as the video shows it.
  final Future<Uint8List?>? picture;

  @override
  State<_TranslationDialog> createState() => _TranslationDialogState();
}

class _TranslationDialogState extends State<_TranslationDialog> {
  late final _text = TextEditingController(text: widget.translation);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = _text.text.trim();
    return AlertDialog(
      title: const Text('Edit translation'),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: .min,
            crossAxisAlignment: .stretch,
            children: [
              if (widget.picture case final picture?) _Picture(picture),
              Text(
                widget.original,
                textDirection: lineIsRtl(widget.original, rtl: false)
                    ? .rtl
                    : .ltr,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _text,
                minLines: 1,
                maxLines: 6,
                textDirection: lineIsRtl(_text.text, rtl: false) ? .rtl : .ltr,
                decoration: const InputDecoration(
                  labelText: 'Translation',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: text.isEmpty ? null : () => Navigator.pop(context, text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// The [picture] once it is read, or nothing when that fails.
class _Picture extends StatelessWidget {
  const _Picture(this.picture);

  final Future<Uint8List?> picture;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: picture,
    builder: (context, read) => AnimatedSize(
      duration: const Duration(milliseconds: 200),
      alignment: .topCenter,
      child: switch (read.data) {
        final bytes? => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 140),
              child: Image.memory(bytes),
            ),
          ),
        ),
        null => const SizedBox(width: double.infinity),
      },
    ),
  );
}
