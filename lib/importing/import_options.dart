import 'dart:io';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../ai/text_generator.dart';
import '../export/video_part.dart';
import '../languages/language_picker.dart';
import '../languages/languages.dart';
import '../library/library_actions.dart';
import '../on_screen_text/on_screen_text_icon.dart';
import '../recording/context_field.dart';
import '../session.dart';
import '../settings/settings_group.dart';
import '../transcription/transcriber_choice.dart';
import '../ui/sheet.dart';
import 'import_plan.dart';
import 'import_presets.dart';
import 'quality_sheet.dart';
import 'video_downloader.dart';
import 'video_quality.dart';

class ImportOptions extends StatefulWidget {
  const ImportOptions({
    super.key,
    required this.session,
    required this.choices,
    this.asksQuality = true,
    this.details,
    this.part,
    this.partRow,
  });

  final Session session;

  final ValueNotifier<ImportPreset> choices;

  final bool asksQuality;

  final ValueNotifier<VideoInfo?>? details;

  /// Null for all of the video.
  final VideoPart? part;

  /// A row shown between the quality and the folder.
  final Widget? partRow;

  @override
  State<ImportOptions> createState() => _ImportOptionsState();
}

class _ImportOptionsState extends State<ImportOptions> {
  String? get _transcription =>
      _session.transcriberFor(_settled.lang, _plan.transcribeWith).$2;
  late final String? _text = TextGenerator.fromSettings(_session.settings).$2;
  late final String? _screenText = TextGenerator.forScreenText(
    _session.settings,
  ).$2;

  Session get _session => widget.session;
  LanguageList get _languages => _session.languages;
  ImportPreset get _choices => widget.choices.value;
  ImportPlan get _plan => _choices.plan;

  /// [_plan] as it would run now.
  ImportPlan get _settled => _session.settledPlan(_plan);

  void _set(ImportPlan plan) =>
      widget.choices.value = _choices.copyWith(plan: plan);

  Future<void> _pickFolder() async {
    final choice = await pickFolder(
      context,
      _session.library,
      title: 'Folder',
      action: 'Choose',
      initial: switch (_choices.folder) {
        null => null,
        final name => Directory(p.join(_session.library.root.path, name)),
      },
      create: false,
    );
    if (choice == null || !mounted) return;
    widget.choices.value = _choices.withFolder(switch (choice.folder) {
      null => null,
      final folder => p.basename(folder.path),
    });
  }

