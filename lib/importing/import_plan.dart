import 'dart:convert';

import '../languages/languages.dart';
import '../settings/settings.dart';

/// Stands in an [ImportPlan] for the default language in Settings.
const settingsLang = 'default';

enum StepKind {
  download,
  transcribe,
  screenText,
  translate,
  voiceOver,
  summarize,
}

/// One step of an import. [lang] is what it transcribes, or writes in.
class PlanStep {
  const PlanStep(this.kind, this.lang);

  final StepKind kind;
  final String lang;

  @override
  bool operator ==(Object other) =>
      other is PlanStep && other.kind == kind && other.lang == lang;

  @override
  int get hashCode => Object.hash(kind, lang);

  @override
  String toString() => '${kind.name}:$lang';
}

/// What to do with a recording once it is imported.
class ImportPlan {
  const ImportPlan({
    this.transcribe = false,
    this.lang = defaultLang,
    this.transcribeWith,
    this.context = '',
    this.screenText = false,
    this.translate = false,
    this.translateInto = const [],
    this.translateInstructions = '',
    this.voiceOver = false,
    this.voiceOverIn = const [],
    this.summarize = false,
    this.summarizeIn = const [],
    this.summaryInstructions = '',
  });

  final bool transcribe;

  final String lang;

  /// Null for the default in Settings.
  final TranscriptionProvider? transcribeWith;

  final String context;

  /// Whether the text shown in a video is found.
  final bool screenText;

  final bool translate;

  /// In the order chosen. English is added first when the recording is in
  /// another language.
  final List<String> translateInto;

  final String translateInstructions;

  final bool voiceOver;

  /// Those not in [translations] are left out.
  final List<String> voiceOverIn;

  final bool summarize;

  /// Those not in [summaryChoices] are left out.
  final List<String> summarizeIn;

  final String summaryInstructions;

  bool get isEmpty => steps.isEmpty;

  /// Whether it makes any text to translate or summarize.
  bool get makesText => transcribe || screenText;

  /// In the order they run. With a transcript, English is first when the
  /// recording is in another language, and the spoken language is left out.
  List<String> get translations {
    if (!makesText || !translate) return const [];
    if (!transcribe) return translateInto.toSet().toList();
    return {
      if (lang != englishLang) englishLang,
      for (final code in translateInto)
        if (code != lang) code,
    }.toList();
  }

  /// Whether English is translated into first whatever else is chosen.
  bool get englishFirst => transcribe && lang != englishLang;

  /// The spoken language and each language translated into.
  List<String> get summaryChoices =>
      transcribe ? [lang, ...translations] : const [];

  /// The steps in order. Steps without the text they need are left out.
  List<PlanStep> get steps {
    if (!makesText) return const [];
    return [
      if (transcribe) PlanStep(.transcribe, lang),
      if (screenText) PlanStep(.screenText, lang),
      for (final code in translations) PlanStep(.translate, code),
      if (voiceOver)
        for (final code in voiceOvers) PlanStep(.voiceOver, code),
      if (summarize)
        for (final code in summaries) PlanStep(.summarize, code),
    ];
  }

  /// This plan with each [settingsLang] replaced: by [transcribeLang] for the
  /// recording, [translateLangFor] it for the translation and voice-over, or
  /// the last language translated into, and [translateLang] for the summary, or
  /// the recording's own language without text in that one. Without a
  /// transcript the translation follows [translateLang] too. Languages that are
  /// not [listed] are left out.
  ImportPlan settled({
    required String transcribeLang,
    required String translateLang,
    required String Function(String spoken) translateLangFor,
    required bool Function(String code) listed,
  }) {
    List<String> known(List<String> codes, String followed) => {
      for (final code in codes)
        if (code == settingsLang) followed else if (listed(code)) code,
    }.toList();
    final spoken = listed(lang) ? lang : transcribeLang;
    final followed = transcribe ? translateLangFor(spoken) : translateLang;
    final plan = copyWith(
      lang: spoken,
      translateInto: known(translateInto, followed),
    );
    final translations = plan.translations;
    return plan.copyWith(
      voiceOverIn: known(
        voiceOverIn,
        translations.isEmpty || translations.contains(followed)
            ? followed
            : translations.last,
      ),
      summarizeIn: known(
        summarizeIn,
        !transcribe || plan.summaryChoices.contains(translateLang)
            ? translateLang
            : spoken,
      ),
    );
  }

