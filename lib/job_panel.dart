import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'backup.dart';
import 'import_plan.dart';
import 'job.dart';
import 'job_bar.dart';
import 'language_editor.dart';
import 'language_lookup.dart';
import 'languages.dart';
import 'notice.dart';
import 'progress_text.dart';
import 'prompts.dart';
import 'sheet.dart';
import 'srt.dart';

/// Asks for a language from [languages], leaving out [exclude], with
/// [current] ticked and those in [running] marked as having a job running,
/// in a sheet that can also add a language. [followed], when given, is the
/// name of the default language, offered first as [settingsLang]. Resolves
/// to the code, or null when cancelled.
Future<String?> pickLanguage(
  BuildContext context,
  LanguageList languages,
  LanguageLookup lookup, {
  String? current,
  Set<String> exclude = const {},
  Set<String> running = const {},
  String? followed,
}) async {
  const add = '';
  final code = await showSheet<String>(
    context,
    builder: (context) => SheetBody(
      title: 'Language',
      children: [
        if (followed != null)
          SheetOption(
            title: 'Use default',
            subtitle: followed,
            selected: current == settingsLang,
            onTap: () => Navigator.pop(context, settingsLang),
          ),
        for (final l in sortedLanguages(languages.all))
          if (!exclude.contains(l.code))
            SheetOption(
              title: l.name,
              subtitle: l.script,
              selected: l.code == current,
              trailing: running.contains(l.code)
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
              onTap: () => Navigator.pop(context, l.code),
            ),
        const SheetDivider(),
        SheetOption(
          leading: const Icon(Symbols.add),
          title: 'Add language…',
          onTap: () => Navigator.pop(context, add),
        ),
      ],
    ),
  );
  if (code == null || !context.mounted) return null;
  if (code != add) return code;
  return (await showLanguageEditor(context, languages, lookup))?.code;
}

/// The language a [LanguageDropdown] over [languages] without [exclude]
/// shows for [value]: [value] when it is one of the choices, else the
/// default language, else the first choice, or null when there are none.
String? pickerLanguage(
  LanguageList languages,
  String? value, {
  Set<String> exclude = const {},
}) {
  final shown = [
    for (final l in languages.all)
      if (!exclude.contains(l.code)) l.code,
  ];
  if (shown.contains(value)) return value;
  if (shown.contains(defaultLang)) return defaultLang;
  return shown.firstOrNull;
}

/// Picks a code from [languages], leaving out [exclude], in a sheet that
/// can also add a language. Languages in [running] are marked as having a
/// job running.
class LanguageDropdown extends StatelessWidget {
  const LanguageDropdown({
    super.key,
    required this.languages,
    required this.lookup,
    required this.value,
    required this.onChanged,
    this.exclude = const {},
    this.running = const {},
  });

  final LanguageList languages;
  final LanguageLookup lookup;

  /// The chosen code, or null for none.
  final String? value;
  final ValueChanged<String> onChanged;
  final Set<String> exclude;
  final Set<String> running;

  Future<void> _pick(BuildContext context, String? current) async {
    final code = await pickLanguage(
      context,
      languages,
      lookup,
      current: current,
      exclude: exclude,
      running: running,
    );
    if (code != null) onChanged(code);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: languages,
      builder: (context, _) {
        final current = pickerLanguage(languages, value, exclude: exclude);
        return PickerButton(
          label: current == null ? 'Choose' : languages.resolve(current).name,
          onPressed: () => _pick(context, current),
        );
      },
    );
  }
}

/// An optional note that goes to the model with a recording.
class ContextField extends StatefulWidget {
  const ContextField({
    super.key,
    required this.initialText,
    required this.onChanged,
    this.label = 'Context (optional)',
    this.hint = 'Names, topics or terms that come up',
    this.notesLink,
  });

  final String initialText;
  final ValueChanged<String> onChanged;
  final String label;
  final String hint;

  /// Shown under the field once it has text.
  final LanguageNotesLink? notesLink;

  @override
  State<ContextField> createState() => _ContextFieldState();
}

