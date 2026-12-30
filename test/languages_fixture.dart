import 'package:thoth/languages/languages.dart';

Language shipped(String code) =>
    defaultLanguages.firstWhere((l) => l.code == code);
