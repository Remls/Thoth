import 'package:material_ui/material_ui.dart';

import '../ai/prompts.dart';
import '../languages/language_picker.dart';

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
