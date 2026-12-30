import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/on_screen_text/read_texts.dart';
import 'package:thoth/on_screen_text/rgb_picture.dart';
import 'package:thoth/on_screen_text/text_patch.dart';

const _width = 320, _height = 100;
const _box = Rectangle(40.0, 30.0, 200.0, 40.0);

/// Ten letters in [_box] made of squares, with [noise] over them. [changed]
/// has another square in its last letter, and [longer] one more letter.
TextPatch _patch({
  bool changed = false,
  bool longer = false,
  int noise = 0,
  Rectangle<double> box = _box,
}) {
  final bytes = Uint8List(_width * _height * 3)
    ..fillRange(0, _width * _height * 3, 60);
  void square(int left, int top) {
    for (var y = top; y < top + 8; y++) {
      for (var x = left; x < left + 8; x++) {
        bytes.fillRange((y * _width + x) * 3, (y * _width + x) * 3 + 3, 220);
      }
    }
  }

  final letters = Random(1);
  for (var letter = 0; letter < (longer ? 11 : 10); letter++) {
    for (var part = 0; part < 12; part++) {
      final on = letters.nextBool();
      if (on != (changed && letter == 9 && part == 5)) {
        square(42 + letter * 20 + part % 2 * 8, 32 + part ~/ 2 * 6);
      }
    }
  }
  final grain = Random(noise);
  for (var i = 0; i < bytes.length && noise > 0; i++) {
    bytes[i] += grain.nextInt(12);
  }
  return .of(RgbPicture(bytes, _width, _height), box, 36);
}

void main() {
  test('the same text is found again through noise and in a looser box', () {
    final looser = Rectangle(_box.left - 5, _box.top + 4, 208.0, 38.0);
    expect(_patch().isSameAs(_patch(noise: 1)), isTrue);
    expect(_patch(noise: 1).isSameAs(_patch(noise: 2, box: looser)), isTrue);
  });

  test('one letter that differs makes it another text', () {
    expect(_patch().isSameAs(_patch(changed: true)), isFalse);
    expect(_patch().isSameAs(_patch(longer: true)), isFalse);
  });

  test('text in another place is another text', () {
    final lower = Rectangle(_box.left, _box.top + 20, _box.width, _box.height);
    expect(_patch().isSameAs(_patch(box: lower)), isFalse);
  });

  test('a picture without letters is like nothing', () {
    final empty = TextPatch.of(
      RgbPicture(Uint8List(_width * _height * 3), _width, _height),
      _box,
      36,
    );
    expect(empty.isSameAs(empty), isFalse);
  });

  test('read texts come back from storage', () {
    final read = ReadTexts()..add([_patch()], 'Title');
    final stored = jsonDecode(jsonEncode(read.toJson())) as List;
    final loaded = ReadTexts.fromJson(stored);
    expect(loaded.of([_patch(noise: 1)]), 'Title');
    expect(loaded.of([_patch(changed: true)]), isNull);
    expect(loaded.of([_patch(), _patch(changed: true)]), isNull);
    expect(loaded.of(const []), isNull);
  });
}
