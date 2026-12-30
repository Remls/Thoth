import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoth/languages/font_runs.dart';
import 'package:thoth/languages/languages.dart';

Language shipped(String code) =>
    defaultLanguages.firstWhere((l) => l.code == code);

List<String> latin(String text) => [
  for (final (a, b) in latinRuns(text)) text.substring(a, b),
];

void main() {
  test('Latin stretches take the marks and spaces after them', () {
    expect(latin('ހަމަ meeting ބޭނުން؟!'), ['meeting ']);
    expect(latin('Okay, send it today.'), ['Okay, send it today.']);
    expect(latin('ބަޖެޓް budget, 15 ދުވަސް.'), ['budget, 15 ']);
    expect(latin('ބޭނުން؟!'), isEmpty);
  });

  test('marks at the start belong to the first letter', () {
    expect(latin('"Hello" ހަމަ'), ['"Hello" ']);
    expect(latin('15 ދުވަސް launch'), ['launch']);
  });

  test('emoji and digits stay with the letters around them', () {
    expect(latin('🎙 Host 2'), ['🎙 Host 2']);
  });

  test('languages in the app font keep one font', () {
    expect(latinRunsIn('Hello ހަމަ', shipped('en')), isEmpty);
    expect(latinRunsIn('Hello ހަމަ', null), isEmpty);
    expect(latinRunsIn('Hello ހަމަ', shipped('dv')), [(0, 6)]);
  });

  test('a span splits only the Latin stretches into the app font', () {
    final span = runSpan('ab cd', 10, [(8, 12), (14, 20)]) as TextSpan;
    expect(
      [for (final c in span.children!) (c as TextSpan).text],
      ['ab', ' c', 'd'],
    );
    expect((span.children![0] as TextSpan).style?.fontFamily, 'Noto Sans');
    expect((span.children![1] as TextSpan).style, isNull);
    final plain = runSpan('ab', 0, const []) as TextSpan;
    expect((plain.text, plain.children), ('ab', null));
  });
}
