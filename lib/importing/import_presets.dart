import 'dart:convert';

import 'package:path/path.dart' as p;

import '../settings/settings.dart';
import 'import_plan.dart';
import 'video_quality.dart';

/// Import settings saved under a [name].
class ImportPreset {
  const ImportPreset({
    required this.name,
    this.folder,
    this.plan = const ImportPlan(),
    this.quality,
  });

  final String name;

  /// The name of the library folder to import into, which may not exist, or
  /// null for no folder.
  final String? folder;

  /// The steps to run. Its languages can be [settingsLang].
  final ImportPlan plan;

  /// The quality of downloads, or null for the default in Settings.
  final VideoQuality? quality;

  /// The preset read from [json], called [name] when given, or null when it
  /// is not one. A folder name that cannot be used reads as no folder.
  static ImportPreset? fromJson(Object? json, {String? name}) {
    if (json is! Map) return null;
    final plan = ImportPlan.fromJson(json['plan']);
    final called = name ?? json['name'];
    if (plan == null || called is! String || called.trim().isEmpty) return null;
    final folder = json['folder'];
    final quality = json['quality'];
    return ImportPreset(
      name: called,
      folder: folder is String && _isFolderName(folder) ? folder : null,
      plan: plan,
      quality: quality is Map ? readQuality(quality) : null,
    );
  }

  static bool _isFolderName(String name) =>
      name.isNotEmpty && !name.startsWith('.') && p.basename(name) == name;

  Map<String, Object?> toJson() => {'name': name, ..._choices};

  Map<String, Object?> get _choices => {
    'folder': folder,
    'plan': plan.toJson(),
    'quality': switch (quality) {
      null => null,
      final quality => qualityJson(quality),
    },
  };

  ImportPreset copyWith({String? name, ImportPlan? plan}) => ImportPreset(
    name: name ?? this.name,
    folder: folder,
    plan: plan ?? this.plan,
    quality: quality,
  );

  ImportPreset withFolder(String? folder) =>
      ImportPreset(name: name, folder: folder, plan: plan, quality: quality);

  ImportPreset withQuality(VideoQuality? quality) =>
      ImportPreset(name: name, folder: folder, plan: plan, quality: quality);

  /// Whether [other] holds the same settings, whatever it is called.
  bool sameAs(ImportPreset other) =>
      jsonEncode(_choices) == jsonEncode(other._choices);

  /// Whether this is called [other], ignoring case.
  bool isCalled(String other) =>
      name.toLowerCase() == other.trim().toLowerCase();
}

/// The preset that is part of the app and follows Settings throughout.
const builtInPreset = ImportPreset(
  name: 'Built-in',
  plan: ImportPlan(
    transcribe: true,
    lang: settingsLang,
    translateInto: [settingsLang],
    voiceOverIn: [settingsLang],
    summarizeIn: [settingsLang],
  ),
);

/// The steps [plan] has on, as one line.
String planSummary(ImportPlan plan) {
  if (!plan.transcribe) return 'Import only';
  return [
    'Transcribe',
    if (plan.translate) 'translate',
    if (plan.translate && plan.voiceOver) 'voice-over',
    if (plan.summarize) 'summarize',
  ].join(', ');
}

/// The import presets kept in [settings]. One preset is always starred: the
/// one imports start with.
class ImportPresets {
  const ImportPresets(this.settings);

  final Settings settings;

  /// The stored presets in no order, and the name of the starred one, or
  /// null for [builtInPreset].
  ({List<ImportPreset> presets, String? starred}) _read() {
    Object? decode(String? json) {
      if (json == null) return null;
      try {
        return jsonDecode(json);
      } on FormatException {
        return null;
      }
    }

    final stored = settings.importPresets;
    if (stored == null) {
      final saved = ImportPreset.fromJson(
        decode(settings.importSettings),
        name: 'Saved settings',
      );
      return (presets: [?saved], starred: null);
    }
    final map = decode(stored);
    if (map is! Map) return (presets: const [], starred: null);
    final starred = map['starred'];
    return (
      presets: [
        if (map['presets'] case final List<Object?> list)
          for (final item in list) ?ImportPreset.fromJson(item),
      ],
      starred: starred is String ? starred : null,
    );
  }

  Future<void> _write(List<ImportPreset> presets, String? starred) =>
      settings.setImportPresets(
        jsonEncode({
          'starred': starred,
          'presets': [for (final preset in presets) preset.toJson()],
        }),
      );

  /// The user's presets by name, without [builtInPreset].
  List<ImportPreset> get all =>
      [..._read().presets]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// The preset imports start with.
  ImportPreset get starred {
    final (:presets, :starred) = _read();
    if (starred == null) return builtInPreset;
    return presets.where((preset) => preset.isCalled(starred)).firstOrNull ??
        builtInPreset;
  }

  /// The user's preset called [name], if any.
  ImportPreset? called(String name) =>
      _read().presets.where((preset) => preset.isCalled(name)).firstOrNull;

  /// Why a preset cannot be called [name], or null when it can.
  static String? nameProblem(String name) {
    if (name.trim().isEmpty) return 'Enter a name';
    return builtInPreset.isCalled(name)
        ? 'The built-in preset has that name'
        : null;
  }

  /// Stores [preset] in place of any with its name, and of the one called
  /// [replacing] when given. The star moves with a new name.
  Future<void> put(ImportPreset preset, {String? replacing}) {
    final (:presets, :starred) = _read();
    final old = replacing ?? preset.name;
    return _write(
      [
        for (final other in presets)
          if (!other.isCalled(preset.name) && !other.isCalled(old)) other,
        preset,
      ],
      starred != null && preset.copyWith(name: old).isCalled(starred)
          ? preset.name
          : starred,
    );
  }

  /// Makes [preset] the one imports start with.
  Future<void> star(ImportPreset preset) => _write(
    _read().presets,
    preset.isCalled(builtInPreset.name) ? null : preset.name,
  );

  /// Deletes [preset]. The star goes to [builtInPreset] when it had it.
  Future<void> remove(ImportPreset preset) {
    final (:presets, :starred) = _read();
    return _write([
      for (final other in presets)
        if (!other.isCalled(preset.name)) other,
    ], starred != null && preset.isCalled(starred) ? null : starred);
  }

  /// Points the presets that use the folder called [from] at [to].
  Future<void> folderRenamed(String from, String to) async {
    final (:presets, :starred) = _read();
    if (!presets.any((preset) => preset.folder == from)) return;
    await _write([
      for (final preset in presets)
        preset.folder == from ? preset.withFolder(to) : preset,
    ], starred);
  }
}
