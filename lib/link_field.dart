import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'craig.dart';
import 'srt.dart';

/// A link that has been checked and can be imported.
typedef CheckedLink = ({CraigLink link, CraigInfo info});

final _webLink = RegExp(r'https?://\S+', caseSensitive: false);

/// Why [text] has no link that can be imported, or null when it is empty or
/// has a Craig recording link.
String? linkProblem(String text) {
  if (text.trim().isEmpty || findCraigLink(text) != null) return null;
  return _webLink.hasMatch(text)
      ? 'Only Craig recording links can be imported'
      : 'This is not a link';
}

/// What [info] says about a recording, in a few words.
String describeCraig(CraigInfo info) {
  final tracks = '${info.tracks} ${info.tracks == 1 ? 'track' : 'tracks'}';
  final length = info.duration;
  return length == null ? tracks : '$tracks, ${formatClock(length)}';
}

/// A field for a link to import, starting with [text]. Checks the link with
/// [craig] once typing settles and calls [onChecked] with the link when it
/// can be imported, and with null when it no longer can.
class LinkField extends StatefulWidget {
  const LinkField({
    super.key,
    required this.craig,
    required this.onChecked,
    this.text = '',
  });

  final CraigClient craig;
  final ValueChanged<CheckedLink?> onChecked;
  final String text;

  @override
  State<LinkField> createState() => _LinkFieldState();
}

class _LinkFieldState extends State<LinkField> {
  late final _link = TextEditingController(text: widget.text);

  CraigLink? _checked;
  CraigInfo? _info;
  String? _problem;
  bool _checking = false;
  Timer? _wait;

  /// The link last passed to [LinkField.onChecked].
  CheckedLink? _reported;

  static const _settle = Duration(milliseconds: 500);

  @override
  void initState() {
    super.initState();
    _link.addListener(_onLinkChanged);
    _onLinkChanged(now: true);
  }

  @override
  void dispose() {
    _wait?.cancel();
    _link.dispose();
    super.dispose();
  }

  /// Tells the owner which link can be imported, when that has changed.
  void _report() {
    final link = _checked;
    final info = _info;
    final value = link == null || info == null
        ? null
        : (link: link, info: info);
    if (value == _reported) return;
    _reported = value;
    widget.onChecked(value);
  }

  void _onLinkChanged({bool now = false}) {
    final link = findCraigLink(_link.text);
    if (link == null) {
      _wait?.cancel();
      setState(() {
        _checked = null;
        _info = null;
        _checking = false;
        _problem = linkProblem(_link.text);
      });
      _report();
      return;
    }
    if (link == _checked) return;
    _wait?.cancel();
    setState(() {
      _checked = link;
      _info = null;
      _problem = null;
      _checking = true;
    });
    _report();
    if (now) {
      _check(link);
    } else {
      _wait = Timer(_settle, () => _check(link));
    }
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || !mounted) return;
    _link.removeListener(_onLinkChanged);
    _link.text = text.trim();
    _link.addListener(_onLinkChanged);
    _onLinkChanged(now: true);
  }

  Future<void> _check(CraigLink link) async {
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
          _info = info;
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

  @override
  Widget build(BuildContext context) {
    final info = _info;
    return TextField(
      controller: _link,
      autofocus: widget.text.isEmpty,
      keyboardType: .url,
      decoration: InputDecoration(
        labelText: 'Link',
        errorText: _problem,
        helperText: info == null ? null : describeCraig(info),
        border: const OutlineInputBorder(),
        suffixIcon: _checking
            ? const Padding(
                padding: EdgeInsets.all(14),
                child: SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : _link.text.isNotEmpty
            ? IconButton(
                icon: const Icon(Symbols.close),
                tooltip: 'Clear',
                onPressed: _link.clear,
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
