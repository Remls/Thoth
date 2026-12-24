import 'dart:async';
import 'dart:io';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'audio_sheet.dart';
import 'backup.dart';
import 'furigana_icon.dart';
import 'job_panel.dart';
import 'languages.dart';
import 'library.dart';
import 'media_tools.dart';
import 'notice.dart';
import 'session.dart';
import 'settings_group.dart';
import 'share_parts.dart';
import 'share_preview.dart';
import 'share_video.dart';
import 'sheet.dart';
import 'srt.dart';
import 'theme.dart';
import 'trim.dart';
import 'trim_picker.dart';
import 'unknown_languages.dart';
import 'video_export.dart';

const _zipMimeType = 'application/zip';

/// Sends [text] to another app through the system share sheet.
Future<void> shareText(String text, {String? subject}) {
  return SharePlus.instance.share(ShareParams(text: text, subject: subject));
}

/// An emptied folder in the cache for files on their way out.
Future<Directory> _shareOutDir() async {
  final dir = Directory(
    p.join((await getTemporaryDirectory()).path, 'share_out'),
  );
  if (dir.existsSync()) dir.deleteSync(recursive: true);
  return dir..createSync(recursive: true);
}

/// Builds a zip named [fileName] with [build] behind a progress dialog, then
/// sends it to another app.
Future<void> _shareZip(
  BuildContext context,
  String fileName,
  Future<void> Function(String zipPath, ByteProgress report) build,
) async {
  final zip = File(p.join((await _shareOutDir()).path, fileName));
  if (!context.mounted) return;
  try {
    await runWithProgressDialog(
      context,
      'Making $fileName',
      (report) => build(zip.path, bytesTo(report)),
    );
  } on Exception catch (e) {
    showFailure('Could not make the zip', detail: '$e');
    return;
  }
  await SharePlus.instance.share(
    ShareParams(files: [XFile(zip.path, mimeType: _zipMimeType)]),
  );
}

/// Lets the user pick a piece of [recording], its language and its format,
/// and sends it to another app through the system share sheet. A video
/// starts with [subtitles] when the recording has them. With [trim], it
/// opens on the recording, cut to that part.
Future<void> showShareSheet(
  BuildContext context,
  Session session,
  Recording recording, {
  SubtitleTrack? subtitles,
  TrimRange? trim,
}) async {
  final library = session.library;
  final picked = await showSheet<Object>(
    context,
    builder: (context) => _ShareSheet(
      session: session,
      recording: recording,
      subtitles: subtitles,
      trim: trim,
    ),
  );
  if (picked == null || !context.mounted) return;
  final ShareChoice choice;
  switch (picked) {
    case RecordingShareOptions(
          :final asVideo,
          :final subtitles,
          :final readings,
          :final splitAt,
          :final subtitleSize,
          :final watermark,
          :final trim,
          :final voice,
        )
        when asVideo ||
            subtitles != null ||
            recording.isVideo && watermark != Watermark.none:
      await _shareAsVideo(
        context,
        session,
        recording,
        subtitles,
        readings: readings,
        splitAt: splitAt,
        subtitleSize: subtitleSize,
        watermark: watermark,
        trim: trim,
        voice: voice,
      );
      return;
    case RecordingShareOptions(:final trim, :final voice)
        when trim != null || voice != null:
      await _shareCopy(context, session, recording, voice: voice, trim: trim);
      return;
    case RecordingShareOptions():
      choice = (kind: ShareKind.recording, lang: null, format: null);
    case final ShareChoice c:
      choice = c;
    default:
      return;
  }
  if (!context.mounted) return;

  if (choice.kind == ShareKind.everything) {
    if (session.recordingBusy(recording.relPath)) {
      showNotice('Wait for the running job to finish');
      return;
    }
    await _shareZip(
      context,
      '${recording.name}.zip',
      (zipPath, report) => createRecordingZipInBackground(
        library.root.path,
        recording.file.path,
        zipPath,
        report,
        languages: session.languages.jsonFor(recording.languages),
      ),
    );
    return;
  }

  final payload = buildSharePayload(
    library,
    recording.file,
    choice,
    await _shareOutDir(),
    languageName: (code) => session.languages.resolve(code).name,
  );
  final file = payload.file;
  await SharePlus.instance.share(
    file == null
        ? ShareParams(text: payload.text, subject: recording.name)
        : ShareParams(files: [XFile(file.path, mimeType: payload.mimeType)]),
  );
}

