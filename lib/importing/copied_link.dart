import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../settings/settings.dart';

/// The system clipboard, as the copied link offer uses it.
abstract class LinkClipboard {
  /// A stamp for the link on the clipboard, or null when it holds none. Does
  /// not read the clipboard's text.
  Future<String?> linkStamp();

  Future<String?> text();

  void onFocus(VoidCallback callback);
}

class PlatformLinkClipboard implements LinkClipboard {
  const PlatformLinkClipboard();

  static const _channel = MethodChannel('thoth/clipboard');

  @override
  Future<String?> linkStamp() => _channel.invokeMethod<String>('linkStamp');

  @override
  Future<String?> text() async =>
      (await Clipboard.getData(Clipboard.kTextPlain))?.text;

  @override
  void onFocus(VoidCallback callback) =>
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'focused') callback();
      });
}

/// The offer to import the link on the clipboard, until that link is taken or
/// turned down.
class CopiedLinkOffer extends ChangeNotifier {
  CopiedLinkOffer(this._clipboard, this._settings) {
    _clipboard.onFocus(check);
  }

  final LinkClipboard _clipboard;
  final Settings _settings;
  String? _stamp;
  bool _disposed = false;

  bool get available => _stamp != null;

  Future<void> check() async {
    final found = await _clipboard.linkStamp();
    if (_disposed) return;
    final stamp = found == _settings.copiedLinkSeen ? null : found;
    if (stamp == _stamp) return;
    _stamp = stamp;
    notifyListeners();
  }

  void dismiss() {
    final stamp = _stamp;
    if (stamp == null) return;
    _settings.setCopiedLinkSeen(stamp);
    _stamp = null;
    notifyListeners();
  }

  /// The clipboard's text, ending the offer for it.
  Future<String?> take() {
    dismiss();
    return _clipboard.text();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

const copiedLinkPillHeight = 40.0;

const copiedLinkPillGap = 10.0;

/// Offers to import the link on the clipboard, with a button to turn it down.
class CopiedLinkPill extends StatelessWidget {
  const CopiedLinkPill({
    super.key,
    required this.onImport,
    required this.onDismiss,
  });

  final VoidCallback onImport;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 3,
      shape: const StadiumBorder(),
      clipBehavior: .antiAlias,
      child: SizedBox(
        height: copiedLinkPillHeight,
        child: Row(
          mainAxisSize: .min,
          crossAxisAlignment: .stretch,
          children: [
            InkWell(
              onTap: onImport,
              child: Padding(
                padding: const EdgeInsets.only(left: 12, right: 4),
                child: Row(
                  mainAxisSize: .min,
                  children: [
                    Icon(
                      Symbols.content_paste_go,
                      size: 18,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Import copied link',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: scheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(
              width: copiedLinkPillHeight,
              child: InkWell(
                onTap: onDismiss,
                child: Center(
                  child: Icon(
                    Symbols.close,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                    semanticLabel: 'Dismiss',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
