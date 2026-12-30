import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../ui/theme.dart';

/// The fonts bundled with the app.
const bundledFonts = {appFontFamily, 'Faruma'};

/// The weights downloaded for each font.
const downloadWeights = [400, 700];

/// Where a font stands.
enum FontState { bundled, missing, downloading, ready, failed }

/// Registers the font files of [family] with the engine.
typedef RegisterFont = Future<void> Function(String family, List<Uint8List>);

Future<void> _registerWithEngine(String family, List<Uint8List> files) {
  final loader = FontLoader(family);
  for (final bytes in files) {
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  return loader.load();
}

/// Fonts from Google Fonts, downloaded into [dir] the first time they are
/// needed and loaded under their family names. Without a [dir], fonts that
/// are not bundled stay missing.
class FontStore extends ChangeNotifier {
  FontStore({
    this.dir,
    this.client = http.Client.new,
    this._register = _registerWithEngine,
  });

  final Directory? dir;

  /// Makes the HTTP clients for downloading fonts.
  final http.Client Function() client;
  final RegisterFont _register;

  final _states = <String, FontState>{};
  final _progress = <String, (int, int)>{};
  final _running = <String, Future<void>>{};

  /// The names preview fonts are loaded under, by family and text, with
  /// null while one loads or when it failed.
  final _previews = <(String, String), String?>{};
  var _previewCount = 0;

  FontState stateOf(String family) => bundledFonts.contains(family)
      ? FontState.bundled
      : _states[family] ?? FontState.missing;

  /// The bytes of [family] received and expected while it downloads.
  (int, int)? progressOf(String family) => _progress[family];

  /// Loads each of [families] that is not bundled, from [dir] or else from
  /// Google Fonts. Fonts already loaded or loading are left alone.
  void fetch(Iterable<String> families) {
    for (final family in families) {
      if (stateOf(family) case FontState.missing || FontState.failed) {
        unawaited(_load(family));
      }
    }
  }

  /// The family to draw [text] in to show [family]: [family] itself when it
  /// is bundled or loaded, else a font from Google Fonts with only the
  /// characters of [text], once that has loaded. Null until then.
  String? previewOf(String family, String text) {
    if (stateOf(family) case FontState.bundled || FontState.ready) {
      return family;
    }
    final key = (family, text);
    if (_previews.containsKey(key)) return _previews[key];
    _previews[key] = null;
    if (dir != null) unawaited(_loadPreview(key));
    return null;
  }

  Future<void> _loadPreview((String, String) key) async {
    final (family, text) = key;
    final client = this.client();
    try {
      final urls = await fontUrls(client, family, text: text);
      final response = await client.get(urls.values.first);
      if (response.statusCode != 200) return;
      final name = 'Preview ${_previewCount++}: $family';
      await _register(name, [response.bodyBytes]);
      _previews[key] = name;
      notifyListeners();
    } catch (_) {
      return;
    } finally {
      client.close();
    }
  }

  /// Completes when [family] is loaded or has failed, starting it if needed.
  Future<void> ready(String family) {
    if (stateOf(family) case FontState.missing || FontState.failed) {
      return _load(family);
    }
    return _running[family] ?? Future.value();
  }

  Future<void> _load(String family) {
    final dir = this.dir;
    if (dir == null) return Future.value();
    return _running[family] ??= () async {
      try {
        final folder = Directory(p.join(dir.path, family));
        var files = _cached(folder);
        if (files == null) {
          _set(family, FontState.downloading);
          files = await _download(family, folder);
        }
        await _register(family, files);
        _set(family, FontState.ready);
      } catch (_) {
        _set(family, FontState.failed);
      } finally {
        _progress.remove(family);
        unawaited(_running.remove(family));
      }
    }();
  }

  void _set(String family, FontState state) {
    _states[family] = state;
    notifyListeners();
  }

  /// The font files in [folder], or null when there are none.
  List<Uint8List>? _cached(Directory folder) {
    if (!folder.existsSync()) return null;
    final files = [
      for (final f in folder.listSync().whereType<File>())
        if (f.path.endsWith('.ttf')) f.readAsBytesSync(),
    ];
    return files.isEmpty ? null : files;
  }

  Future<List<Uint8List>> _download(String family, Directory folder) async {
    final client = this.client();
    try {
      final urls = await fontUrls(client, family);
      final responses = await Future.wait([
        for (final url in urls.values) client.send(http.Request('GET', url)),
      ]);
      for (final r in responses) {
        if (r.statusCode != 200) throw HttpException('HTTP ${r.statusCode}');
      }
      final sizes = [for (final r in responses) r.contentLength];
      final total = sizes.contains(null)
          ? 0
          : sizes.fold(0, (sum, size) => sum + size!);
      var received = 0;
      final files = <Uint8List>[];
      for (final r in responses) {
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in r.stream) {
          bytes.add(chunk);
          received += chunk.length;
          _progress[family] = (received, total);
          notifyListeners();
        }
        files.add(bytes.takeBytes());
      }
      final tmp = Directory('${folder.path}.tmp');
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      tmp.createSync(recursive: true);
      for (final (i, weight) in urls.keys.indexed) {
        File(p.join(tmp.path, '$weight.ttf')).writeAsBytesSync(files[i]);
      }
      if (folder.existsSync()) folder.deleteSync(recursive: true);
      tmp.renameSync(folder.path);
      return files;
    } finally {
      client.close();
    }
  }
}

/// The TTF file of each weight of [family] in [downloadWeights], from the
/// Google Fonts CSS API. A family without those weights gives its default.
/// With [text], only its default weight, cut down to the characters of
/// [text].
Future<Map<int, Uri>> fontUrls(
  http.Client client,
  String family, {
  String? text,
}) async {
  Future<http.Response> css(String spec) => client.get(
    Uri.parse(
      'https://fonts.googleapis.com/css2?family=$spec'
      '${text == null ? '' : '&text=${Uri.encodeQueryComponent(text)}'}',
    ),
    headers: {'User-Agent': 'Thoth'},
  );
  final name = family.replaceAll(' ', '+');
  var response = await css(
    text == null ? '$name:wght@${downloadWeights.join(';')}' : name,
  );
  if (response.statusCode == 400) response = await css(name);
  if (response.statusCode != 200) {
    throw HttpException('HTTP ${response.statusCode}');
  }
  final urls = parseFontCss(response.body);
  if (urls.isEmpty) throw const FormatException('No fonts in the reply');
  return urls;
}

final _face = RegExp(r'@font-face\s*\{([^}]*)\}');
final _weight = RegExp(r'font-weight:\s*(\d+)');
final _style = RegExp(r'font-style:\s*(\w+)');
final _src = RegExp(r"src:\s*url\(([^)]+)\)\s*format\('truetype'\)");

/// The TrueType file of each upright weight in a Google Fonts stylesheet.
Map<int, Uri> parseFontCss(String css) => {
  for (final face in _face.allMatches(css))
    if (_style.firstMatch(face[1]!)?[1] != 'italic')
      if ((_weight.firstMatch(face[1]!)?[1], _src.firstMatch(face[1]!)?[1])
          case (final weight?, final src?))
        int.parse(weight): Uri.parse(src),
};