  /// The languages in [summarizeIn] that can be written in: any without a
  /// transcript, else those there is text in.
  List<String> get summaries => transcribe
      ? [
          for (final code in summaryChoices)
            if (summarizeIn.contains(code)) code,
        ]
      : screenText
      ? summarizeIn
      : const [];

  /// The languages in [voiceOverIn] that are translated into.
  List<String> get voiceOvers => [
    for (final code in transcribe ? translations : const <String>[])
      if (voiceOverIn.contains(code)) code,
  ];

  /// The plan in [json], or null when it is not one.
  static ImportPlan? fromJson(Object? json) {
    if (json is! Map) return null;
    List<String> codes(Object? list) => [
      if (list is List)
        for (final code in list)
          if (code is String) code,
    ];
    String text(Object? value) => value is String ? value : '';
    final lang = json['lang'];
    return ImportPlan(
      transcribe: json['transcribe'] == true,
      lang: lang is String ? lang : defaultLang,
      transcribeWith: TranscriptionProvider.named(json['transcribeWith']),
      context: text(json['context']),
      screenText: json['screenText'] == true,
      translate: json['translate'] == true,
      translateInto: codes(json['translateInto']),
      translateInstructions: text(json['translateInstructions']),
      voiceOver: json['voiceOver'] == true,
      voiceOverIn: codes(json['voiceOverIn']),
      summarize: json['summarize'] == true,
      summarizeIn: codes(json['summarizeIn']),
      summaryInstructions: text(json['summaryInstructions']),
    );
  }

  Map<String, Object?> toJson() => {
    'transcribe': transcribe,
    'lang': lang,
    'transcribeWith': transcribeWith?.name,
    'context': context,
    'screenText': screenText,
    'translate': translate,
    'translateInto': translateInto,
    'translateInstructions': translateInstructions,
    'voiceOver': voiceOver,
    'voiceOverIn': voiceOverIn,
    'summarize': summarize,
    'summarizeIn': summarizeIn,
    'summaryInstructions': summaryInstructions,
  };

  @override
  bool operator ==(Object other) =>
      other is ImportPlan && jsonEncode(toJson()) == jsonEncode(other.toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;

  /// [transcribeWith] is a function, since null is a value of its own.
  ImportPlan copyWith({
    bool? transcribe,
    String? lang,
    TranscriptionProvider? Function()? transcribeWith,
    String? context,
    bool? screenText,
    bool? translate,
    List<String>? translateInto,
    String? translateInstructions,
    bool? voiceOver,
    List<String>? voiceOverIn,
    bool? summarize,
    List<String>? summarizeIn,
    String? summaryInstructions,
  }) => ImportPlan(
    transcribe: transcribe ?? this.transcribe,
    lang: lang ?? this.lang,
    transcribeWith: transcribeWith == null
        ? this.transcribeWith
        : transcribeWith(),
    context: context ?? this.context,
    screenText: screenText ?? this.screenText,
    translate: translate ?? this.translate,
    translateInto: translateInto ?? this.translateInto,
    translateInstructions: translateInstructions ?? this.translateInstructions,
    voiceOver: voiceOver ?? this.voiceOver,
    voiceOverIn: voiceOverIn ?? this.voiceOverIn,
    summarize: summarize ?? this.summarize,
    summarizeIn: summarizeIn ?? this.summarizeIn,
    summaryInstructions: summaryInstructions ?? this.summaryInstructions,
  );
}

/// Why [kind] cannot be switched on in [plan], or null. [text] is what the text
/// model still needs in Settings.
String? lockedReason(ImportPlan plan, StepKind kind, {String? text}) =>
    switch (kind) {
      .download || .transcribe => null,
      .voiceOver when plan.transcribe && plan.translations.isEmpty =>
        text ?? 'Turn on Translate first',
      .screenText => text,
      .voiceOver => plan.transcribe ? text : 'Turn on Transcribe first',
      .translate ||
      .summarize => plan.makesText ? text : 'Turn on Transcribe first',
    };

/// Whether [step] cannot run without what [failed] would have made.
bool dependsOn(PlanStep step, PlanStep failed) => switch (failed.kind) {
  .download => true,
  .transcribe => step.kind != .transcribe && step.kind != .screenText,
  .translate =>
    (step.kind == .voiceOver || step.kind == .summarize) &&
        step.lang == failed.lang,
  .screenText || .voiceOver || .summarize => false,
};
