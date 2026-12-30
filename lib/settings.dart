import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'languages.dart';
import 'model_names.dart';
import 'openai.dart';
import 'video_quality.dart';

/// Storage for API keys.
abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class KeystoreSecretStore implements SecretStore {
  const KeystoreSecretStore();

  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// The service that translates and summarizes.
enum TextProvider { gemini, anthropic, openai }

/// What transcribes recordings. Languages without a local model always use
/// Gemini.
enum TranscriptionProvider {
  local('Local model'),
  gemini('Gemini');

  const TranscriptionProvider(this.label);

  final String label;

  /// The provider called [name], or null when there is none.
  static TranscriptionProvider? named(Object? name) =>
      values.where((p) => p.name == name).firstOrNull;
}

const defaultGeminiModel = 'gemini-3.8-flash';
const defaultVoiceModel = 'gemini-3.8-flash-lite-tts';

const _geminiKeyName = 'geminiApiKey';
const _anthropicKeyName = 'anthropicApiKey';
const _openaiKeyName = 'openaiApiKey';
const _geminiModelPref = 'geminiModel';
const _anthropicModelPref = 'anthropicModel';
const _openaiModelPref = 'openaiModel';
const _geminiModelNamePref = 'geminiModelName';
const _voiceModelPref = 'voiceModel';
const _voiceModelNamePref = 'voiceModelName';
const _voiceLimitPref = 'voiceLimit.';
const _anthropicModelNamePref = 'anthropicModelName';
const _openaiModelNamePref = 'openaiModelName';
const _textProviderPref = 'textProvider';
const _transcriptionProviderPref = 'transcriptionProvider';
const _themePref = 'theme';
const _transcribeLangPref = 'transcribeLang';
const _translateLangPref = 'translateLang';
const _wallpaperColorsPref = 'wallpaperColors';
const _readingsPref = 'readings';
const _originalUnderneathPref = 'originalUnderneath';
const _subtitleSizePref = 'subtitleSize';
const _librarySortPref = 'librarySort';
const _librarySortAscendingPref = 'librarySortAscending';
const _updateCheckedPref = 'updateChecked';
const _updateLatestPref = 'updateLatest';
const _updateNotifiedPref = 'updateNotified';
const _ytdlpCheckedPref = 'ytdlpChecked';
const _cookieSitesPref = 'cookieSites';
const _downloadQualityPref = 'downloadQuality';
const _importSettingsPref = 'importSettings';
const _importPresetsPref = 'importPresets';
const _copiedLinkSeenPref = 'copiedLinkSeen';

class Settings extends ChangeNotifier {
  Settings._(
    this._prefs,
    this._secrets,
    this._geminiKey,
    this._anthropicKey,
    this._openaiKey,
  );

  static Future<Settings> load(
    SharedPreferences prefs,
    SecretStore secrets,
  ) async {
    final geminiKey = await secrets.read(_geminiKeyName) ?? '';
    if (!prefs.containsKey(_transcriptionProviderPref)) {
      final TranscriptionProvider first = geminiKey.isEmpty ? .local : .gemini;
      await prefs.setString(_transcriptionProviderPref, first.name);
    }
    return Settings._(
      prefs,
      secrets,
      geminiKey,
      await secrets.read(_anthropicKeyName) ?? '',
      await secrets.read(_openaiKeyName) ?? '',
    );
  }

  final SharedPreferences _prefs;
  final SecretStore _secrets;
  String _geminiKey;
  String _anthropicKey;
  String _openaiKey;

  String get geminiKey => _geminiKey;
  String get anthropicKey => _anthropicKey;
  String get openaiKey => _openaiKey;

  /// The transcription model. Falls back to [defaultGeminiModel] when none
  /// has been chosen.
  String get geminiModel {
    final chosen = _prefs.getString(_geminiModelPref) ?? '';
    return chosen.isEmpty ? defaultGeminiModel : chosen;
  }

  String get anthropicModel => _prefs.getString(_anthropicModelPref) ?? '';

  String get openaiModel => _prefs.getString(_openaiModelPref) ?? '';

  /// The name the chosen Gemini model shows people, or one made from its id
  /// when it was typed in.
  String get geminiModelName {
    final name = _prefs.getString(_geminiModelNamePref) ?? '';
    return name.isEmpty ? modelDisplayName(geminiModel) : name;
  }

  /// The Gemini model that speaks voice-overs. Falls back to
  /// [defaultVoiceModel] when none has been chosen.
  String get voiceModel {
    final chosen = _prefs.getString(_voiceModelPref) ?? '';
    return chosen.isEmpty ? defaultVoiceModel : chosen;
  }

  /// The name the chosen voice-over model shows people, or one made from its
  /// id when it was typed in.
  String get voiceModelName {
    final name = _prefs.getString(_voiceModelNamePref) ?? '';
    return name.isEmpty ? modelDisplayName(voiceModel) : name;
  }

  /// How many requests a day the voice-over model [model] was last known to
  /// take, or null when no limit is known.
  int? voiceLimit(String model) => _prefs.getInt('$_voiceLimitPref$model');

  /// The name the chosen Claude model shows people, or one made from its id
  /// when it was typed in.
  String get anthropicModelName {
    final name = _prefs.getString(_anthropicModelNamePref) ?? '';
    return name.isEmpty ? modelDisplayName(anthropicModel) : name;
  }

  /// The name the chosen ChatGPT model shows people, or one made from its
  /// id when it was typed in.
  String get openaiModelName {
    final name = _prefs.getString(_openaiModelNamePref) ?? '';
    return name.isEmpty ? openAIModelName(openaiModel) : name;
  }

  /// Whether [provider] has a key and a model.
  bool ready(TextProvider provider) => switch (provider) {
    TextProvider.gemini => geminiKey.isNotEmpty,
    TextProvider.anthropic =>
      anthropicKey.isNotEmpty && anthropicModel.isNotEmpty,
    TextProvider.openai => openaiKey.isNotEmpty && openaiModel.isNotEmpty,
  };

  /// The provider for translations and summaries: the chosen one, or Gemini
  /// when the chosen one is not [ready].
  TextProvider get textProvider {
    final name = _prefs.getString(_textProviderPref);
    final chosen = TextProvider.values.firstWhere(
      (p) => p.name == name,
      orElse: () => TextProvider.gemini,
    );
    return chosen != TextProvider.gemini && !ready(chosen)
        ? TextProvider.gemini
        : chosen;
  }

  /// What transcribes recordings unless another is chosen for one. The first
  /// [load] sets it to Gemini when there is a Gemini key, else to the local
  /// model.
  TranscriptionProvider get transcriptionProvider =>
      TranscriptionProvider.named(
        _prefs.getString(_transcriptionProviderPref),
      ) ??
      TranscriptionProvider.local;

  ThemeMode get themeMode {
    final name = _prefs.getString(_themePref);
    return ThemeMode.values.firstWhere(
      (m) => m.name == name,
      orElse: () => ThemeMode.system,
    );
  }

  /// The code of the language preselected for new transcriptions.
  String get transcribeLang =>
      _prefs.getString(_transcribeLangPref) ?? defaultLang;

  /// The code of the language preselected for new translations and
  /// summaries.
  String get translateLang =>
      _prefs.getString(_translateLangPref) ?? englishLang;

  /// Whether the theme takes its colors from the system wallpaper.
  bool get wallpaperColors => _prefs.getBool(_wallpaperColorsPref) ?? true;

  /// Whether a voice-over plays with the original sound quietly under it.
  bool get originalUnderneath =>
      _prefs.getBool(_originalUnderneathPref) ?? false;

  /// Whether transcripts show readings above kanji when they have them.
  bool get readings => _prefs.getBool(_readingsPref) ?? true;

  Future<void> setGeminiKey(String value) async {
    final key = value.trim();
    if (key != _geminiKey) {
      for (final pref in _prefs.getKeys()) {
        if (pref.startsWith(_voiceLimitPref)) await _prefs.remove(pref);
      }
    }
    _geminiKey = key;
    await _writeSecret(_geminiKeyName, _geminiKey);
  }

  Future<void> setAnthropicKey(String value) async {
    _anthropicKey = value.trim();
    await _writeSecret(_anthropicKeyName, _anthropicKey);
  }

  Future<void> setOpenAIKey(String value) async {
    _openaiKey = value.trim();
    await _writeSecret(_openaiKeyName, _openaiKey);
  }

  /// Chooses the Gemini model [value], shown as [name] when it has one.
  Future<void> setGeminiModel(String value, {String name = ''}) async {
    await _prefs.setString(_geminiModelNamePref, name);
    await _setPref(_geminiModelPref, value.trim());
  }

  /// Chooses the voice-over model [value], shown as [name] when it has one.
  Future<void> setVoiceModel(String value, {String name = ''}) async {
    await _prefs.setString(_voiceModelNamePref, name);
    await _setPref(_voiceModelPref, value.trim());
  }

  /// Remembers [limit] as the requests a day [model] takes, or forgets it
  /// when null.
  Future<void> setVoiceLimit(String model, int? limit) async {
    final key = '$_voiceLimitPref$model';
    if (limit == null) {
      await _prefs.remove(key);
    } else {
      await _prefs.setInt(key, limit);
    }
    notifyListeners();
  }

  /// Chooses the Claude model [value], shown as [name] when it has one.
  Future<void> setAnthropicModel(String value, {String name = ''}) async {
    await _prefs.setString(_anthropicModelNamePref, name);
    await _setPref(_anthropicModelPref, value.trim());
  }

  /// Chooses the ChatGPT model [value], shown as [name] when it has one.
  Future<void> setOpenAIModel(String value, {String name = ''}) async {
    await _prefs.setString(_openaiModelNamePref, name);
    await _setPref(_openaiModelPref, value.trim());
  }

  /// When the app last looked for a newer release, or null before it has.
  DateTime? get updateChecked {
    final ms = _prefs.getInt(_updateCheckedPref);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setUpdateChecked(DateTime value) async {
    await _prefs.setInt(_updateCheckedPref, value.millisecondsSinceEpoch);
    notifyListeners();
  }

  /// When the app last updated yt-dlp or found it up to date, or null before
  /// it has.
  DateTime? get ytdlpChecked {
    final ms = _prefs.getInt(_ytdlpCheckedPref);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setYtdlpChecked(DateTime value) =>
      _prefs.setInt(_ytdlpCheckedPref, value.millisecondsSinceEpoch);

  /// The sites signed in to for yt-dlp as JSON, or null when none.
  String? get cookieSites => _prefs.getString(_cookieSitesPref);

  Future<void> setCookieSites(String? json) async {
    await (json == null
        ? _prefs.remove(_cookieSitesPref)
        : _prefs.setString(_cookieSitesPref, json));
    notifyListeners();
  }

  /// The quality link imports start with.
  VideoQuality get downloadQuality {
    final json = _prefs.getString(_downloadQualityPref);
    if (json == null) return defaultQuality;
    try {
      return readQuality(jsonDecode(json));
    } on FormatException {
      return defaultQuality;
    }
  }

  Future<void> setDownloadQuality(VideoQuality value) async {
    await _prefs.setString(
      _downloadQualityPref,
      jsonEncode(qualityJson(value)),
    );
    notifyListeners();
  }

  /// The import presets as JSON, or null when none have been stored.
  String? get importPresets => _prefs.getString(_importPresetsPref);

  /// Stores the import presets in place of [importSettings].
  Future<void> setImportPresets(String json) async {
    await _prefs.setString(_importPresetsPref, json);
    await _prefs.remove(_importSettingsPref);
    notifyListeners();
  }

  /// The import settings saved by versions without presets, as JSON, or null
  /// when there are none.
  String? get importSettings => _prefs.getString(_importSettingsPref);

  /// What tells apart the copied link that was last imported or turned
  /// down, or null when there is none.
  String? get copiedLinkSeen => _prefs.getString(_copiedLinkSeenPref);

  Future<void> setCopiedLinkSeen(String stamp) =>
      _prefs.setString(_copiedLinkSeenPref, stamp);

  /// The version of the latest release the last check found, or null.
  String? get updateLatest => _prefs.getString(_updateLatestPref);

  Future<void> setUpdateLatest(String version) =>
      _setPref(_updateLatestPref, version);

  /// The version a notification last announced, or null.
  String? get updateNotified => _prefs.getString(_updateNotifiedPref);

  Future<void> setUpdateNotified(String version) =>
      _setPref(_updateNotifiedPref, version);

  Future<void> setTextProvider(TextProvider value) =>
      _setPref(_textProviderPref, value.name);

  Future<void> setTranscriptionProvider(TranscriptionProvider value) =>
      _setPref(_transcriptionProviderPref, value.name);

  Future<void> setThemeMode(ThemeMode value) =>
      _setPref(_themePref, value.name);

  Future<void> setWallpaperColors(bool value) async {
    await _prefs.setBool(_wallpaperColorsPref, value);
    notifyListeners();
  }

  /// The name of the subtitle size last chosen for a shared video, or null
  /// before one is chosen.
  String? get subtitleSize => _prefs.getString(_subtitleSizePref);

  Future<void> setSubtitleSize(String name) =>
      _setPref(_subtitleSizePref, name);

  /// The name of the order the library lists recordings in, or null before
  /// one is chosen.
  String? get librarySort => _prefs.getString(_librarySortPref);

  /// Whether the library lists recordings smallest first, or null before an
  /// order is chosen.
  bool? get librarySortAscending => _prefs.getBool(_librarySortAscendingPref);

  Future<void> setLibrarySort(String name, {required bool ascending}) async {
    await _prefs.setBool(_librarySortAscendingPref, ascending);
    await _setPref(_librarySortPref, name);
  }

  Future<void> setOriginalUnderneath(bool value) async {
    await _prefs.setBool(_originalUnderneathPref, value);
    notifyListeners();
  }

  Future<void> setReadings(bool value) async {
    await _prefs.setBool(_readingsPref, value);
    notifyListeners();
  }

  Future<void> setTranscribeLang(String code) =>
      _setPref(_transcribeLangPref, code);

  Future<void> setTranslateLang(String code) =>
      _setPref(_translateLangPref, code);

  Future<void> _setPref(String key, String value) async {
    await _prefs.setString(key, value);
    notifyListeners();
  }

  Future<void> _writeSecret(String key, String value) async {
    if (value.isEmpty) {
      await _secrets.delete(key);
    } else {
      await _secrets.write(key, value);
    }
    notifyListeners();
  }
}
