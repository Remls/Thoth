import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../session.dart';

/// How long a notice that is not a failure stays up.
const noticeDuration = Duration(seconds: 4);

/// A button on a notice. Pressing it also takes the notice down.
typedef NoticeAction = ({String label, VoidCallback onPressed});

/// A short message shown over the top of the screen.
class Notice {
  const Notice(
    this.text, {
    this.detail,
    this.rich,
    this.action,
    this.failure = false,
    this.busy = false,
  });

  /// The message, or its heading when there is a [detail].
  final String text;

  /// A second, quieter line under [text].
  final String? detail;

  /// Shown in place of [text] when the message needs more than plain text.
  final InlineSpan? rich;

  final NoticeAction? action;

  /// Whether this reports something that went wrong. A failure stays up
  /// until it is dismissed.
  final bool failure;

  /// Whether this names something still going on. It shows a spinner and
  /// stays up until it is taken down.
  final bool busy;
}

/// The notice that shared files are being copied in, shown on [notices]
/// when that takes longer than [_after].
class ReceivingNotice {
  ReceivingNotice(this.notices);

  static const _after = Duration(milliseconds: 400);

  final Notices notices;
  Timer? _timer;
  Notice? _shown;

  /// Shows or takes down the notice, with [count] files still being copied.
  void update(int count) {
    _timer?.cancel();
    _timer = null;
    if (_shown case final shown?) notices.dismiss(shown);
    _shown = null;
    if (count == 0) return;
    _timer = Timer(_after, () {
      final notice = Notice(
        count == 1 ? 'Receiving file' : 'Receiving $count files',
        busy: true,
      );
      _shown = notice;
      notices.show(notice);
    });
  }
}

/// The notice on screen, if any. A new notice takes the place of the one
/// showing.
class Notices extends ChangeNotifier {
  Notice? _current;

  Notice? get current => _current;

  void show(Notice notice) {
    _current = notice;
    notifyListeners();
  }

  /// Takes down the notice showing, or only [notice] when given.
  void dismiss([Notice? notice]) {
    if (_current == null) return;
    if (notice != null && !identical(notice, _current)) return;
    _current = null;
    notifyListeners();
  }
}

/// The app's notices, shown by the [NoticeHost] around its screens.
final appNotices = Notices();

/// Shows [text] as a notice, with [detail] under it and an [action] button
/// when given. A [failure] stays up until it is dismissed.
void showNotice(
  String text, {
  String? detail,
  InlineSpan? rich,
  NoticeAction? action,
  bool failure = false,
}) => appNotices.show(
  Notice(text, detail: detail, rich: rich, action: action, failure: failure),
);

/// Shows [text] as a failure notice.
void showFailure(String text, {String? detail, NoticeAction? action}) =>
    showNotice(text, detail: detail, action: action, failure: true);

/// Draws the current notice of [notices] over the top of [child].
class NoticeHost extends StatefulWidget {
  const NoticeHost({
    super.key,
    required this.notices,
    required this.child,
    this.hidden = false,
  });

  final Notices notices;
  final Widget child;

  /// Whether the notice is kept off screen, as in picture-in-picture.
  final bool hidden;

  @override
  State<NoticeHost> createState() => _NoticeHostState();
}

class _NoticeHostState extends State<NoticeHost> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    widget.notices.addListener(_onChanged);
    _schedule();
  }

  @override
  void didUpdateWidget(NoticeHost old) {
    super.didUpdateWidget(old);
    if (old.notices == widget.notices) return;
    old.notices.removeListener(_onChanged);
    widget.notices.addListener(_onChanged);
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.notices.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    _schedule();
    if (mounted) setState(() {});
  }

  /// Starts the countdown that takes down the notice showing, unless it is
  /// a failure or still going on.
  void _schedule() {
    _timer?.cancel();
    _timer = null;
    final notice = widget.notices.current;
    if (notice == null || notice.failure || notice.busy) return;
    _timer = Timer(noticeDuration, () => widget.notices.dismiss(notice));
  }

  @override
  Widget build(BuildContext context) {
    final notice = widget.notices.current;
    return Stack(
      children: [
        widget.child,
        if (notice != null && !widget.hidden)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Dismissible(
                  key: ObjectKey(notice),
                  direction: .up,
                  onDismissed: (_) => widget.notices.dismiss(notice),
                  child: NoticeCard(
                    notice: notice,
                    onClose: () => widget.notices.dismiss(notice),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// One notice: an icon, its text, and its action or a close button.
class NoticeCard extends StatelessWidget {
  const NoticeCard({super.key, required this.notice, required this.onClose});

  final Notice notice;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final failure = notice.failure;
    final background = failure ? colors.errorContainer : colors.inverseSurface;
    final foreground = failure
        ? colors.onErrorContainer
        : colors.onInverseSurface;
    final accent = failure ? colors.error : colors.inversePrimary;
    final action = notice.action;
    final detail = notice.detail;
    final heading = theme.textTheme.bodyMedium?.copyWith(
      color: foreground,
      fontWeight: detail == null ? null : .w600,
    );
    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        color: background,
        elevation: 6,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 4, 8),
          child: Row(
            children: [
              if (notice.busy)
                SizedBox.square(
                  dimension: 22,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: accent,
                    ),
                  ),
                )
              else
                Icon(
                  failure ? Symbols.error : Symbols.check_circle,
                  size: 22,
                  color: accent,
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    mainAxisSize: .min,
                    crossAxisAlignment: .start,
                    children: [
                      if (notice.rich case final rich?)
                        Text.rich(rich, style: heading)
                      else
                        Text(notice.text, style: heading),
                      if (detail != null)
                        Text(
                          detail,
                          maxLines: 6,
                          overflow: .ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: foreground,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (action != null)
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: accent),
                  onPressed: () {
                    onClose();
                    action.onPressed();
                  },
                  child: Text(action.label),
                ),
              if (failure)
                IconButton(
                  color: foreground,
                  icon: const Icon(
                    Symbols.close,
                    size: 20,
                    semanticLabel: 'Dismiss',
                  ),
                  onPressed: onClose,
                )
              else if (action == null)
                const SizedBox(width: 12),
            ],
          ),
        ),
      ),
    );
  }
}

/// Whether [busy], telling the user to wait for the running job when so.
bool blockedByJob(bool busy) {
  if (busy) showNotice(Session.busyMessage);
  return busy;
}