/// Makes a video of [recording] with [subtitles], with furigana when
/// [readings] and long lines cut at [splitAt], in a dialog that shows it
/// being made and then saves or shares it. An audio recording becomes a
/// video of its sound, or of [voice].
Future<void> _shareAsVideo(
  BuildContext context,
  Session session,
  Recording recording,
  SubtitleTrack? subtitles, {
  required bool readings,
  required int? splitAt,
  required SubtitleSize subtitleSize,
  required Watermark watermark,
  TrimRange? trim,
  VoiceTrack? voice,
}) async {
  final video = await videoExportFile(recording.name);
  if (!context.mounted) return;
  final MakesVideo job;
  if (recording.isVideo) {
    job = session.startVideoSubtitles(
      recording,
      video,
      subtitles: subtitles,
      colors: darkVariant(Theme.of(context).colorScheme),
      readings: readings,
      splitAt: splitAt,
      watermark: watermark,
      trim: trim,
      voice: voice,
      subtitleSize: subtitleSize,
    );
  } else {
    job = session.startAudioVideo(
      recording,
      video,
      colors: darkVariant(Theme.of(context).colorScheme),
      subtitles: subtitles,
      readings: readings,
      splitAt: splitAt,
      watermark: watermark,
      trim: trim,
      voice: voice,
      subtitleSize: subtitleSize,
    );
  }
  await showVideoExport(
    context,
    VideoExport(session: session, recording: recording, job: job, file: video),
  );
}

/// Makes a copy of [recording] with [voice] as its sound, cut to [trim],
/// either of them when set, behind a progress dialog, then sends it to
/// another app.
Future<void> _shareCopy(
  BuildContext context,
  Session session,
  Recording recording, {
  VoiceTrack? voice,
  TrimRange? trim,
}) async {
  final dir = await _shareOutDir();
  if (!context.mounted) return;
  final File out;
  try {
    out = await runWithProgressDialog(
      context,
      voice == null ? 'Trimming' : 'Adding the voice-over',
      (report) => exportRecording(
        session.library,
        session.media.fresh(),
        recording,
        dir,
        voice: voice,
        trim: trim,
        onProgress: (done) => report(
          done,
          voice == null && trim != null
              ? '${formatClock(done * trim.clip.length)} of '
                    '${formatClock(trim.clip.length)}'
              : '${(done * 100).floor()}%',
        ),
      ),
    );
  } on Exception catch (e) {
    showFailure(
      voice == null ? 'Could not trim it' : 'Could not add the voice-over',
      detail: '$e',
    );
    return;
  }
  await SharePlus.instance.share(
    ShareParams(files: [XFile(out.path, mimeType: mediaMimeType(out.path))]),
  );
}

/// The share sheet's steps: the piece, then its language when there is more
/// than one, then its format. Pops with the [ShareChoice], or with the
/// [RecordingShareOptions] for the recording itself.
class _ShareSheet extends StatefulWidget {
  const _ShareSheet({
    required this.session,
    required this.recording,
    this.subtitles,
    this.trim,
  });

  final Session session;
  final Recording recording;

  /// The subtitles a video starts with, when the recording has them.
  final SubtitleTrack? subtitles;

