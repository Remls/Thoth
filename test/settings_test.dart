import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/ai/prompts.dart';
import 'package:thoth/ai/text_generator.dart';
import 'package:thoth/ai/text_provider.dart';
import 'package:thoth/importing/video_quality.dart';
import 'package:thoth/settings/settings.dart';

import 'languages_fixture.dart';

class MemorySecretStore implements SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

void main() {
  test('voice limits are kept for each model until the key changes', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = await Settings.load(prefs, MemorySecretStore());
    await settings.setKey(.gemini, 'one');
    expect(settings.voiceLimit('a'), isNull);
    await settings.setVoiceLimit('a', 100);
    await settings.setVoiceLimit('b', 50);
    await settings.setVoiceLimit('b', null);
    expect(settings.voiceLimit('a'), 100);
    expect(settings.voiceLimit('b'), isNull);

    await settings.setKey(.gemini, ' one ');
    expect(settings.voiceLimit('a'), 100);
    await settings.setKey(.gemini, 'two');
    expect(settings.voiceLimit('a'), isNull);
  });

  test('the first load picks Gemini only when there is a key', () async {
    SharedPreferences.setMockInitialValues({});
    var prefs = await SharedPreferences.getInstance();
    final secrets = MemorySecretStore();
    var settings = await Settings.load(prefs, secrets);
    expect(settings.transcriptionProvider, TranscriptionProvider.local);
    await settings.setKey(.gemini, 'key');
    settings = await Settings.load(prefs, secrets);
    expect(settings.transcriptionProvider, TranscriptionProvider.local);

    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    settings = await Settings.load(prefs, secrets);
    expect(settings.transcriptionProvider, TranscriptionProvider.gemini);
    await settings.setTranscriptionProvider(TranscriptionProvider.local);
    settings = await Settings.load(prefs, secrets);
    expect(settings.transcriptionProvider, TranscriptionProvider.local);
  });

  test('settings start with defaults and persist changes', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final secrets = MemorySecretStore();

    final settings = await Settings.load(prefs, secrets);
    expect(settings.geminiKey, '');
    expect(settings.geminiModel, 'gemini-3.8-flash');
    expect(settings.transcriptionProvider, TranscriptionProvider.local);
    expect(settings.voiceModel, 'gemini-3.8-flash-lite-tts');
    expect(settings.voiceModelName, 'Gemini 3.8 Flash-Lite TTS');
    expect(settings.textProvider, TextProvider.gemini);
    expect(settings.themeMode, ThemeMode.system);
    expect(settings.wallpaperColors, isTrue);
    expect(settings.transcribeLang, 'dv');

    await settings.setKey(.gemini, '  secret ');
    await settings.setModel(.gemini, ' model-x ');
    await settings.setVoiceModel(' voice-x ', name: 'Voice X');
    await settings.setTextProvider(TextProvider.anthropic);
    expect(settings.textProvider, TextProvider.gemini);
    await settings.setKey(.anthropic, 'claude-key');
    await settings.setModel(.anthropic, 'claude-model', name: 'Claude Model');
    expect(settings.textProvider, TextProvider.anthropic);
    await settings.setThemeMode(ThemeMode.dark);
    await settings.setWallpaperColors(false);
    await settings.setTranscribeLang('ko');

    final reloaded = await Settings.load(prefs, secrets);
    expect(reloaded.geminiKey, 'secret');
    expect(reloaded.geminiModel, 'model-x');
    expect(reloaded.voiceModel, 'voice-x');
    expect(reloaded.voiceModelName, 'Voice X');
    expect(reloaded.textProvider, TextProvider.anthropic);
    expect(reloaded.modelName(.anthropic), 'Claude Model');
    expect(reloaded.themeMode, ThemeMode.dark);
    expect(reloaded.wallpaperColors, isFalse);
    expect(reloaded.transcribeLang, 'ko');
    expect(prefs.getKeys().any((k) => prefs.get(k) == 'secret'), isFalse);

    await reloaded.setModel(.gemini, '');
    expect(reloaded.geminiModel, 'gemini-3.8-flash');

    await reloaded.setKey(.anthropic, '');
    expect(reloaded.textProvider, TextProvider.gemini);

    await reloaded.setKey(.gemini, '');
    expect(secrets.values, isEmpty);
  });

  test('text in videos goes with translations until it has a choice', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final secrets = MemorySecretStore();
    final settings = await Settings.load(prefs, secrets);
    for (final provider in [TextProvider.anthropic, TextProvider.openai]) {
      await settings.setKey(provider, 'key');
      await settings.setModel(provider, 'model');
    }

    expect(settings.screenTextProvider, TextProvider.gemini);
    await settings.setTextProvider(.anthropic);
    expect(settings.screenTextProvider, TextProvider.anthropic);
    await settings.setScreenTextProvider(.openai);
    expect(settings.textProvider, TextProvider.anthropic);
    await settings.setTextProvider(.gemini);

    final reloaded = await Settings.load(prefs, secrets);
    expect(reloaded.screenTextProvider, TextProvider.openai);
    await reloaded.setKey(.openai, '');
    expect(reloaded.screenTextProvider, TextProvider.gemini);
  });

  test('ChatGPT is chosen only once it has a key and a model', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final secrets = MemorySecretStore();
    final settings = await Settings.load(prefs, secrets);

    await settings.setTextProvider(TextProvider.openai);
    expect(settings.ready(TextProvider.openai), isFalse);
    expect(settings.textProvider, TextProvider.gemini);
    await settings.setKey(.openai, ' openai-key ');
    expect(settings.textProvider, TextProvider.gemini);
    await settings.setModel(.openai, 'gpt-5-mini');
    expect(settings.textProvider, TextProvider.openai);
    expect(settings.modelName(.openai), 'GPT-5 Mini');

    final reloaded = await Settings.load(prefs, secrets);
    expect(reloaded.key(.openai), 'openai-key');
    expect(reloaded.textProvider, TextProvider.openai);
    expect(prefs.getKeys().any((k) => prefs.get(k) == 'openai-key'), isFalse);
  });

  test('the download quality starts at the default and is kept', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = await Settings.load(prefs, MemorySecretStore());
    expect(settings.downloadQuality, defaultQuality);
    const chosen = (choice: QualityChoice.sound, limitMb: 50);
    await settings.setDownloadQuality(chosen);
    final reloaded = await Settings.load(prefs, MemorySecretStore());
    expect(reloaded.downloadQuality, chosen);
    await prefs.setString('downloadQuality', 'not json');
    expect(settings.downloadQuality, defaultQuality);
  });

  test('transcription prompts match the fixtures', () {
    for (final lang in ['dv', 'ja', 'en']) {
      expect(
        buildTranscriptionPrompt(shipped(lang)),
        File('test/fixtures/prompt_$lang.txt').readAsStringSync(),
        reason: lang,
      );
    }
  });

  test('TextGenerator.fromSettings names the missing key', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await Settings.load(
      await SharedPreferences.getInstance(),
      MemorySecretStore(),
    );
    expect(TextGenerator.fromSettings(settings), (
      null,
      'Add a Gemini API key in Settings',
    ));
    for (final (provider, model) in [
      (TextProvider.gemini, defaultGeminiModel),
      (TextProvider.anthropic, 'claude-model'),
      (TextProvider.openai, 'gpt-model'),
    ]) {
      await settings.setKey(provider, '${provider.name}-key');
      if (provider != .gemini) await settings.setModel(provider, model);
      await settings.setTextProvider(provider);
      final (generator, problem) = TextGenerator.fromSettings(settings);
      expect(problem, isNull);
      expect(generator!.provider, provider);
      expect(generator.apiKey, '${provider.name}-key');
      expect(generator.model, model);
    }
    expect(
      TextProvider.anthropic.noKey,
      'Add an Anthropic API key in Settings',
    );
    expect(TextProvider.openai.noModel, 'Choose a ChatGPT model in Settings');
  });
}