  Future<void> _setTranslate(bool on) async {
    if (!on) return _set(_plan.copyWith(translate: false));
    final turnedOn = _plan.copyWith(translate: true);
    if (_session.settledPlan(turnedOn).translations.isNotEmpty) {
      return _set(turnedOn);
    }
    final picked = await _pickLanguages(
      _translationChoices,
      const [],
      followed: _followedTranslation,
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    _set(turnedOn.copyWith(translateInto: picked));
  }

  void _setScreenText(bool on) => _set(_plan.copyWith(screenText: on));

  void _setVoiceOver(bool on) {
    if (!on) return _set(_plan.copyWith(voiceOver: false));
    final turnedOn = _plan.copyWith(voiceOver: true);
    _set(
      _session.settledPlan(turnedOn).voiceOvers.isNotEmpty
          ? turnedOn
          : turnedOn.copyWith(voiceOverIn: [settingsLang]),
    );
  }

  void _setSummarize(bool on) {
    if (!on) return _set(_plan.copyWith(summarize: false));
    final turnedOn = _plan.copyWith(summarize: true);
    _set(
      _session.settledPlan(turnedOn).summaries.isNotEmpty
          ? turnedOn
          : turnedOn.copyWith(summarizeIn: [settingsLang]),
    );
  }

  /// The language [settingsLang] stands for in a translation.
  String get _followedTranslation => _session
      .settledPlan(_plan.copyWith(translateInto: [settingsLang]))
      .translateInto
      .single;

  /// The language [settingsLang] stands for in a voice-over.
  String get _followedVoiceOver => _session
      .settledPlan(_plan.copyWith(voiceOverIn: [settingsLang]))
      .voiceOverIn
      .single;

  /// The language [settingsLang] stands for in a summary.
  String get _followedSummary => _session
      .settledPlan(_plan.copyWith(summarizeIn: [settingsLang]))
      .summarizeIn
      .single;

  String get _spokenName => _plan.lang == settingsLang
      ? '${_langName(_settled.lang)} (default)'
      : _langName(_settled.lang);

  String get _translationNames => _names(
    _settled.translations,
    _plan.translateInto.contains(settingsLang) ? _followedTranslation : null,
  );

  String get _voiceOverNames => _names(
    _settled.voiceOvers,
    _plan.voiceOverIn.contains(settingsLang) ? _followedVoiceOver : null,
  );

  String get _summaryNames => _names(
    _settled.summaries,
    _plan.summarizeIn.contains(settingsLang) ? _followedSummary : null,
  );

  String _langName(String code) => _languages.resolve(code).name;

  /// Asks for languages from [choices], starting with [chosen]. [followed] is
  /// the default language, offered first as [settingsLang]. [fixed] stays
  /// chosen. Resolves to null when cancelled.
  Future<List<String>?> _pickLanguages(
    List<String> choices,
    List<String> chosen, {
    required String followed,
    Set<String> fixed = const {},
  }) {
    var picked = [...chosen];
    return showSheet<List<String>>(
      context,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => SheetBody(
          title: 'Language',
          children: [
            for (final code in [settingsLang, ...choices])
              SheetOption(
                title: code == settingsLang ? 'Use default' : _langName(code),
                subtitle: code == settingsLang ? _langName(followed) : null,
                selected: fixed.contains(code) || picked.contains(code),
                onTap: fixed.contains(code)
                    ? null
                    : () => setSheet(
                        () => picked = picked.contains(code)
                            ? [
                                for (final c in picked)
                                  if (c != code) c,
                              ]
                            : [...picked, code],
                      ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
              child: FilledButton(
                onPressed: () => Navigator.pop(context, picked),
                child: const Text('Done'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Every listed language but that of the transcript.
  List<String> get _translationChoices => [
    for (final l in sortedLanguages(_languages.all))
      if (!_settled.transcribe || l.code != _settled.lang) l.code,
  ];

  Future<void> _pickTranslations() async {
    final picked = await _pickLanguages(
      _translationChoices,
      _plan.translateInto,
      followed: _followedTranslation,
      fixed: {if (_settled.englishFirst) englishLang},
    );
    if (picked == null || !mounted) return;
    _set(_plan.copyWith(translateInto: picked));
  }

  Future<void> _pickVoiceOvers() async {
    final picked = await _pickLanguages(
      _settled.translations,
      _plan.voiceOverIn,
      followed: _followedVoiceOver,
    );
    if (picked == null || !mounted) return;
    _set(_plan.copyWith(voiceOverIn: picked));
  }

  Future<void> _pickSummaries() async {
    final picked = await _pickLanguages(
      _settled.transcribe ? _settled.summaryChoices : _translationChoices,
      _plan.summarizeIn,
      followed: _followedSummary,
    );
    if (picked == null || !mounted) return;
    _set(_plan.copyWith(summarizeIn: picked));
  }

  Future<void> _pickSpokenLanguage() async {
    final code = await pickLanguage(
      context,
      _languages,
      _session.languageLookup,
      current: _plan.lang,
      followed: _langName(_session.transcribeLang),
    );
    if (code == null || !mounted) return;
    _set(_plan.copyWith(lang: code));
  }

  /// Resolves to null when cancelled.
  Future<String?> _editNote(String title, String hint, String text) {
    var typed = text;
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: double.maxFinite,
          child: ContextField(
            initialText: text,
            label: title,
            hint: hint,
            onChanged: (value) => typed = value,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, typed.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickQuality() async {
    final unread = widget.details == null
        ? ValueNotifier<VideoInfo?>(null)
        : null;
    await pickQuality(
      context,
      quality: _choices.quality,
      followed: _session.settings.downloadQuality,
      info: widget.details ?? unread!,
      part: widget.part,
      onChanged: (quality) =>
          widget.choices.value = _choices.withQuality(quality),
    );
    unread?.dispose();
  }

  /// Shows the options [build] makes for the step called [title].
  Future<void> _editStep(
    String title,
    List<Widget> Function(VoidCallback Function(Future<void> Function())) build,
  ) => showSheet<void>(
    context,
    builder: (context) => StatefulBuilder(
      builder: (context, setSheet) => SheetBody(
        title: title,
        children: build(
          (change) => () async {
            await change();
            if (context.mounted) setSheet(() {});
          },
        ),
      ),
    ),
  );

  Future<void> _editTranscribe() => _editStep(
    'Transcribe',
    (after) => [
      SheetOption(
        leading: const Icon(Symbols.language),
        title: 'Language',
        subtitle: _spokenName,
        onTap: after(_pickSpokenLanguage),
      ),
      if (_session.localModels.modelFor(_settled.lang) != null)
        SheetOption(
          leading: const Icon(Symbols.graphic_eq),
          title: 'Transcribe with',
          subtitle: switch (_plan.transcribeWith) {
            null =>
              '${_session.settings.transcriptionProvider.label} (default)',
            final provider => provider.label,
          },
          onTap: after(() async {
            final picked = await pickTranscriber(
              context,
              current: _plan.transcribeWith,
              followed: _session.settings.transcriptionProvider,
            );
            if (picked == null || !mounted) return;
            _set(_plan.copyWith(transcribeWith: () => picked.provider));
          }),
        ),
      SheetOption(
        leading: const Icon(Symbols.sticky_note_2),
        title: 'Context',
        subtitle: _plan.context.isEmpty ? 'None' : _plan.context,
        onTap: after(() async {
          final text = await _editNote(
            'Context',
            'Names, topics or terms that come up',
            _plan.context,
          );
          if (text != null && mounted) _set(_plan.copyWith(context: text));
        }),
      ),
    ],
  );

  Future<void> _editTranslate() => _editStep(
    'Translate',
    (after) => [
      SheetOption(
        leading: const Icon(Symbols.language),
        title: 'Language',
        subtitle: _translationNames,
        onTap: after(_pickTranslations),
      ),
      SheetOption(
        leading: const Icon(Symbols.sticky_note_2),
        title: 'Instructions',
        subtitle: _plan.translateInstructions.isEmpty
            ? 'None'
            : _plan.translateInstructions,
        onTap: after(() async {
          final text = await _editNote(
            'Instructions',
            'Tone, names to keep, terms',
            _plan.translateInstructions,
          );
          if (text != null && mounted) {
            _set(_plan.copyWith(translateInstructions: text));
          }
        }),
      ),
    ],
  );

  Future<void> _editVoiceOver() => _editStep(
    'Voice-over',
    (after) => [
      SheetOption(
        leading: const Icon(Symbols.language),
        title: 'Language',
        subtitle: _voiceOverNames,
        onTap: after(_pickVoiceOvers),
      ),
    ],
  );

  Future<void> _editSummarize() => _editStep(
    'Summarize',
    (after) => [
      SheetOption(
        leading: const Icon(Symbols.language),
        title: 'Language',
        subtitle: _summaryNames,
        onTap: after(_pickSummaries),
      ),
      SheetOption(
        leading: const Icon(Symbols.sticky_note_2),
        title: 'Instructions',
        subtitle: _plan.summaryInstructions.isEmpty
            ? 'None'
            : _plan.summaryInstructions,
        onTap: after(() async {
          final text = await _editNote(
            'Instructions',
            'Length, focus, format',
            _plan.summaryInstructions,
          );
          if (text != null && mounted) {
            _set(_plan.copyWith(summaryInstructions: text));
          }
        }),
      ),
    ],
  );

  /// [codes] by name, with [followed] marked as the default.
  String _names(List<String> codes, String? followed) => codes.isEmpty
      ? 'None'
      : [
          for (final code in codes)
            code == followed ? '${_langName(code)} (default)' : _langName(code),
        ].join(', ');

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.choices,
    builder: (context, _, _) => _rows(),
  );

  Widget _rows() {
    final folder = _choices.folder;
    final newFolder =
        folder != null &&
        !Directory(p.join(_session.library.root.path, folder)).existsSync();
    final quality = _choices.quality ?? _session.settings.downloadQuality;
    final settled = _settled;
    final translateLock = lockedReason(settled, .translate, text: _text);
    final voiceOverLock = lockedReason(settled, .voiceOver, text: _text);
    final summarizeLock = lockedReason(settled, .summarize, text: _text);
    return Column(
      mainAxisSize: .min,
      children: [
        SettingsGroup([
          if (widget.asksQuality)
            OptionRow(
              icon: Symbols.high_quality,
              title: 'Quality',
              value:
                  '${qualityLabel(quality, widget.details?.value, widget.part)}'
                  '${_choices.quality == null ? ' (default)' : ''}',
              onTap: _pickQuality,
            ),
          ?widget.partRow,
          OptionRow(
            icon: newFolder ? Symbols.create_new_folder : Symbols.folder,
            title: 'Folder',
            value: newFolder
                ? '${_choices.folder} (new folder)'
                : _choices.folder ?? 'No folder',
            page: true,
            onTap: _pickFolder,
          ),
        ]),
        const SizedBox(height: 12),
        SettingsGroup([
          _StepRow(
            icon: const Icon(Symbols.subject),
            title: 'Transcribe',
            on: _plan.transcribe,
            languages:
                _session.localModelFor(_settled.lang, _plan.transcribeWith) ==
                    null
                ? _spokenName
                : '$_spokenName, local model',
            note: _plan.context,
            lockedReason: _transcription,
            onChanged: (on) => _set(_plan.copyWith(transcribe: on)),
            onEdit: _editTranscribe,
            onLockedTap: _editTranscribe,
          ),
          _StepRow(
            icon: const OnScreenTextIcon(),
            title: 'Auto-detect on-screen text',
            on: _plan.screenText,
            languages: 'Videos only',
            lockedReason: lockedReason(settled, .screenText, text: _screenText),
            onChanged: _setScreenText,
          ),
          _StepRow(
            icon: const Icon(Symbols.translate),
            title: 'Translate',
            on: _plan.translate,
            languages: _translationNames,
            note: _plan.translateInstructions,
            lockedReason: translateLock,
            onChanged: _setTranslate,
            onEdit: _editTranslate,
          ),
          _StepRow(
            icon: const Icon(Symbols.text_to_speech),
            title: 'Voice-over',
            on: _plan.voiceOver,
            languages: _voiceOverNames,
            lockedReason: voiceOverLock,
            onChanged: _setVoiceOver,
            onEdit: _editVoiceOver,
          ),
          _StepRow(
            icon: const Icon(Symbols.summarize),
            title: 'Summarize',
            on: _plan.summarize,
            languages: _summaryNames,
            note: _plan.summaryInstructions,
            lockedReason: summarizeLock,
            onChanged: _setSummarize,
            onEdit: _editSummarize,
          ),
        ]),
      ],
    );
  }
}

class OptionRow extends StatelessWidget {
  const OptionRow({
    super.key,
    required this.icon,
    required this.title,
    this.value,
    this.page = false,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? value;
  final bool page;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: value == null
        ? null
        : Text(value!, maxLines: 1, overflow: .ellipsis),
    trailing: page ? const Icon(Symbols.chevron_right) : null,
    onTap: onTap,
  );
}

/// A step with its switch. Tapping the row turns it on, or edits it when it is
/// on. Without [onEdit] it turns it off again.
class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.icon,
    required this.title,
    required this.on,
    required this.languages,
    this.note = '',
    required this.lockedReason,
    required this.onChanged,
    this.onEdit,
    this.onLockedTap,
  });

  final Widget icon;
  final String title;
  final bool on;
  final String languages;
  final String note;
  final String? lockedReason;
  final ValueChanged<bool> onChanged;
  final VoidCallback? onEdit;

  /// Null disables the row while there is a [lockedReason].
  final VoidCallback? onLockedTap;

  @override
  Widget build(BuildContext context) {
    final reason = lockedReason;
    final active = on && reason == null;
    final subtitle =
        reason ??
        (!on
            ? null
            : note.isEmpty
            ? languages
            : '$languages, with a note');
    return ListTile(
      enabled: reason == null || onLockedTap != null,
      leading: icon,
      title: Text(title),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle,
              maxLines: reason == null ? 1 : 3,
              overflow: .ellipsis,
            ),
      trailing: Row(
        mainAxisSize: .min,
        children: [
          if (active && onEdit != null)
            const SizedBox(height: 32, child: VerticalDivider(width: 24)),
          Semantics(
            label: title,
            child: Switch(
              value: active,
              onChanged: reason == null ? onChanged : null,
            ),
          ),
        ],
      ),
      onTap: reason != null
          ? onLockedTap
          : active
          ? onEdit ?? () => onChanged(false)
          : () => onChanged(true),
    );
  }
}
