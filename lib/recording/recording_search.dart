import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// The search in the open recording: whether it is open, what it looks for
/// and which match is current.
class RecordingSearch extends ChangeNotifier {
  final field = TextEditingController();

  bool isOpen = false;

  /// Whether the field takes the keyboard when it opens.
  bool takesFocus = true;
  String query = '';
  int _index = 0;
  Timer? _debounce;

  /// Which of [count] matches is current, or 0 when there are none.
  int current(int count) => count == 0 ? 0 : _index.clamp(0, count - 1);

  void open() {
    isOpen = true;
    takesFocus = true;
    notifyListeners();
  }

  /// Opens the search on [text], at match [index].
  void openAt(String text, int index) {
    _debounce?.cancel();
    field.text = text;
    isOpen = true;
    takesFocus = false;
    query = text;
    _index = index;
    notifyListeners();
  }

  void close() {
    field.clear();
    isOpen = false;
    _setQuery('');
  }

  void _setQuery(String text) {
    _debounce?.cancel();
    query = text;
    _index = 0;
    notifyListeners();
  }

  void onChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => _setQuery(text));
  }

  /// Searches for [text], or moves on when it is already searched for.
  void onSubmitted(String text, int count) =>
      text != query ? _setQuery(text) : step(1, count);

  /// Moves [by] matches along the [count] there are, around the ends.
  void step(int by, int count) {
    if (count == 0) return;
    _index = (current(count) + by) % count;
    notifyListeners();
  }

  /// Goes back to the first match.
  void restart() => _index = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    field.dispose();
    super.dispose();
  }
}
