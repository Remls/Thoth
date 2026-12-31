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

  /// The library folder's name, which may not exist, or null for no folder.
  final String? folder;

  final ImportPlan plan;

  /// Null for the default in Settings.
  final VideoQuality? quality;

  /// The preset in [json], called [name] when given, or null when it is not
  /// one. A folder name that cannot be used reads as no folder.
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

  /// Whether [other] holds the same settings under any name.
  bool sameAs(ImportPreset other) =>
      jsonEncode(_choices) == jsonEncode(other._choices);

  /// Ignores case.
  bool isCalled(String other) =>
      name.toLowerCase() == other.trim().toLowerCase();
}

/// Follows Settings throughout. It is never stored.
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

String planSummary(ImportPlan plan) {
  if (!plan.transcribe && !plan.screenText) return 'Import only';
  final steps = [
    if (plan.transcribe) 'transcribe',
    if (plan.screenText) 'detect on-screen text',
    if (plan.translate) 'translate',
    if (plan.transcribe && plan.translate && plan.voiceOver) 'voice-over',
    if (plan.summarize) 'summarize',
  ].join(', ');
  return steps[0].toUpperCase() + steps.substring(1);
}

/// The import presets in [settings]. One is always starred: the one imports
/// start with.
class ImportPresets {
  const ImportPresets(this.settings);

  final Settings settings;

  /// [starred] is null for [builtInPreset].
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

  ImportPreset? called(String name) =>
      _read().presets.where((preset) => preset.isCalled(name)).firstOrNull;

  /// Why a preset cannot be called [name], or null.
  static String? nameProblem(String name) {
    if (name.trim().isEmpty) return 'Enter a name';
    return builtInPreset.isCalled(name)
        ? 'The built-in preset has that name'
        : null;
  }

  /// Stores [preset] in place of any with its name, and of [replacing]. The
  /// star moves with a new name.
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

  /// The star goes to [builtInPreset] when [preset] had it.
  Future<void> remove(ImportPreset preset) {
    final (:presets, :starred) = _read();
    return _write([
      for (final other in presets)
        if (!other.isCalled(preset.name)) other,
    ], starred != null && preset.isCalled(starred) ? null : starred);
  }

  /// Points presets that use the folder [from] at [to].
  Future<void> folderRenamed(String from, String to) async {
    final (:presets, :starred) = _read();
    if (!presets.any((preset) => preset.folder == from)) return;
    await _write([
      for (final preset in presets)
        preset.folder == from ? preset.withFolder(to) : preset,
    ], starred);
  }
}