class _ContextFieldState extends State<ContextField> {
  late final _controller = TextEditingController(text: widget.initialText);
  late bool _typed = widget.initialText.trim().isNotEmpty;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    final typed = text.trim().isNotEmpty;
    if (typed != _typed) setState(() => _typed = typed);
    widget.onChanged(text);
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: TextField(
        controller: _controller,
        onChanged: _onChanged,
        maxLength: contextLimit,
        minLines: 2,
        maxLines: 5,
        textCapitalization: .sentences,
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: widget.hint,
          helper: _typed ? widget.notesLink : null,
          helperMaxLines: 3,
          alignLabelWithHint: true,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }
}

/// A line saying that text for every [noun] in [language] belongs in its
/// notes for the model, with a link that opens its editor.
class LanguageNotesLink extends StatefulWidget {
  const LanguageNotesLink({
    super.key,
    required this.languages,
    required this.lookup,
    required this.language,
    required this.noun,
  });

  final LanguageList languages;
  final LanguageLookup lookup;
  final Language language;
  final String noun;

  @override
  State<LanguageNotesLink> createState() => _LanguageNotesLinkState();
}

class _LanguageNotesLinkState extends State<LanguageNotesLink> {
  late final _tap = TapGestureRecognizer()..onTap = _open;

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }

  void _open() => showLanguageEditor(
    context,
    widget.languages,
    widget.lookup,
    existing: widget.language,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = widget.language.name;
    return Text.rich(
      TextSpan(
        text:
            'To use this for every $name ${widget.noun}, set notes for '
            'the model in ',
        children: [
          TextSpan(
            text: 'language settings',
            recognizer: _tap,
            style: TextStyle(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const TextSpan(text: ' instead.'),
        ],
      ),
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// A labelled language picker row.
class LanguageRow extends StatelessWidget {
  const LanguageRow({
    super.key,
    required this.label,
    required this.languages,
    required this.lookup,
    required this.value,
    required this.onChanged,
    this.exclude = const {},
    this.running = const {},
  });

  final String label;
  final LanguageList languages;
  final LanguageLookup lookup;
  final String? value;
  final ValueChanged<String> onChanged;

  /// Languages left out of the choices.
  final Set<String> exclude;

  /// Languages marked as having a job running.
  final Set<String> running;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: .min,
      children: [
        Flexible(child: Text(label)),
        const SizedBox(width: 12),
        LanguageDropdown(
          languages: languages,
          lookup: lookup,
          value: value,
          onChanged: onChanged,
          exclude: exclude,
          running: running,
        ),
      ],
    );
  }
}

/// Shown where generated content is missing: the control to start generating
/// it, or the progress of a running job.
class JobPanel extends StatelessWidget {
  const JobPanel({
    super.key,
    required this.icon,
    required this.title,
    required this.actionLabel,
    required this.onStart,
    required this.job,
    this.note,
    this.options,
    this.secondary,
    this.outputRtl = false,
    this.showOutput,
  });

  final IconData icon;
  final String title;
  final String actionLabel;

  /// Starts the job. Null disables the button.
  final VoidCallback? onStart;

  /// The latest run, if any.
  final Job? job;

  /// Explains what the action does or what it is waiting on.
  final String? note;

  /// Extra controls shown above the button.
  final Widget? options;

  /// The label and action of a second button, before the main one.
  final (String, VoidCallback)? secondary;

  /// Whether the streamed output reads right to left.
  final bool outputRtl;

  /// The streamed output as shown, when it differs from what the model
  /// writes.
  final String Function(String output)? showOutput;

  @override
  Widget build(BuildContext context) {
    final job = this.job;
    if (job == null) return _idle(context, null);
    return ListenableBuilder(
      listenable: job,
      builder: (context, _) => job.state == JobState.running
          ? _running(context, job)
          : _idle(context, job),
    );
  }

  Widget _idle(BuildContext context, Job? ended) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: .min,
          children: [
            Icon(icon, size: 48, color: scheme.outline),
            const SizedBox(height: 12),
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 16),
            if (options != null) ...[options!, const SizedBox(height: 16)],
            if (note != null) ...[
              Text(
                note!,
                textAlign: .center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
            ],
            Wrap(
              alignment: .center,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (secondary case (final label, final onPressed))
                  OutlinedButton(onPressed: onPressed, child: Text(label)),
                FilledButton(onPressed: onStart, child: Text(actionLabel)),
              ],
            ),
            if (ended?.state == JobState.failed) ...[
              const SizedBox(height: 16),
              Text(
                ended!.error ?? 'Failed',
                textAlign: .center,
                style: TextStyle(color: scheme.error),
              ),
            ],
            if (ended?.state == JobState.cancelled) ...[
              const SizedBox(height: 16),
              Text(
                'Cancelled',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _running(BuildContext context, Job job) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          JobStatusLine(job),
          const SizedBox(height: 12),
          JobBar(job),
          const SizedBox(height: 12),
          Expanded(
            child: SingleChildScrollView(
              reverse: true,
              child: Align(
                alignment: outputRtl ? .topRight : .topLeft,
                child: Text(
                  showOutput?.call(outputTail(job.output.toString())) ??
                      outputTail(job.output.toString()),
                  textDirection: outputRtl ? .rtl : .ltr,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Center(
            child: OutlinedButton.icon(
              onPressed: job.cancel,
              icon: const Icon(Symbols.close),
              label: const Text('Cancel'),
            ),
          ),
        ],
      ),
    );
  }
}

/// How many characters of a running job's output its panel shows.
const _tailLength = 4000;

/// The end of [output] that a running job's panel shows: about the last
/// [_tailLength] characters, starting at a line break so no line is cut.
String outputTail(String output) {
  if (output.length <= _tailLength) return output;
  final from = output.indexOf('\n', output.length - _tailLength);
  return from < 0
      ? output.substring(output.length - _tailLength)
      : output.substring(from + 1);
}

/// Asks before replacing generated content. Resolves to true on confirm.
Future<bool> confirmRegenerate(
  BuildContext context, {
  required String what,
  Widget? options,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Regenerate $what?'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .start,
          children: [
            Text('The current $what is replaced when the new one finishes.'),
            if (options != null) ...[const SizedBox(height: 12), options],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Regenerate'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// Runs [task] behind a progress dialog titled [title] that cannot be
/// dismissed. [task] reports how far it has got as a fraction and a line of
/// text. [run] runs the job made of it, by default just [Job.run].
Future<T> runWithProgressDialog<T>(
  BuildContext context,
  String title,
  Future<T> Function(void Function(double fraction, String text) report) task, {
  Future<void> Function(Job job)? run,
}) async {
  final job = TaskJob(task);
  final navigator = Navigator.of(context, rootNavigator: true);
  final dialog = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(title),
        content: ListenableBuilder(
          listenable: job,
          builder: (context, _) => Column(
            mainAxisSize: .min,
            crossAxisAlignment: .start,
            children: [
              LinearProgressIndicator(value: job.progress ?? 0),
              const SizedBox(height: 12),
              Text(job.status),
            ],
          ),
        ),
      ),
    ),
  );
  unawaited(navigator.push(dialog));
  await (run?.call(job) ?? job.run());
  if (dialog.isActive) navigator.removeRoute(dialog);
  if (job.failure case (final error, final trace)) {
    Error.throwWithStackTrace(error, trace);
  }
  return job.result;
}

/// Passes byte counts to a progress dialog's [report] as a fraction and
/// the amounts.
ByteProgress bytesTo(void Function(double fraction, String text) report) =>
    (done, total) =>
        report(total == 0 ? 1 : done / total, formatBytesOf(done, total));

/// [job]'s status with how long it has run, and below it what the model is
/// thinking about while it thinks.
class JobStatusLine extends StatefulWidget {
  const JobStatusLine(this.job, {super.key});

  final Job job;

  @override
  State<JobStatusLine> createState() => _JobStatusLineState();
}

class _JobStatusLineState extends State<JobStatusLine> {
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final job = widget.job;
    final started = job.startedAt;
    final thought = job.thought;
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        Row(
          crossAxisAlignment: .baseline,
          textBaseline: .alphabetic,
          children: [
            Expanded(
              child: Text(job.status, style: theme.textTheme.titleSmall),
            ),
            if (started != null) ...[
              const SizedBox(width: 12),
              Text(
                formatClock(
                  DateTime.now().difference(started).inSeconds.toDouble(),
                ),
                style: theme.textTheme.titleSmall?.copyWith(
                  color: muted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
        if (thought != null) ...[
          const SizedBox(height: 4),
          Text(
            thought,
            maxLines: 1,
            overflow: .ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
        ],
      ],
    );
  }
}

/// Shows [job]'s status in a dialog with a Cancel button until it ends.
/// With [canHide], a Hide button and Back close the dialog while the job
/// runs on. With [showElapsed], it also shows how long the job has run.
Future<void> showJobProgress(
  BuildContext context,
  Job job, {
  required String title,
  bool canHide = false,
  bool showElapsed = false,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => PopScope(
      canPop: canHide,
      child: ListenableBuilder(
        listenable: job,
        builder: (context, _) {
          if (job.state != JobState.running) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (context.mounted) Navigator.pop(context);
            });
          }
          return AlertDialog(
            title: Text(title),
            content: Column(
              mainAxisSize: .min,
              crossAxisAlignment: .start,
              children: [
                JobBar(job),
                const SizedBox(height: 12),
                Text(job.status),
                if (showElapsed) ...[const SizedBox(height: 4), _Elapsed(job)],
              ],
            ),
            actions: [
              TextButton(onPressed: job.cancel, child: const Text('Cancel')),
              if (canHide)
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Hide'),
                ),
            ],
          );
        },
      ),
    ),
  );
}

class _Elapsed extends StatefulWidget {
  const _Elapsed(this.job);

  final Job job;

  @override
  State<_Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends State<_Elapsed> {
  late final Timer _tick = Timer.periodic(
    const Duration(seconds: 1),
    (_) => setState(() {}),
  );

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final started = widget.job.startedAt;
    final seconds = started == null
        ? 0.0
        : DateTime.now().difference(started).inSeconds.toDouble();
    return Text(
      'Running for ${formatClock(seconds)}',
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// A coloured heading above a group of controls or statements.
class SectionHeading extends StatelessWidget {
  const SectionHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}

/// One bulleted statement of what an operation will do.
class BulletLine extends StatelessWidget {
  const BulletLine(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      child: Row(
        crossAxisAlignment: .start,
        children: [
          const SizedBox(width: 16, child: Text('•')),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}

/// A thin row above generated content: what it is on the left, the actions
/// for it on the right.
class ActionStrip extends StatelessWidget {
  const ActionStrip({
    super.key,
    this.leading,
    this.info,
    required this.actions,
    this.below = const [],
    this.scrolledUnder = false,
  });

  /// A button before [info].
  final Widget? leading;
  final String? info;
  final List<Widget> actions;

  /// Bars shown under the row of actions, inside the strip's lower edge.
  final List<Widget> below;

  /// Whether content below has scrolled up under the strip, which then
  /// shows its lower edge.
  final bool scrolledUnder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final info = this.info;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: scrolledUnder
            ? scheme.surfaceContainer
            : scheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(
            color: scrolledUnder ? scheme.outlineVariant : Colors.transparent,
          ),
        ),
      ),
      child: Column(
        mainAxisSize: .min,
        crossAxisAlignment: .stretch,
        children: [
          Material(
            type: MaterialType.transparency,
            child: Padding(
              padding: EdgeInsets.only(
                left: leading == null ? 16 : 4,
                right: 4,
              ),
              child: Row(
                children: [
                  ?leading,
                  Expanded(
                    child: info == null
                        ? const SizedBox()
                        : Text(info, style: theme.textTheme.labelMedium),
                  ),
                  ...actions,
                ],
              ),
            ),
          ),
          ...below,
        ],
      ),
    );
  }
}

/// Says that [job], called [name], failed or was cancelled.
void showUnfinished(Job job, String name) => job.state == JobState.failed
    ? showFailure('$name failed', detail: job.error)
    : showNotice('$name cancelled');
