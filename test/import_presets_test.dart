import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/importing/import_plan.dart';
import 'package:thoth/importing/import_presets.dart';
import 'package:thoth/importing/video_quality.dart';
import 'package:thoth/settings/settings.dart';

import 'settings_test.dart' show MemorySecretStore;

void main() {
  const plan = ImportPlan(
    transcribe: true,
    lang: 'ja',
    context: 'A talk',
    translate: true,
    translateInto: ['ko', settingsLang],
    translateInstructions: 'Keep names',
    voiceOver: true,
    voiceOverIn: ['ko'],
    summarize: true,
    summarizeIn: ['en'],
    summaryInstructions: 'Short',
  );
  const sound = (choice: QualityChoice.sound, limitMb: 50);
  const full = ImportPreset(
    name: 'Talks',
    folder: 'set',
    plan: plan,
    quality: sound,
  );

  Future<Settings> load([Map<String, Object> values = const {}]) async {
    SharedPreferences.setMockInitialValues(values);
    final prefs = await SharedPreferences.getInstance();
    return Settings.load(prefs, MemorySecretStore());
  }

  test('a preset reads back, and junk reads as none', () {
    final read = ImportPreset.fromJson(jsonDecode(jsonEncode(full.toJson())))!;
    expect(read.name, 'Talks');
    expect(read.sameAs(full), isTrue);
    expect(read.plan, plan);
    expect(read.quality, sound);
    for (final junk in [
      null,
      <Object?>[],
      {'name': 'A'},
      {'name': ' ', 'plan': plan.toJson()},
    ]) {
      expect(ImportPreset.fromJson(junk), isNull, reason: '$junk');
    }
    for (final folder in ['', '.trash', '../x', 'a/b', 3]) {
      final json = {...full.toJson(), 'folder': folder};
      expect(ImportPreset.fromJson(json)!.folder, isNull, reason: '$folder');
    }
  });

  test('a preset from before voice-overs has them off', () {
    final json = jsonDecode(jsonEncode(full.toJson())) as Map<String, Object?>;
    (json['plan']! as Map).removeWhere((key, _) => '$key'.startsWith('voice'));
    final read = ImportPreset.fromJson(json)!.plan;
    expect(read, plan.copyWith(voiceOver: false, voiceOverIn: []));
    expect(planSummary(read), 'Transcribe, translate, summarize');
    expect(planSummary(plan), 'Transcribe, translate, voice-over, summarize');
    expect(builtInPreset.plan.voiceOver, isFalse);
  });

  test('presets are listed by name, and one name is kept once', () async {
    final presets = ImportPresets(await load());
    expect(presets.all, isEmpty);
    expect(presets.starred, same(builtInPreset));
    for (final name in ['b', 'C', 'a', 'B']) {
      await presets.put(full.copyWith(name: name));
    }
    expect([for (final preset in presets.all) preset.name], ['a', 'B', 'C']);
  });

  test('names that cannot be used say why', () {
    expect(ImportPresets.nameProblem(' '), 'Enter a name');
    expect(ImportPresets.nameProblem('built-in '), isNotNull);
    expect(ImportPresets.nameProblem('Talks'), isNull);
  });

  test('settings saved before presets become one', () async {
    final old = jsonEncode({
      'folder': 'set',
      'plan': plan.toJson(),
      'quality': qualityJson(sound),
    });
    final settings = await load({'importSettings': old});
    final presets = ImportPresets(settings);
    expect(presets.all.single.name, 'Saved settings');
    expect(presets.all.single.sameAs(full), isTrue);
    expect(presets.starred, same(builtInPreset));

    await presets.put(full);
    expect(settings.importSettings, isNull);
    expect(
      [for (final preset in presets.all) preset.name],
      ['Saved settings', 'Talks'],
    );
  });

  test('junk in storage reads as no presets', () async {
    for (final junk in ['not json', '[]', '{"presets": 3}']) {
      final presets = ImportPresets(await load({'importPresets': junk}));
      expect(presets.all, isEmpty, reason: junk);
      expect(presets.starred, same(builtInPreset), reason: junk);
    }
  });

  test('the star follows a rename and returns to built-in', () async {
    final presets = ImportPresets(await load());
    await presets.put(full);
    await presets.put(full.copyWith(name: 'Other'));
    await presets.star(full);
    expect(presets.starred.name, 'Talks');

    await presets.put(full.copyWith(name: 'Lectures'), replacing: 'Talks');
    expect([for (final x in presets.all) x.name], ['Lectures', 'Other']);
    expect(presets.starred.name, 'Lectures');

    await presets.remove(presets.called('Other')!);
    expect(presets.starred.name, 'Lectures');
    await presets.remove(presets.starred);
    expect(presets.all, isEmpty);
    expect(presets.starred, same(builtInPreset));

    await presets.put(full);
    await presets.star(full);
    await presets.star(builtInPreset);
    expect(presets.starred, same(builtInPreset));
  });

  test('presets follow a renamed folder', () async {
    final presets = ImportPresets(await load());
    await presets.put(full);
    await presets.put(full.copyWith(name: 'Other').withFolder('kept'));
    await presets.folderRenamed('set', 'moved');
    expect(presets.called('Talks')!.folder, 'moved');
    expect(presets.called('Other')!.folder, 'kept');
  });
}
