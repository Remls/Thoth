import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'backup.dart';
import 'furigana_icon.dart';
import 'job.dart';
import 'job_panel.dart';
import 'library.dart';
import 'media_tools.dart';
import 'session.dart';
import 'share_parts.dart';
import 'share_preview.dart';
import 'share_video.dart';
import 'sheet.dart';
import 'playback.dart';
import 'theme.dart';
import 'trim.dart';
import 'trim_screen.dart';

const _zipMimeType = 'application/zip';

void _showMessage(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), persist: false));
}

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
  Future<void> Function(String zipPath, void Function(double) report) build,
) async {
  final zip = File(p.join((await _shareOutDir()).path, fileName));
  if (!context.mounted) return;
  try {
    await runWithProgressDialog(
      context,
      'Making $fileName',
      (report) => build(zip.path, report),
    );
  } on Exception catch (e) {
    if (context.mounted) _showMessage(context, 'Could not make the zip: $e');
    return;
  }
  await SharePlus.instance.share(
    ShareParams(files: [XFile(zip.path, mimeType: _zipMimeType)]),
  );
}

/// Lets the user pick a piece of [recording], its language and its format,
/// and sends it to another app through the system share sheet.
Future<void> showShareSheet(
  BuildContext context,
  Session session,
  Recording recording,
) async {
  final library = session.library;
  final picked = await showSheet<Object>(
    context,
    builder: (context) => _ShareSheet(session: session, recording: recording),
  );
  if (picked == null || !context.mounted) return;
  final ShareChoice choice;
  switch (picked) {
    case RecordingShareOptions(
          :final asVideo,
          :final subtitles,
          :final readings,
          :final watermark,
          :final trim,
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
        watermark: watermark,
        trim: trim,
      );
      return;
    case RecordingShareOptions(:final trim?):
      await _shareTrimmed(context, recording, trim);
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
      _showMessage(context, 'Wait for the running job to finish');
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
/// [readings], behind a progress dialog, then sends it to another app. An
/// audio recording becomes a video of its sound.
Future<void> _shareAsVideo(
  BuildContext context,
  Session session,
  Recording recording,
  SubtitleTrack? subtitles, {
  required bool readings,
  required Watermark watermark,
  TrimRange? trim,
}) async {
  final video = File(
    p.join((await _shareOutDir()).path, '${recording.name}.mp4'),
  );
  if (!context.mounted) return;
  final Job job;
  if (recording.isVideo) {
    job = session.startVideoSubtitles(
      recording,
      video,
      subtitles: subtitles,
      colors: darkVariant(Theme.of(context).colorScheme),
      readings: readings,
      watermark: watermark,
      trim: trim,
    );
  } else {
    job = session.startAudioVideo(
      recording,
      video,
      colors: darkVariant(Theme.of(context).colorScheme),
      subtitles: subtitles,
      readings: readings,
      watermark: watermark,
      trim: trim,
    );
  }
  await showJobProgress(context, job, title: 'Making video');
  if (!context.mounted) return;
  switch (job.state) {
    case JobState.done:
      await SharePlus.instance.share(
        ShareParams(files: [XFile(video.path, mimeType: 'video/mp4')]),
      );
    case JobState.failed:
      _showMessage(context, 'Could not make the video: ${job.error}');
    default:
  }
}

/// Cuts [recording] to [trim] behind a progress dialog, then sends the cut
/// to another app.
Future<void> _shareTrimmed(
  BuildContext context,
  Recording recording,
  TrimRange trim,
) async {
  final picture = recording.isVideo;
  final out = File(
    p.join(
      (await _shareOutDir()).path,
      '${recording.name}${picture ? '.mp4' : p.extension(recording.file.path)}',
    ),
  );
  if (!context.mounted) return;
  try {
    await runWithProgressDialog(
      context,
      'Trimming',
      (report) => FfmpegMediaTools().trim(
        recording.file,
        out,
        clip: trim.clip,
        picture: picture,
        onProgress: report,
        onRetry: () => report(0),
      ),
    );
  } on Exception catch (e) {
    if (context.mounted) _showMessage(context, 'Could not trim it: $e');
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
  const _ShareSheet({required this.session, required this.recording});

  final Session session;
  final Recording recording;

  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<_ShareSheet> {
  ShareKind? _kind;
  String? _lang;

  /// Media tools of the preview's own, apart from the ones jobs use.
  final _previewMedia = FfmpegMediaTools();

  /// Whether the recording itself is being shared as a video.
  late bool _asVideo = !widget.recording.isVideo;
  late SubtitleTrack? _subtitles = subtitleTracks(
    widget.session.library,
    widget.recording.file,
  ).firstOrNull;

  /// Whether the subtitles show furigana, or null for the Readings setting.
  bool? _readings;

  Watermark _watermark = Watermark.full;

  /// The part of the recording to share, or null for all of it.
  TrimRange? _trim;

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
    const chevron = Icon(Icons.chevron_right);
    if (kind == null) {
      return SheetBody(
        title: 'Share ${widget.recording.name}',
        children: [
          for (final k in availableShareKinds(
            widget.session.library,
            widget.recording.file,
          ))
            SheetOption(
              leading: Icon(switch (k) {
                ShareKind.recording =>
                  widget.recording.isVideo
                      ? Icons.videocam_outlined
                      : Icons.graphic_eq,
                ShareKind.transcript => Icons.subject,
                ShareKind.translation => Icons.translate,
                ShareKind.summary => Icons.summarize_outlined,
                ShareKind.everything => Icons.folder_zip_outlined,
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
              ShareFormat.srt => Icons.subtitles_outlined,
              ShareFormat.text => Icons.description_outlined,
              ShareFormat.plain => Icons.notes,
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
    if (picked != null && mounted) setState(() => _subtitles = picked.$1);
  }

  String _trackName(SubtitleTrack track) => track.isTranscript
      ? 'Transcript (${_name(widget.recording.lang)})'
      : 'Translation (${_name(track.lang!)})';

  Future<void> _openTrim() async {
    final session = widget.session;
    final recording = widget.recording;
    final seconds =
        session.durations.of(recording) ??
        await _previewMedia.duration(recording.file);
    if (seconds == null || !mounted) return;
    final open = session.recording?.file.path == recording.file.path;
    final tracks = subtitleTracks(session.library, recording.file);
    final picked = await Navigator.push<TrimRange>(
      context,
      MaterialPageRoute(
        builder: (_) => TrimScreen(
          file: recording.file,
          initial: _trim ?? TrimRange.whole(seconds),
          tracks: [
            for (final track in tracks)
              (
                name: _trackName(track),
                lines: subtitleCues(session.library, recording.file, track),
                language: session.languages.resolve(
                  track.lang ?? recording.lang,
                ),
              ),
          ],
          initialTrack: math.max(0, tracks.indexWhere((t) => t == _subtitles)),
          media: FfmpegMediaTools(),
          player: open ? session.player : JustAudioPlayback(),
          loadPlayer: !open,
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() => _trim = picked.isWhole ? null : picked);
    }
  }

  Widget _recordingStep() {
    final recording = widget.recording;
    final library = widget.session.library;
    final subtitlesAllowed = recording.isVideo || _asVideo;
    final tracks = subtitleTracks(library, recording.file);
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

    String trackName(SubtitleTrack? track) =>
        track == null ? 'None' : _trackName(track);

    return SheetBody(
      title: 'Share recording',
      onBack: () => setState(() => _kind = null),
      header: Center(
        child: SharePreview(
          session: widget.session,
          media: _previewMedia,
          recording: recording,
          asVideo: _asVideo,
          subtitles: subtitles,
          readings: readings,
          watermark: _watermark,
          trim: _trim,
        ),
      ),
      children: [
        ListTile(
          leading: const Icon(Icons.content_cut),
          title: const Text('Trim'),
          trailing: Row(
            mainAxisSize: .min,
            children: [
              Text(
                switch (_trim) {
                  null => 'Whole recording',
                  final t =>
                    '${formatTenths(t.start)} to ${formatTenths(t.end)}',
                },
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const Icon(Icons.chevron_right),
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
            secondary: const Icon(Icons.videocam_outlined),
            title: const Text('Share as video'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        if (tracks.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
            child: Row(
              children: [
                Icon(
                  Icons.subtitles_outlined,
                  color: theme.colorScheme.onSurfaceVariant.withValues(
                    alpha: subtitlesAllowed ? 1 : 0.38,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    'Subtitles',
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: subtitlesAllowed
                          ? null
                          : theme.colorScheme.onSurface.withValues(alpha: 0.38),
                    ),
                  ),
                ),
                PickerButton(
                  label: trackName(subtitles),
                  onPressed: subtitlesAllowed
                      ? () => _pickSubtitles(tracks, trackName)
                      : null,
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
                      Icons.branding_watermark_outlined,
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
                      (
                        Watermark.none,
                        'None',
                        const Icon(Icons.hide_source_outlined),
                      ),
                      (Watermark.icon, 'Icon', const ThothMarkIcon()),
                      (Watermark.full, 'App link', const Icon(Icons.link)),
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
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
          child: FilledButton.icon(
            onPressed: () => Navigator.pop<Object>(context, (
              asVideo: _asVideo,
              subtitles: subtitles,
              readings: readings,
              watermark: _watermark,
              trim: _trim,
            )),
            icon: const Icon(Icons.share_outlined),
            label: Text(makesVideo ? 'Make video and share' : 'Share'),
          ),
        ),
      ],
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
    _showMessage(context, 'Wait for the running job to finish');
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
