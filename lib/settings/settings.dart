import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/model_names.dart';
import '../ai/text_provider.dart';
import '../importing/video_quality.dart';
import '../languages/languages.dart';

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

const defaultVoiceModel = 'gemini-3.8-flash-lite-tts';

const _voiceModelPref = 'voiceModel';
const _voiceModelNamePref = 'voiceModelName';
const _voiceLimitPref = 'voiceLimit.';
const _textProviderPref = 'textProvider';
const _screenTextProviderPref = 'screenTextProvider';
const _transcriptionProviderPref = 'transcriptionProvider';
const _themePref = 'theme';
const _transcribeLangPref = 'transcribeLang';
const _translateLangPref = 'translateLang';
const _wallpaperColorsPref = 'wallpaperColors';
const _readingsPref = 'readings';
const _screenTranslationsPref = 'screen_translations';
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
  Settings._(this._prefs, this._secrets, this._keys);

  static Future<Settings> load(
    SharedPreferences prefs,
    SecretStore secrets,
  ) async {
    final keys = {
      for (final provider in TextProvider.values)
        provider: await secrets.read(_keyName(provider)) ?? '',
    };
    if (!prefs.containsKey(_transcriptionProviderPref)) {
      final TranscriptionProvider first = keys[TextProvider.gemini]!.isEmpty
          ? .local
          : .gemini;
      await prefs.setString(_transcriptionProviderPref, first.name);
    }
    return Settings._(prefs, secrets, keys);
  }

  final SharedPreferences _prefs;
  final SecretStore _secrets;
  final Map<TextProvider, String> _keys;

  static String _keyName(TextProvider provider) => '${provider.name}ApiKey';
  static String _modelPref(TextProvider provider) => '${provider.name}Model';
  static String _modelNamePref(TextProvider provider) =>
      '${provider.name}ModelName';

  String key(TextProvider provider) => _keys[provider]!;

  /// Empty when none is chosen, except that Gemini has [defaultGeminiModel].
  String model(TextProvider provider) {
    final chosen = _prefs.getString(_modelPref(provider)) ?? '';
    return chosen.isEmpty && provider == .gemini ? defaultGeminiModel : chosen;
  }

  /// The chosen model's name, or one made from an id that was typed in.
  String modelName(TextProvider provider) {
    final name = _prefs.getString(_modelNamePref(provider)) ?? '';
    if (name.isNotEmpty) return name;
    final id = model(provider);
    return provider == .openai ? openAIModelName(id) : modelDisplayName(id);
  }

  String get geminiKey => key(.gemini);
  String get geminiModel => model(.gemini);

  /// [defaultVoiceModel] when none is chosen.
  String get voiceModel {
    final chosen = _prefs.getString(_voiceModelPref) ?? '';
    return chosen.isEmpty ? defaultVoiceModel : chosen;
  }

  /// The chosen model's name, or one made from an id that was typed in.
  String get voiceModelName {
    final name = _prefs.getString(_voiceModelNamePref) ?? '';
    return name.isEmpty ? modelDisplayName(voiceModel) : name;
  }

  /// The requests a day [model] was last known to take, or null when no limit
  /// is known.
  int? voiceLimit(String model) => _prefs.getInt('$_voiceLimitPref$model');

  /// Whether [provider] has a key and a model.
  bool ready(TextProvider provider) =>
      key(provider).isNotEmpty && model(provider).isNotEmpty;

  /// The provider for translations and summaries. Gemini when the chosen one is
  /// not [ready].
  TextProvider get textProvider => _readyProvider(_textProviderPref);

  /// The provider that reads the text shown in videos. [textProvider] until one
  /// is chosen, and Gemini when the chosen one is not [ready].
  TextProvider get screenTextProvider =>
      _prefs.containsKey(_screenTextProviderPref)
      ? _readyProvider(_screenTextProviderPref)
      : textProvider;

  TextProvider _readyProvider(String pref) {
    final name = _prefs.getString(pref);
    final chosen = TextProvider.values.firstWhere(
      (p) => p.name == name,
      orElse: () => TextProvider.gemini,
    );
    return chosen != TextProvider.gemini && !ready(chosen)
        ? TextProvider.gemini
        : chosen;
  }

  /// The default for transcriptions. The first [load] sets it to Gemini when
  /// there is a Gemini key, else to the local model.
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

  /// A language code.
  String get transcribeLang =>
      _prefs.getString(_transcribeLangPref) ?? defaultLang;

  /// A language code, for translations and summaries.
  String get translateLang =>
      _prefs.getString(_translateLangPref) ?? englishLang;

  bool get wallpaperColors => _prefs.getBool(_wallpaperColorsPref) ?? true;

  /// Whether a voice-over plays with the original sound quietly under it.
  bool get originalUnderneath =>
      _prefs.getBool(_originalUnderneathPref) ?? false;

  /// Whether transcripts show readings.
  bool get readings => _prefs.getBool(_readingsPref) ?? true;

  /// Whether translations of on-screen text show over the video.
  bool get screenTranslations =>
      _prefs.getBool(_screenTranslationsPref) ?? true;

  /// A new Gemini key forgets the voice-over limits of the old one.
  Future<void> setKey(TextProvider provider, String value) async {
    final key = value.trim();
    if (provider == .gemini && key != geminiKey) {
      for (final pref in _prefs.getKeys()) {
        if (pref.startsWith(_voiceLimitPref)) await _prefs.remove(pref);
      }
    }
    _keys[provider] = key;
    await _writeSecret(_keyName(provider), key);
  }

  Future<void> setModel(
    TextProvider provider,
    String value, {
    String name = '',
  }) async {
    await _prefs.setString(_modelNamePref(provider), name);
    await _setPref(_modelPref(provider), value.trim());
  }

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

  /// Null before the first check.
  DateTime? get updateChecked {
    final ms = _prefs.getInt(_updateCheckedPref);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setUpdateChecked(DateTime value) async {
    await _prefs.setInt(_updateCheckedPref, value.millisecondsSinceEpoch);
    notifyListeners();
  }

  /// When yt-dlp was last updated or found up to date, or null before that.
  DateTime? get ytdlpChecked {
    final ms = _prefs.getInt(_ytdlpCheckedPref);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setYtdlpChecked(DateTime value) =>
      _prefs.setInt(_ytdlpCheckedPref, value.millisecondsSinceEpoch);

  /// The sites signed in to, as JSON.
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

  /// As JSON, or null when none have been stored.
  String? get importPresets => _prefs.getString(_importPresetsPref);

  /// Stores the presets in place of [importSettings].
  Future<void> setImportPresets(String json) async {
    await _prefs.setString(_importPresetsPref, json);
    await _prefs.remove(_importSettingsPref);
    notifyListeners();
  }

  /// The import settings of versions without presets, as JSON, or null.
  String? get importSettings => _prefs.getString(_importSettingsPref);

  /// The stamp of the copied link last imported or turned down, or null.
  String? get copiedLinkSeen => _prefs.getString(_copiedLinkSeenPref);

  Future<void> setCopiedLinkSeen(String stamp) =>
      _prefs.setString(_copiedLinkSeenPref, stamp);

  /// The latest version the last check found, or null.
  String? get updateLatest => _prefs.getString(_updateLatestPref);

  Future<void> setUpdateLatest(String version) =>
      _setPref(_updateLatestPref, version);

  /// The version a notification last announced, or null.
  String? get updateNotified => _prefs.getString(_updateNotifiedPref);

  Future<void> setUpdateNotified(String version) =>
      _setPref(_updateNotifiedPref, version);

  Future<void> setTextProvider(TextProvider value) =>
      _setPref(_textProviderPref, value.name);

  Future<void> setScreenTextProvider(TextProvider value) =>
      _setPref(_screenTextProviderPref, value.name);

  Future<void> setTranscriptionProvider(TranscriptionProvider value) =>
      _setPref(_transcriptionProviderPref, value.name);

  Future<void> setThemeMode(ThemeMode value) =>
      _setPref(_themePref, value.name);

  Future<void> setWallpaperColors(bool value) async {
    await _prefs.setBool(_wallpaperColorsPref, value);
    notifyListeners();
  }

  /// The name of the subtitle size last chosen, or null.
  String? get subtitleSize => _prefs.getString(_subtitleSizePref);

  Future<void> setSubtitleSize(String name) =>
      _setPref(_subtitleSizePref, name);

  /// The name of the library's order, or null before one is chosen.
  String? get librarySort => _prefs.getString(_librarySortPref);

  /// Null before an order is chosen.
  bool? get librarySortAscending => _prefs.getBool(_librarySortAscendingPref);

  Future<void> setLibrarySort(String name, {required bool ascending}) async {
    await _prefs.setBool(_librarySortAscendingPref, ascending);
    await _setPref(_librarySortPref, name);
  }

  Future<void> setOriginalUnderneath(bool value) async {
    await _prefs.setBool(_originalUnderneathPref, value);
    notifyListeners();
  }

  Future<void> setScreenTranslations(bool value) async {
    await _prefs.setBool(_screenTranslationsPref, value);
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
