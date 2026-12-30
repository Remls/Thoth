import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/prompts.dart';
import 'package:thoth/settings.dart';
import 'package:thoth/video_quality.dart';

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
    await settings.setGeminiKey('one');
    expect(settings.voiceLimit('a'), isNull);
    await settings.setVoiceLimit('a', 100);
    await settings.setVoiceLimit('b', 50);
    await settings.setVoiceLimit('b', null);
    expect(settings.voiceLimit('a'), 100);
    expect(settings.voiceLimit('b'), isNull);

    await settings.setGeminiKey(' one ');
    expect(settings.voiceLimit('a'), 100);
    await settings.setGeminiKey('two');
    expect(settings.voiceLimit('a'), isNull);
  });

  test('the first load picks Gemini only when there is a key', () async {
    SharedPreferences.setMockInitialValues({});
    var prefs = await SharedPreferences.getInstance();
    final secrets = MemorySecretStore();
    var settings = await Settings.load(prefs, secrets);
    expect(settings.transcriptionProvider, TranscriptionProvider.local);
    await settings.setGeminiKey('key');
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

    await settings.setGeminiKey('  secret ');
    await settings.setGeminiModel(' model-x ');
    await settings.setVoiceModel(' voice-x ', name: 'Voice X');
    await settings.setTextProvider(TextProvider.anthropic);
    expect(settings.textProvider, TextProvider.gemini);
    await settings.setAnthropicKey('claude-key');
    await settings.setAnthropicModel('claude-model', name: 'Claude Model');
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
    expect(reloaded.anthropicModelName, 'Claude Model');
    expect(reloaded.themeMode, ThemeMode.dark);
    expect(reloaded.wallpaperColors, isFalse);
    expect(reloaded.transcribeLang, 'ko');
    expect(prefs.getKeys().any((k) => prefs.get(k) == 'secret'), isFalse);

    await reloaded.setGeminiModel('');
    expect(reloaded.geminiModel, 'gemini-3.8-flash');

    await reloaded.setAnthropicKey('');
    expect(reloaded.textProvider, TextProvider.gemini);

    await reloaded.setGeminiKey('');
    expect(secrets.values, isEmpty);
  });

  test('ChatGPT is chosen only once it has a key and a model', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final secrets = MemorySecretStore();
    final settings = await Settings.load(prefs, secrets);

    await settings.setTextProvider(TextProvider.openai);
    expect(settings.ready(TextProvider.openai), isFalse);
    expect(settings.textProvider, TextProvider.gemini);
    await settings.setOpenAIKey(' openai-key ');
    expect(settings.textProvider, TextProvider.gemini);
    await settings.setOpenAIModel('gpt-5-mini');
    expect(settings.textProvider, TextProvider.openai);
    expect(settings.openaiModelName, 'GPT-5 Mini');

    final reloaded = await Settings.load(prefs, secrets);
    expect(reloaded.openaiKey, 'openai-key');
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
}
