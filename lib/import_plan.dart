import 'dart:convert';

import 'languages.dart';
import 'settings.dart';

/// Stands in an [ImportPlan] for the default language in Settings.
const settingsLang = 'default';

/// What a step of an import does.
enum StepKind { download, transcribe, translate, voiceOver, summarize }

/// One step of an import: the download of a link, or a piece of model work
/// on the recording, a transcription in [lang], or a translation into, a
/// voice-over or a summary in it.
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

/// What to do with a recording once it is imported, as chosen in the import
/// sheet.
class ImportPlan {
  const ImportPlan({
    this.transcribe = false,
    this.lang = defaultLang,
    this.transcribeWith,
    this.context = '',
    this.translate = false,
    this.translateInto = const [],
    this.translateInstructions = '',
    this.voiceOver = false,
    this.voiceOverIn = const [],
    this.summarize = false,
    this.summarizeIn = const [],
    this.summaryInstructions = '',
  });

  /// Whether to transcribe the recording, in [lang].
  final bool transcribe;

  /// The language spoken in the recording.
  final String lang;

  /// What transcribes the recording, or null for the default in Settings.
  final TranscriptionProvider? transcribeWith;

  /// The user's note about the recording, saved with it.
  final String context;

  /// Whether to translate the transcript.
  final bool translate;

  /// The languages chosen to translate into, in the order chosen. English
  /// is added ahead of them when the recording is in another language.
  final List<String> translateInto;

  /// The user's notes for these translations.
  final String translateInstructions;

  /// Whether to read translations aloud.
  final bool voiceOver;

  /// The languages chosen for voice-overs. Those not in [translations] are
  /// left out.
  final List<String> voiceOverIn;

  /// Whether to summarize the recording.
  final bool summarize;

  /// The languages chosen to summarize in. Those not in [summaryChoices]
  /// are left out.
  final List<String> summarizeIn;

  /// The user's notes for these summaries.
  final String summaryInstructions;

  /// Whether nothing runs after the import.
  bool get isEmpty => steps.isEmpty;

  /// The languages the recording is translated into, in the order the
  /// translations run: English first when the recording is in another
  /// language. Never the spoken language itself.
  List<String> get translations {
    if (!transcribe || !translate) return const [];
    return {
      if (lang != englishLang) englishLang,
      for (final code in translateInto)
        if (code != lang) code,
    }.toList();
  }

  /// Whether English is translated into first whatever else is chosen.
  bool get englishFirst => lang != englishLang;

  /// The languages a summary can be written in: the spoken language and
  /// each language translated into.
  List<String> get summaryChoices =>
      transcribe ? [lang, ...translations] : const [];

  /// The steps to run, in order. A translation needs the transcript, a
  /// voice-over needs the translation in its language, and a summary needs the
  /// transcript or the translation in its language, so steps without what they
  /// need are left out.
  List<PlanStep> get steps {
    if (!transcribe) return const [];
    return [
      PlanStep(.transcribe, lang),
      for (final code in translations) PlanStep(.translate, code),
      if (voiceOver)
        for (final code in voiceOvers) PlanStep(.voiceOver, code),
      if (summarize)
        for (final code in summaries) PlanStep(.summarize, code),
    ];
  }

  /// This plan with languages to run it in. Each [settingsLang] becomes the
  /// default: [transcribeLang] for the recording, [translateLangFor] it for
  /// the translation and the voice-over, or the last language translated
  /// into when that one is not, and [translateLang] for the summary, or the
  /// recording's own language when there is no text in that one. Languages
  /// that are not [listed] are left out.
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
    final plan = copyWith(
      lang: spoken,
      translateInto: known(translateInto, translateLangFor(spoken)),
    );
    final followed = translateLangFor(spoken);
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
        plan.summaryChoices.contains(translateLang) ? translateLang : spoken,
      ),
    );
  }

  /// The languages chosen to summarize in that there is text in.
  List<String> get summaries => [
    for (final code in summaryChoices)
      if (summarizeIn.contains(code)) code,
  ];

  /// The languages chosen for voice-overs that are translated into.
  List<String> get voiceOvers => [
    for (final code in translations)
      if (voiceOverIn.contains(code)) code,
  ];

  /// The plan read from [json], or null when it is not a plan. Language
  /// codes are kept as they are.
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

  /// This plan with other values. [transcribeWith] is a function, since null
  /// is a value of its own.
  ImportPlan copyWith({
    bool? transcribe,
    String? lang,
    TranscriptionProvider? Function()? transcribeWith,
    String? context,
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

/// Why [kind] cannot be switched on in [plan], or null when it can.
/// [transcription] and [text] are what transcription and the text model
/// still need in Settings, when they need anything.
String? lockedReason(
  ImportPlan plan,
  StepKind kind, {
  String? transcription,
  String? text,
}) => switch (kind) {
  .download => null,
  .transcribe => transcription,
  .voiceOver when plan.transcribe && plan.translations.isEmpty =>
    text ?? 'Turn on Translate first',
  .translate ||
  .voiceOver ||
  .summarize => plan.transcribe ? text : 'Turn on Transcribe first',
};

/// Whether [step] cannot run once [failed] has not: any other step after a
/// failed transcription, or a voice-over or summary in the language of a
/// failed translation. Other translations still run, from the transcript.
bool dependsOn(PlanStep step, PlanStep failed) => switch (failed.kind) {
  .download => true,
  .transcribe => step.kind != .transcribe,
  .translate =>
    (step.kind == .voiceOver || step.kind == .summarize) &&
        step.lang == failed.lang,
  .voiceOver || .summarize => false,
};
