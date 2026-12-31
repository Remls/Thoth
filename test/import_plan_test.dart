import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/importing/import_plan.dart';
import 'package:thoth/importing/import_presets.dart';
import 'package:thoth/importing/import_sheet.dart';

void main() {
  List<String> steps(ImportPlan plan) => [for (final s in plan.steps) '$s'];

  test('nothing runs without a transcript', () {
    const plan = ImportPlan(
      lang: 'ja',
      translate: true,
      translateInto: ['dv'],
      summarize: true,
      summarizeIn: ['ja'],
    );
    expect(plan.isEmpty, isTrue);
    expect(plan.translations, isEmpty);
    expect(plan.summaryChoices, isEmpty);
    expect(lockedReason(plan, StepKind.transcribe), isNull);
    expect(lockedReason(plan, StepKind.translate), 'Turn on Transcribe first');
    expect(lockedReason(plan, StepKind.summarize), 'Turn on Transcribe first');
  });

  group('default languages', () {
    ImportPlan settle(ImportPlan plan, {String translateLang = 'en'}) =>
        plan.settled(
          transcribeLang: 'dv',
          translateLang: translateLang,
          translateLangFor: (spoken) => spoken != translateLang
              ? translateLang
              : spoken == 'en'
              ? 'dv'
              : 'en',
          listed: const {'dv', 'en', 'ja', 'ko'}.contains,
        );
    const followed = ImportPlan(
      transcribe: true,
      lang: settingsLang,
      translate: true,
      translateInto: [settingsLang],
      summarize: true,
      summarizeIn: [settingsLang],
    );

    test('are filled in', () {
      final plan = settle(followed);
      expect(plan.lang, 'dv');
      expect(plan.translations, ['en']);
      expect(plan.summaries, ['en']);
    });

    test('mix with fixed ones, each once', () {
      final plan = settle(
        followed.copyWith(translateInto: ['ko', settingsLang, 'en', 'xx']),
      );
      expect(plan.translateInto, ['ko', 'en']);
    });

    test('summarize in the spoken language without a translation', () {
      final plan = settle(followed.copyWith(translate: false));
      expect(plan.translations, isEmpty);
      expect(plan.summaries, ['dv']);
    });

    test('never translate into the spoken language', () {
      final plan = settle(followed.copyWith(lang: 'ja'), translateLang: 'ja');
      expect(plan.translations, ['en']);
      expect(plan.summaries, ['ja']);
    });

    test('stand in for a spoken language that left the list', () {
      expect(settle(followed.copyWith(lang: 'xx')).lang, 'dv');
    });
  });

  test('what transcribes is kept, and follows Settings when missing', () {
    const plan = ImportPlan(transcribe: true, transcribeWith: .local);
    final json = plan.toJson();
    expect(ImportPlan.fromJson(json), plan);
    expect(
      ImportPlan.fromJson({...json}..remove('transcribeWith')),
      plan.copyWith(transcribeWith: () => null),
    );
    expect(
      ImportPlan.fromJson({...json, 'transcribeWith': 'other'})!.transcribeWith,
      isNull,
    );
    expect(plan.copyWith(lang: 'ja').transcribeWith, plan.transcribeWith);
  });

  test('a step without its settings is locked with what it needs', () {
    const plan = ImportPlan(transcribe: true, lang: 'ja');
    const model = 'Choose a text model in Settings';
    expect(lockedReason(plan, .translate, text: model), model);
    expect(lockedReason(plan, .summarize, text: model), model);
    expect(
      lockedReason(plan.copyWith(transcribe: false), .translate, text: model),
      'Turn on Transcribe first',
    );
  });

  test('English is translated first from another language', () {
    const plan = ImportPlan(
      transcribe: true,
      lang: 'ja',
      translate: true,
      translateInto: ['dv', 'en'],
    );
    expect(plan.englishFirst, isTrue);
    expect(plan.translations, ['en', 'dv']);
    expect(steps(plan), ['transcribe:ja', 'translate:en', 'translate:dv']);
    expect(lockedReason(plan, StepKind.translate), isNull);

    const englishOnly = ImportPlan(
      transcribe: true,
      lang: 'ja',
      translate: true,
    );
    expect(englishOnly.translations, ['en']);
  });

  test('an English recording has no English translation', () {
    const plan = ImportPlan(
      transcribe: true,
      lang: 'en',
      translate: true,
      translateInto: ['en', 'ja'],
    );
    expect(plan.englishFirst, isFalse);
    expect(plan.translations, ['ja']);
    expect(steps(plan), ['transcribe:en', 'translate:ja']);

    const none = ImportPlan(transcribe: true, lang: 'en', translate: true);
    expect(none.translations, isEmpty);
    expect(steps(none), ['transcribe:en']);
  });

  test('summaries are only in the spoken or translated languages', () {
    const plan = ImportPlan(
      transcribe: true,
      lang: 'ja',
      translate: true,
      translateInto: ['dv'],
      summarize: true,
      summarizeIn: ['dv', 'fr', 'en'],
    );
    expect(plan.summaryChoices, ['ja', 'en', 'dv']);
    expect(steps(plan), [
      'transcribe:ja',
      'translate:en',
      'translate:dv',
      'summarize:en',
      'summarize:dv',
    ]);
    expect(steps(plan.copyWith(translate: false)), ['transcribe:ja']);
    expect(steps(plan.copyWith(summarize: false)), hasLength(3));
  });

  group('voice-overs', () {
    const plan = ImportPlan(
      transcribe: true,
      lang: 'ja',
      translate: true,
      translateInto: ['dv'],
      voiceOver: true,
      voiceOverIn: ['dv', 'ko', 'ja'],
      summarize: true,
      summarizeIn: ['ja'],
    );

    test('are only in translated languages, before the summaries', () {
      expect(steps(plan), [
        'transcribe:ja',
        'translate:en',
        'translate:dv',
        'voiceOver:dv',
        'summarize:ja',
      ]);
      expect(steps(plan.copyWith(translate: false)), [
        'transcribe:ja',
        'summarize:ja',
      ]);
    });

    test('need a translation', () {
      expect(lockedReason(plan, .voiceOver), isNull);
      expect(lockedReason(plan, .voiceOver, text: 'Add a key'), 'Add a key');
      expect(
        lockedReason(plan.copyWith(translate: false), .voiceOver),
        'Turn on Translate first',
      );
      expect(
        lockedReason(plan.copyWith(transcribe: false), .voiceOver),
        'Turn on Transcribe first',
      );
      const voice = PlanStep(StepKind.voiceOver, 'dv');
      expect(dependsOn(voice, const PlanStep(.transcribe, 'ja')), isTrue);
      expect(dependsOn(voice, const PlanStep(.translate, 'dv')), isTrue);
      expect(dependsOn(voice, const PlanStep(.translate, 'en')), isFalse);
      expect(dependsOn(const PlanStep(.summarize, 'dv'), voice), isFalse);
    });

    test('follow the default, or the language translated into last', () {
      List<String> followed(List<String> into) => plan
          .copyWith(translateInto: into, voiceOverIn: [settingsLang])
          .settled(
            transcribeLang: 'dv',
            translateLang: 'ko',
            translateLangFor: (_) => 'ko',
            listed: const {'dv', 'en', 'ja', 'ko'}.contains,
          )
          .voiceOvers;
      expect(followed(['ko', 'dv']), ['ko']);
      expect(followed(['dv']), ['dv']);
      expect(followed([]), ['en']);
    });
  });

  test('on-screen text comes after the transcript, and is stored', () {
    const plan = ImportPlan(
      transcribe: true,
      lang: 'ja',
      screenText: true,
      translate: true,
    );
    expect(plan.steps.map((step) => step.kind), [
      StepKind.transcribe,
      StepKind.screenText,
      StepKind.translate,
    ]);
    expect(ImportPlan.fromJson(plan.toJson()), plan);
    expect(
      ImportPlan.fromJson(const {'transcribe': true})!.screenText,
      isFalse,
    );
  });

  test('on-screen text alone is translated and summarized', () {
    const plan = ImportPlan(
      lang: 'en',
      screenText: true,
      translate: true,
      translateInto: [settingsLang, 'en'],
      voiceOver: true,
      voiceOverIn: ['ko'],
      summarize: true,
      summarizeIn: [settingsLang],
    );
    final settled = plan.settled(
      transcribeLang: 'dv',
      translateLang: 'ko',
      translateLangFor: (_) => 'ja',
      listed: (_) => true,
    );
    expect(steps(settled), [
      'screenText:en',
      'translate:ko',
      'translate:en',
      'summarize:ko',
    ]);
    expect(lockedReason(settled, StepKind.translate), isNull);
    expect(lockedReason(settled, StepKind.summarize), isNull);
    expect(
      lockedReason(settled, StepKind.voiceOver),
      'Turn on Transcribe first',
    );
    expect(planSummary(plan), 'Detect on-screen text, translate, summarize');
    expect(
      importButtonLabel(const ImportPlan(screenText: true)),
      'Import and detect on-screen text',
    );
  });

  test('a failed step takes the steps that need it', () {
    const transcribe = PlanStep(StepKind.transcribe, 'ja');
    const english = PlanStep(StepKind.translate, 'en');
    const dhivehi = PlanStep(StepKind.translate, 'dv');
    const summary = PlanStep(StepKind.summarize, 'en');
    expect(dependsOn(english, transcribe), isTrue);
    expect(dependsOn(summary, transcribe), isTrue);
    expect(dependsOn(summary, english), isTrue);
    expect(dependsOn(dhivehi, english), isFalse);
    expect(dependsOn(summary, dhivehi), isFalse);
    expect(dependsOn(dhivehi, summary), isFalse);
  });

  test('the import button says what will run', () {
    expect(importButtonLabel(const ImportPlan()), 'Import only');
    expect(
      importButtonLabel(const ImportPlan(transcribe: true)),
      'Import and transcribe',
    );
    expect(
      importButtonLabel(
        const ImportPlan(transcribe: true, lang: 'ja', translate: true),
      ),
      'Import and run 2 steps',
    );
  });
}