  /// The part of the recording the sheet opens on, or null to open on the
  /// list of pieces.
  final TrimRange? trim;

  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<_ShareSheet> {
  late ShareKind? _kind = widget.trim == null ? null : ShareKind.recording;
  String? _lang;

  /// Media tools of the preview's own, apart from the ones jobs use.
  final _previewMedia = FfmpegMediaTools();

  /// Whether the recording itself is being shared as a video.
  late bool _asVideo = !widget.recording.isVideo;
  late SubtitleTrack? _subtitles = startingTrack(
    subtitleTracks(
      widget.session.library,
      widget.recording.file,
      widget.session.languages,
    ),
    widget.subtitles,
  );

  /// The voice-over the recording is shared with, or null for its own
  /// sound. It starts as the one the recording plays with.
  late String? _voice =
      widget.session.recording?.relPath == widget.recording.relPath &&
          widget.recording.voiceOvers.contains(widget.session.chosenAudio)
      ? widget.session.chosenAudio
      : null;

  late bool _underneath = widget.session.settings.originalUnderneath;

  /// Whether the subtitles show furigana, or null for the Readings setting.
  bool? _readings;

  /// Whether long subtitle lines are split, or null for the language's
  /// setting.
  bool? _split;

  Watermark _watermark = Watermark.full;

  late SubtitleSize _subtitleSize = SubtitleSize.named(
    widget.session.settings.subtitleSize,
  );

  /// The part of the recording to share, or null for all of it.
  late TrimRange? _trim = widget.trim;

  /// Whether the language step was shown, so going back returns to it.
  bool _pickedLang = false;

  String _name(String code) => widget.session.languages.resolve(code).name;

  List<String> _langs(ShareKind kind) =>
      shareLangs(widget.session.library, widget.recording.file, kind);

  /// Starts measuring the recording's loudness for the trim timeline.
  Future<void> _measureTimeline() async {
    final recording = widget.recording;
    final seconds =
        widget.session.durations.of(recording) ??
        await _previewMedia.duration(recording.file);
    if (seconds == null) return;
    unawaited(
      timelineLevels(
        FfmpegMediaTools(),
        recording.file,
        seconds,
      ).then((_) {}, onError: (Object _) {}),
    );
  }

  @override
  void initState() {
    super.initState();
    if (_kind == ShareKind.recording) unawaited(_measureTimeline());
  }

  void _pickKind(ShareKind kind) {
    if (kind == ShareKind.recording) {
      setState(() => _kind = kind);
      unawaited(_measureTimeline());
      return;
    }
    if (kind == ShareKind.everything) {
      Navigator.pop<ShareChoice>(context, (
        kind: kind,
        lang: null,
        format: null,
      ));
      return;
    }
    final langs = _langs(kind);
    setState(() {
      _kind = kind;
      _pickedLang = langs.length > 1;
      _lang = langs.length == 1 ? langs.single : null;
    });
  }

  void _back() => setState(() {
    if (_lang != null && _pickedLang) {
      _lang = null;
    } else {
      _kind = null;
      _lang = null;
    }
  });

  @override
  Widget build(BuildContext context) {
    final kind = _kind;
    const chevron = Icon(Symbols.chevron_right);
    if (kind == null) {
      return SheetBody(
        title: 'Export and share ${widget.recording.name}',
        children: [
          for (final k in availableShareKinds(
            widget.session.library,
            widget.recording.file,
          ))
            SheetOption(
              leading: Icon(switch (k) {
                ShareKind.recording =>
                  widget.recording.isVideo
                      ? Symbols.videocam
                      : Symbols.graphic_eq,
                ShareKind.transcript => Symbols.subject,
                ShareKind.translation => Symbols.translate,
                ShareKind.summary => Symbols.summarize,
                ShareKind.everything => Symbols.folder_zip,
              }),
              title: switch (k) {
                ShareKind.recording => 'Recording',
                ShareKind.transcript => 'Transcript',
                ShareKind.translation => 'Translation',
                ShareKind.summary => 'Summary',
                ShareKind.everything => 'Everything (.zip)',
              },
              trailing: k == ShareKind.recording || formatsFor(k).isNotEmpty
                  ? chevron
                  : null,
              onTap: () => _pickKind(k),
            ),
        ],
      );
    }
    if (kind == ShareKind.recording) return _recordingStep();
    if (_lang == null && kind != ShareKind.transcript) {
      return SheetBody(
        title: kind == ShareKind.summary ? 'Summary' : 'Translation',
        onBack: _back,
        children: [
          for (final code in _langs(kind))
            SheetOption(
              title: _name(code),
              trailing: chevron,
              onTap: () => setState(() => _lang = code),
            ),
        ],
      );
    }
    final lang = _lang;
    return SheetBody(
      title: switch (kind) {
        ShareKind.transcript => 'Transcript (${_name(widget.recording.lang)})',
        ShareKind.summary => 'Summary (${_name(lang!)})',
        _ => 'Translation (${_name(lang!)})',
      },
      onBack: _back,
      children: [
        for (final format in formatsFor(kind))
          SheetOption(
            leading: Icon(switch (format) {
              ShareFormat.srt => Symbols.subtitles,
              ShareFormat.text => Symbols.description,
              ShareFormat.plain => Symbols.notes,
            }),
            title: format.label,
            onTap: () => Navigator.pop<ShareChoice>(context, (
              kind: kind,
              lang: lang,
              format: format,
            )),
          ),
      ],
    );
  }

  Future<void> _pickSubtitles(
    List<SubtitleTrack> tracks,
    String Function(SubtitleTrack?) name,
  ) async {
    final picked = await showSheet<(SubtitleTrack?,)>(
      context,
      builder: (context) => SheetBody(
        title: 'Subtitles',
        children: [
          for (final track in [null, ...tracks])
            SheetOption(
              title: name(track),
              selected: track == _subtitles,
              onTap: () => Navigator.pop(context, (track,)),
            ),
        ],
      ),
    );
    if (picked != null && mounted && picked.$1 != _subtitles) {
      setState(() {
        _subtitles = picked.$1;
        _split = null;
      });
    }
  }

  Future<void> _pickAudio() async {
    final languages = widget.session.languages;
    final picked = await showSheet<(String?,)>(
      context,
      builder: (context) => SheetBody(
        title: 'Audio',
        children: [
          for (final lang in [
            null,
            ...languages.sorted(widget.recording.voiceOvers),
          ])
            SheetOption(
              leading: Icon(audioIcon(lang)),
              title: audioName(languages, lang),
              selected: lang == _voice,
              onTap: () => Navigator.pop(context, (lang,)),
            ),
        ],
      ),
    );
    if (picked != null && mounted) setState(() => _voice = picked.$1);
  }

  Language _trackLanguage(SubtitleTrack track) =>
      trackLanguage(track, widget.recording, widget.session.languages);

  /// Where [track]'s long lines are cut, or null when they are not. The
  /// chosen track follows the switch.
  int? _splitAt(SubtitleTrack track) {
    final language = _trackLanguage(track);
    final split = track == _subtitles
        ? _split ?? language.splitLines
        : language.splitLines;
    return split ? language.lineChars : null;
  }

  String _trackName(SubtitleTrack track) =>
      trackName(track, widget.recording, widget.session.languages);

  Future<void> _openTrim() async {
    final picked = await openTrimScreen<TrimRange>(
      context,
      widget.session,
      widget.recording,
      initial: _trim,
      track: _subtitles,
      splitAt: _splitAt,
    );
    if (picked != null && mounted) {
      setState(() => _trim = picked.isWhole ? null : picked);
    }
  }

  Widget _recordingStep() {
    final recording = widget.recording;
    final library = widget.session.library;
    final subtitlesAllowed = recording.isVideo || _asVideo;
    final tracks = subtitleTracks(
      library,
      recording.file,
      widget.session.languages,
    );
    final theme = Theme.of(context);
    final subtitles = subtitlesAllowed ? _subtitles : null;
    final makesVideo =
        _asVideo ||
        subtitles != null ||
        recording.isVideo && _watermark != Watermark.none;
    final hasReadings =
        subtitles != null &&
        readingsFile(library, recording.file, subtitles).existsSync();
    final readings =
        hasReadings && (_readings ?? widget.session.settings.readings);
    final splitAt = subtitles == null ? null : _splitAt(subtitles);

    String trackName(SubtitleTrack? track) =>
        track == null ? 'None' : _trackName(track);

    return SheetBody(
      title: 'Export recording',
      onBack: () => setState(() => _kind = null),
      header: Center(
        child: SharePreview(
          session: widget.session,
          media: _previewMedia,
          recording: recording,
          asVideo: _asVideo,
          subtitles: subtitles,
          readings: readings,
          splitAt: splitAt,
          watermark: _watermark,
          trim: _trim,
          voice: _voice,
          subtitleSize: _subtitleSize,
        ),
      ),
      children: [
        ListTile(
          leading: const Icon(Symbols.content_cut),
          title: const Text('Trim'),
          trailing: Row(
            mainAxisSize: .min,
            children: [
              Text(
                switch (_trim) {
                  null => 'Whole recording',
                  final t => '${formatTime(t.start)} to ${formatTime(t.end)}',
                },
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const Icon(Symbols.chevron_right),
            ],
          ),
          onTap: _openTrim,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        if (!recording.isVideo)
          SwitchListTile(
            value: _asVideo,
            onChanged: (value) => setState(() => _asVideo = value),
            secondary: const Icon(Symbols.videocam),
            title: const Text('Share as video'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        if (_asVideo || recording.isVideo)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Column(
              crossAxisAlignment: .stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Symbols.branding_watermark,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 16),
                    Text('Watermark', style: theme.textTheme.bodyLarge),
                  ],
                ),
                const SizedBox(height: 12),
                SegmentedButton<Watermark>(
                  showSelectedIcon: false,
                  segments: [
                    for (final (option, label, icon) in [
                      (Watermark.none, 'None', const Icon(Symbols.hide_source)),
                      (Watermark.icon, 'Icon only', const ThothMarkIcon()),
                      (Watermark.full, 'App link', const Icon(Symbols.link)),
                    ])
                      ButtonSegment(
                        value: option,
                        label: Text(label),
                        icon: icon,
                      ),
                  ],
                  selected: {_watermark},
                  onSelectionChanged: (s) =>
                      setState(() => _watermark = s.single),
                ),
                if (recording.isVideo) ...[
                  const SizedBox(height: 8),
                  Text(
                    'The app link shows on an end card after the video.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        if (recording.voiceOvers.isNotEmpty) ...[
          const SettingsHeading('Audio'),
          SettingsGroup([
            _PickerRow(
              icon: Symbols.headphones,
              title: 'Audio track',
              value: audioName(widget.session.languages, _voice),
              onPressed: _pickAudio,
            ),
            if (_voice != null)
              SwitchListTile(
                value: _underneath,
                onChanged: (value) => setState(() => _underneath = value),
                secondary: const Icon(Symbols.graphic_eq),
                title: const Text('Original underneath'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              ),
          ]),
        ],
        if (subtitlesAllowed && tracks.isNotEmpty) ...[
          const SettingsHeading('Subtitles'),
          SettingsGroup([
            _PickerRow(
              icon: Symbols.subtitles,
              title: 'Subtitle track',
              value: trackName(subtitles),
              onPressed: () => _pickSubtitles(tracks, trackName),
            ),
            if (subtitles != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Column(
                  crossAxisAlignment: .stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Symbols.format_size,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 16),
                        Text('Size', style: theme.textTheme.bodyLarge),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SegmentedButton<SubtitleSize>(
                      showSelectedIcon: false,
                      segments: [
                        for (final (option, label, size) in [
                          (SubtitleSize.small, 'Small', 14.0),
                          (SubtitleSize.medium, 'Medium', 18.0),
                          (SubtitleSize.large, 'Large', 22.0),
                        ])
                          ButtonSegment(
                            value: option,
                            label: Text(label),
                            icon: Icon(Symbols.match_case, size: size),
                          ),
                      ],
                      selected: {_subtitleSize},
                      onSelectionChanged: (s) {
                        setState(() => _subtitleSize = s.single);
                        widget.session.settings.setSubtitleSize(s.single.name);
                      },
                    ),
                  ],
                ),
              ),
            if (hasReadings)
              SwitchListTile(
                value: readings,
                onChanged: (value) => setState(() => _readings = value),
                secondary: const FuriganaIcon(off: false),
                title: const Text('Furigana'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              ),
            if (subtitles != null)
              SwitchListTile(
                value: splitAt != null,
                onChanged: (value) => setState(() => _split = value),
                secondary: const Icon(Symbols.wrap_text),
                title: const Text('Split long lines'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              ),
          ]),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
          child: FilledButton.icon(
            onPressed: () => Navigator.pop<Object>(context, (
              asVideo: _asVideo,
              subtitles: subtitles,
              readings: readings,
              splitAt: splitAt,
              subtitleSize: _subtitleSize,
              watermark: _watermark,
              trim: _trim,
              voice: switch (_voice) {
                null => null,
                final lang => (lang: lang, underneath: _underneath),
              },
            )),
            icon: Icon(makesVideo ? Symbols.movie_filter : Symbols.share),
            label: Text(makesVideo ? 'Make video' : 'Share'),
          ),
        ),
      ],
    );
  }
}

/// A row that shows the [value] picked and opens its picker.
class _PickerRow extends StatelessWidget {
  const _PickerRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.onPressed,
  });

  final IconData icon;
  final String title;
  final String value;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
      child: Row(
        children: [
          Icon(icon, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 16),
          Expanded(child: Text(title, style: theme.textTheme.bodyLarge)),
          PickerButton(label: value, onPressed: onPressed),
        ],
      ),
    );
  }
}

/// Sends [folder] and everything in it to another app as one zip.
Future<void> shareFolderZip(
  BuildContext context,
  Session session,
  Directory folder,
) async {
  if (session.folderBusy(folder)) {
    showNotice('Wait for the running job to finish');
    return;
  }
  await _shareZip(
    context,
    '${p.basename(folder.path)}.zip',
    (zipPath, report) => createFolderZipInBackground(
      folder.path,
      zipPath,
      report,
      languages: session.languages.jsonFor([
        for (final r in session.library.recordingsIn(folder)) ...r.languages,
      ]),
    ),
  );
}

/// Sends [recordings], each in its library folder, to another app as one
/// zip. Resolves to false when a job is running on one of them.
Future<bool> shareRecordingsZip(
  BuildContext context,
  Session session,
  List<Recording> recordings,
) async {
  if (recordings.any((r) => session.recordingBusy(r.relPath))) {
    showNotice('Wait for the running job to finish');
    return false;
  }
  final name = recordings.length == 1
      ? recordings.single.name
      : recordingCount(recordings.length);
  await _shareZip(
    context,
    '$name.zip',
    (zipPath, report) => createRecordingsZipInBackground(
      session.library.root.path,
      [for (final r in recordings) r.file.path],
      zipPath,
      report,
      languages: session.languages.jsonFor([
        for (final r in recordings) ...r.languages,
      ]),
    ),
  );
  return true;
}
