import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../subtitles/srt.dart';
import 'craig.dart';
import 'link_import.dart';
import 'link_read.dart';
import 'video_downloader.dart';

/// Why [text] has no link that can be imported, or null when it is empty or
/// has a link.
String? linkProblem(String text) {
  if (text.trim().isEmpty || findWebLink(text) != null) return null;
  return 'This is not a link';
}

/// A field for a link to import, starting with [text]. Once typing settles,
/// checks a Craig link with [craig] and any other link with [downloader],
/// and calls [onChecked] with the link when it can be imported, and with
/// null when it no longer can. A link for [downloader] can be imported while
/// it is still being checked.
class LinkField extends StatefulWidget {
  const LinkField({
    super.key,
    required this.craig,
    required this.downloader,
    required this.onChecked,
    this.text = '',
  });

  final CraigClient craig;
  final VideoDownloader downloader;
  final ValueChanged<CheckedLink?> onChecked;
  final String text;

  @override
  State<LinkField> createState() => _LinkFieldState();
}

class _LinkFieldState extends State<LinkField>
    with AutomaticKeepAliveClientMixin {
  late final _text = TextEditingController(text: widget.text);

  /// The Craig link or the web link being checked or checked last.
  Object? _checked;
  CheckedLink? _link;
  String? _problem;
  bool _checking = false;
  Timer? _wait;

  /// The yt-dlp check running, with a timer that ticks each second it runs.
  LinkRead? _read;
  Timer? _tick;

  /// The link last passed to [LinkField.onChecked].
  CheckedLink? _reported;

  static const _settle = Duration(milliseconds: 500);

  @override
  void initState() {
    super.initState();
    _text.addListener(_onLinkChanged);
    _onLinkChanged(now: true);
  }

  @override
  void dispose() {
    _wait?.cancel();
    _stopCheck();
    _text.dispose();
    super.dispose();
  }

  /// Tells the owner which link can be imported, when that has changed.
  void _report() {
    final value = _link;
    if (value == _reported) return;
    _reported = value;
    widget.onChecked(value);
  }

  /// Stops the yt-dlp check running, if any, unless a download took it over.
  void _stopCheck() {
    _tick?.cancel();
    final read = _read;
    _read = null;
    read?.removeListener(_onRead);
    if (read != null && !read.taken) read.cancel();
  }

  void _onLinkChanged({bool now = false}) {
    final text = _text.text;
    final Object? link = findCraigLink(text) ?? findWebLink(text);
    if (link == null) {
      _wait?.cancel();
      _stopCheck();
      setState(() {
        _checked = null;
        _link = null;
        _checking = false;
        _problem = linkProblem(text);
      });
      _report();
      return;
    }
    if (link == _checked) return;
    _wait?.cancel();
    _stopCheck();
    setState(() {
      _checked = link;
      _link = null;
      _problem = null;
      _checking = true;
    });
    _report();
    if (now) {
      scheduleMicrotask(() {
        if (mounted && _checked == link) _check(link);
      });
    } else {
      _wait = Timer(_settle, () => _check(link));
    }
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || !mounted) return;
    _text.removeListener(_onLinkChanged);
    _text.text = text.trim();
    _text.addListener(_onLinkChanged);
    _onLinkChanged(now: true);
  }

  void _check(Object link) {
    if (link is CraigLink) unawaited(_checkCraig(link));
    if (link is String) _checkVideo(link);
  }

  Future<void> _checkCraig(CraigLink link) async {
    try {
      final info = await widget.craig.info(link);
      if (!mounted || _checked != link) return;
      setState(() {
        _checking = false;
        if (info.live) {
          _problem = 'This recording is still going';
        } else if (info.tracks == 0) {
          _problem = 'This recording has no one in it';
        } else {
          _link = CraigCheckedLink(link, info);
        }
      });
      _report();
    } on Object catch (e) {
      if (!mounted || _checked != link) return;
      setState(() {
        _checking = false;
        _problem = e is CraigException ? e.message : 'Could not reach Craig';
      });
    }
  }

  void _checkVideo(String url) {
    final read = LinkRead(widget.downloader, url);
    _read = read;
    read.addListener(_onRead);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    setState(() => _link = ReadingLink(read));
    _report();
  }

  void _onRead() {
    final read = _read;
    if (!mounted || read == null) return;
    if (read.running) return setState(() {});
    _tick?.cancel();
    read.removeListener(_onRead);
    setState(() {
      _read = null;
      _checking = false;
      _problem = read.problem;
      _link = switch (read.info) {
        final info? => VideoLink(read.url, info),
        null => null,
      };
    });
    _report();
  }

  /// What the yt-dlp check is doing and how long it has taken, while it
  /// runs.
  String? get _progress {
    final read = _read;
    if (read == null) return null;
    final seconds = _tick?.tick ?? 0;
    return '${read.stage ?? 'Starting yt-dlp'}, ${formatClock(seconds.toDouble())}';
  }

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final link = _link;
    return TextField(
      controller: _text,
      autofocus: widget.text.isEmpty,
      keyboardType: .url,
      decoration: InputDecoration(
        labelText: 'Link',
        errorText: _problem,
        helperText: _progress ?? link?.description,
        border: const OutlineInputBorder(),
        suffixIcon: _checking
            ? const Padding(
                padding: EdgeInsets.all(14),
                child: SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : _text.text.isNotEmpty
            ? IconButton(
                icon: const Icon(Symbols.close),
                tooltip: 'Clear',
                onPressed: _text.clear,
              )
            : IconButton(
                icon: const Icon(Symbols.content_paste),
                tooltip: 'Paste',
                onPressed: _paste,
              ),
      ),
    );
  }
}
