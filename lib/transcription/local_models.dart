import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../jobs/job.dart';
import '../ui/progress_text.dart';

/// The revision of TinyASR's models that [localModels] lists.
const _revision = '0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239';

/// A gzipped file of TinyASR's, by its [name] without ".gz".
class ModelFile {
  const ModelFile(this.name, {required this.bytes, required this.sha256});

  final String name;

  /// The size of the download.
  final int bytes;

  /// The checksum of the download.
  final String sha256;

  Uri get url => Uri.https(
    'huggingface.co',
    '/TelegramMessenger/TinyASR/resolve/$_revision/models/$name.gz',
  );

  /// The name the unpacked file is kept under, different for each version.
  String get savedName => '${sha256.substring(0, 8)}-$name';
}

/// A TinyASR speech recognition model.
class LocalModel extends ModelFile {
  const LocalModel(
    this.id,
    this.title,
    this.languages, {
    required super.bytes,
    required super.sha256,
  }) : super('$id.tzf');

  final String id;

  /// The names of the languages it transcribes.
  final String title;

  /// The codes of the languages it transcribes.
  final Set<String> languages;
}

/// Finds where speech starts and stops, for every [LocalModel].
const speechFinder = ModelFile(
  'silero_vad.onnx',
  bytes: 1936861,
  sha256: '4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13',
);

/// Every model there is, the preferred one for a language first.
const localModels = [
  LocalModel(
    'en-es-it-pt',
    'English, Spanish, Italian, Portuguese',
    {'en', 'es', 'it', 'pt'},
    bytes: 32201841,
    sha256: '7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20',
  ),
  LocalModel(
    'ar',
    'Arabic',
    {'ar'},
    bytes: 31288180,
    sha256: 'ab77dcb6a17fd2b4b0d0ecf1534f6b1147ab28dbabcd6e5a4c4340bdd5eeb4e3',
  ),
  LocalModel(
    'zh',
    'Chinese',
    {'zh'},
    bytes: 37248428,
    sha256: '533cd1ccf30fc6f4e0308dfa81f80f0323bacc51a927c1850a24e7a8e176bb59',
  ),
  LocalModel(
    'yue',
    'Cantonese',
    {'yue'},
    bytes: 39728127,
    sha256: '8e7cce5aed5c546930259bb7f0eb5073b72194c2a403775b5b30e00c32fec29e',
  ),
  LocalModel(
    'ja',
    'Japanese',
    {'ja'},
    bytes: 38764152,
    sha256: 'a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7',
  ),
  LocalModel(
    'ko',
    'Korean',
    {'ko'},
    bytes: 37771646,
    sha256: '90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0',
  ),
  LocalModel(
    'fr-de',
    'French, German',
    {'fr', 'de'},
    bytes: 32274593,
    sha256: 'bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226',
  ),
  LocalModel(
    'hi-mr-ur',
    'Hindi, Marathi, Urdu',
    {'hi', 'mr', 'ur'},
    bytes: 31845582,
    sha256: 'e3e961db0dfb0fc7508b70015280a1e7aae97d5a458840ca08b7d475e59a94ed',
  ),
  LocalModel(
    'id-ms',
    'Indonesian, Malay',
    {'id', 'ms'},
    bytes: 31307736,
    sha256: '5f4dc3a9a59b4ffbac3dfcef3cbd487c1859cb3967f38c1400e7a85230ae7eac',
  ),
  LocalModel(
    'en-ru-uk',
    'Russian, Ukrainian, English',
    {'ru', 'uk', 'en'},
    bytes: 33400935,
    sha256: '5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53',
  ),
  LocalModel(
    'am',
    'Amharic',
    {'am'},
    bytes: 36730123,
    sha256: '51a75b6df8bdc1b1d220015c5a9849499dfe63b8e1c59b7e9d4fa5777f6bb827',
  ),
  LocalModel(
    'be',
    'Belarusian',
    {'be'},
    bytes: 36771925,
    sha256: '550c75a2e67f7d9a8f9a294a30d174ea3d4e6823035ce7905581f034c406f744',
  ),
  LocalModel(
    'bg-sr-hr-bs-sl-mk',
    'Bulgarian, Serbian, Croatian, Bosnian, Slovenian, Macedonian',
    {'bg', 'sr', 'hr', 'bs', 'sl', 'mk'},
    bytes: 36792910,
    sha256: '5a0818f88129b4ca15a6e5684901329a056661d9b8b8025d69ac8bb242d9d189',
  ),
  LocalModel(
    'bn',
    'Bengali',
    {'bn'},
    bytes: 35834382,
    sha256: 'acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791',
  ),
  LocalModel(
    'el',
    'Greek',
    {'el'},
    bytes: 35845004,
    sha256: 'd3f8672c1908d2bcc34c92ee33b32ea89deea0c0e94559b923d5b4a7f3cc2361',
  ),
  LocalModel(
    'en-km',
    'Khmer, English',
    {'km', 'en'},
    bytes: 30127841,
    sha256: '3c967ecf85208ef859f8610084df306b844f01a82f072aeda1413f960774d590',
  ),
  LocalModel(
    'fa',
    'Persian',
    {'fa'},
    bytes: 35815690,
    sha256: '88dce8f9af55e337f325834222808017fe5764a35e5a8ac52375b4779808e71f',
  ),
  LocalModel(
    'gu-bn-pa-si-or-as',
    'Gujarati, Punjabi, Sinhala, Odia, Assamese, Bengali',
    {'gu', 'pa', 'si', 'or', 'as', 'bn'},
    bytes: 38290793,
    sha256: '5199fb8981ed019731d7baa1b078043607814b9c10ee76f0ef741a4583d9c83d',
  ),
  LocalModel(
    'he',
    'Hebrew',
    {'he'},
    bytes: 37799563,
    sha256: 'dcda824d137c690816796803af6dfccaab82beb3a1d9387e446803b12aa2d365',
  ),
  LocalModel(
    'hu-fi-et',
    'Hungarian, Finnish, Estonian',
    {'hu', 'fi', 'et'},
    bytes: 37774766,
    sha256: '1a9748a89206e1dd0d34111d36e9c26e6ce81118da9258287601adcaaebca353',
  ),
  LocalModel(
    'ka-hy',
    'Georgian, Armenian',
    {'ka', 'hy'},
    bytes: 36813389,
    sha256: '28977ea8f4dae34968e1bc8f717dc8c34773fdbad97e5991c4fa369e22e5d73b',
  ),
  LocalModel(
    'kk-ky',
    'Kazakh, Kyrgyz',
    {'kk', 'ky'},
    bytes: 37766858,
    sha256: '9af0bc3bb49824d7c5e02a9f81118b19d5d8984af75479a8ab18e8e0ccc7bd12',
  ),
  LocalModel(
    'ku',
    'Kurdish',
    {'ku', 'ckb'},
    bytes: 36787158,
    sha256: '142e1985f19571e75761fecd7d40d27d67f6c21090e4245cdebbb28205b08ae8',
  ),
  LocalModel(
    'lt-lv',
    'Lithuanian, Latvian',
    {'lt', 'lv'},
    bytes: 36807639,
    sha256: '908d833e27a77289c20ff114b9567e45836d33eb7b79af037df649906b7d6991',
  ),
  LocalModel(
    'mn',
    'Mongolian',
    {'mn'},
    bytes: 36715471,
    sha256: '4ad0c074a4996f2e7de27a96504b5967fb53dc218b1c701c7c7b34d87f50f295',
  ),
  LocalModel(
    'my',
    'Burmese',
    {'my'},
    bytes: 35838550,
    sha256: 'd0deec7b8c745e5f66424c3b98e745d300b0c5f881372a040216dfcbdffda7ce',
  ),
  LocalModel(
    'nl-sv-no-da-is-af',
    'Dutch, Swedish, Norwegian, Danish, Icelandic, Afrikaans',
    {'nl', 'sv', 'no', 'nb', 'nn', 'da', 'is', 'af'},
    bytes: 38278216,
    sha256: 'f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234',
  ),
  LocalModel(
    'pl-cs-sk',
    'Polish, Czech, Slovak',
    {'pl', 'cs', 'sk'},
    bytes: 31813763,
    sha256: '66ecf9a7b787e9dc77e8b1eb56357e38f309101ea8c531825b34961f8da891fd',
  ),
  LocalModel(
    'ro-sq',
    'Romanian, Albanian',
    {'ro', 'sq'},
    bytes: 36809390,
    sha256: '3ded1e7a2330cf38ebabbf1521d90f91ab6f3c32fbf01be009910fc190546d91',
  ),
  LocalModel(
    'ta-te-kn-ml',
    'Tamil, Telugu, Kannada, Malayalam',
    {'ta', 'te', 'kn', 'ml'},
    bytes: 38749394,
    sha256: '650a602c38c3472f0edc7aed79419fa059dc1b8887dc2e49e2333503add04853',
  ),
  LocalModel(
    'tg',
    'Tajik',
    {'tg'},
    bytes: 36742394,
    sha256: '362f72d70df36b7c7dfeb78b440165d2c3035468dcb39eed0997aa371ebe2f69',
  ),
  LocalModel(
    'th-lo',
    'Thai, Lao',
    {'th', 'lo'},
    bytes: 36804870,
    sha256: '0293cfe94a3a344c308365e348570427d6436f7bcc737da961d69eedc4c2b7d8',
  ),
  LocalModel(
    'tk',
    'Turkmen',
    {'tk'},
    bytes: 36778359,
    sha256: '17c8a03f92f6a80f3d20536fea81b685b8fe801f7b2226c767cf0f27fb27c967',
  ),
  LocalModel(
    'tr-az',
    'Turkish, Azerbaijani',
    {'tr', 'az'},
    bytes: 31313496,
    sha256: '8c24de3262e4615cb0734a32be7ebf9e48eaddf60d9a9bfd4f95d16bb0691a78',
  ),
  LocalModel(
    'tt-ba',
    'Tatar, Bashkir',
    {'tt', 'ba'},
    bytes: 37754681,
    sha256: '3417ec872ce7cd9fff0935534a01d788d05b66d5c3e1b6c84f2b46d020442052',
  ),
  LocalModel(
    'uz',
    'Uzbek',
    {'uz'},
    bytes: 34192838,
    sha256: '28593eb4d94907077162a508c3953913e25ee1ae7e1c49888812e86e4a955546',
  ),
  LocalModel(
    'vi',
    'Vietnamese',
    {'vi'},
    bytes: 36794068,
    sha256: '57435cb0ccc03aabd571b15fe550dcb5474f7abc75d4e7f541aaa7d5cf6d25fe',
  ),
];

class LocalModelException implements Exception {
  const LocalModelException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The TinyASR models downloaded into [dir].
class LocalModelStore extends ChangeNotifier {
  LocalModelStore({
    this.dir,
    this.client = http.Client.new,
    this.models = localModels,
    this.finder = speechFinder,
  });

  final Directory? dir;

  /// Makes the HTTP clients for downloading models.
  final http.Client Function() client;
  final List<LocalModel> models;
  final ModelFile finder;

  final _running = <LocalModel, _Download>{};
  Future<void>? _finderDownload;

  /// Where [file] is kept, unpacked.
  File fileOf(ModelFile file) => File(p.join(dir!.path, file.savedName));
  File _part(ModelFile file) => File('${fileOf(file).path}.part');

  bool has(LocalModel model) => dir != null && fileOf(model).existsSync();

  List<LocalModel> get downloaded => models.where(has).toList();

  bool isDownloading(LocalModel model) => _running.containsKey(model);

  /// The bytes of [model] received so far, by a download that is running or
  /// one that stopped early.
  int received(LocalModel model) {
    if (_running[model] case final running?) return running.received;
    if (dir == null) return 0;
    final part = _part(model);
    return part.existsSync() ? part.lengthSync() : 0;
  }

  /// The model that transcribes [language]: a downloaded one if there is one,
  /// else the preferred one. Null when no model does.
  LocalModel? modelFor(String language) {
    final able = models.where((m) => m.languages.contains(language));
    return able.where(has).firstOrNull ?? able.firstOrNull;
  }

  /// Downloads [model], from where an earlier download stopped, or joins the
  /// download that is running. Resolves to whether it was downloaded, false
  /// when it was cancelled.
  Future<bool> download(LocalModel model) {
    if (_running[model] case final running?) return running.result;
    if (dir == null || has(model)) return Future.value(has(model));
    final run = _running[model] = _Download(client(), received(model));
    return run.result = _download(model, run);
  }

  Future<bool> _download(LocalModel model, _Download run) async {
    final throttle = Throttle();
    notifyListeners();
    try {
      await Future.any([_finderDownload ??= _fetchFinder(), run.stopped]);
      if (run.cancelled) return false;
      await _fetch(
        model,
        run.client,
        onReceived: (bytes) {
          run.received = bytes;
          if (throttle.ready || bytes == model.bytes) notifyListeners();
        },
        isCancelled: () => run.cancelled,
      );
      if (run.cancelled) {
        _delete(fileOf(model));
        return false;
      }
      return true;
    } catch (_) {
      if (run.cancelled) return false;
      rethrow;
    } finally {
      run.client.close();
      if (run.cancelled) _delete(_part(model));
      _running.remove(model);
      notifyListeners();
    }
  }

  Future<void> _fetchFinder() async {
    final client = this.client();
    try {
      await _fetch(finder, client);
    } finally {
      client.close();
      _finderDownload = null;
    }
  }

  /// Stops downloading [model] and drops what was received.
  void cancel(LocalModel model) {
    final run = _running[model];
    if (run == null) return;
    run.stop();
  }

  void delete(LocalModel model) {
    if (dir == null) return;
    _delete(fileOf(model));
    notifyListeners();
  }

  void _delete(File file) {
    if (file.existsSync()) file.deleteSync();
  }

  Future<void> _fetch(
    ModelFile file,
    http.Client client, {
    void Function(int received)? onReceived,
    bool Function()? isCancelled,
  }) async {
    final target = fileOf(file);
    if (target.existsSync()) return;
    final part = _part(file);
    part.parent.createSync(recursive: true);
    var done = part.existsSync() ? part.lengthSync() : 0;
    if (done > file.bytes) {
      part.deleteSync();
      done = 0;
    }
    if (done < file.bytes) {
      final request = http.Request('GET', file.url);
      if (done > 0) request.headers['Range'] = 'bytes=$done-';
      final response = await client.send(request);
      if (response.statusCode != 200 && response.statusCode != 206) {
        throw LocalModelException('HTTP ${response.statusCode}');
      }
      final resumed = response.statusCode == 206;
      if (!resumed) done = 0;
      final out = await part.open(mode: resumed ? .append : .write);
      try {
        await for (final chunk in response.stream) {
          await out.writeFrom(chunk);
          done += chunk.length;
          onReceived?.call(done);
        }
      } finally {
        await out.close();
      }
      if (done < file.bytes) {
        throw const LocalModelException('The download stopped early.');
      }
    }
    if (isCancelled?.call() ?? false) return;
    await _unpackApart(part.path, target.path, file.sha256);
  }
}

class _Download {
  _Download(this.client, this.received);

  final http.Client client;
  int received;
  late final Future<bool> result;
  final _stopped = Completer<void>();

  /// Completes when the download is cancelled.
  Future<void> get stopped => _stopped.future;
  bool get cancelled => _stopped.isCompleted;

  void stop() {
    if (!cancelled) _stopped.complete();
    client.close();
  }
}

/// Downloads [model] into [store].
class ModelDownloadJob extends Job {
  ModelDownloadJob(this.store, this.model) {
    onCancel = () => store.cancel(model);
  }

  final LocalModelStore store;
  final LocalModel model;

  void _update() {
    final received = store.received(model);
    setStatus(
      formatBytesOf(received, model.bytes),
      progress: received / model.bytes,
    );
  }

  @override
  Future<void> perform() async {
    store.addListener(_update);
    try {
      if (await store.download(model)) return;
      cancel();
      throw const JobFailure('cancelled');
    } finally {
      store.removeListener(_update);
    }
  }
}

Future<void> _unpackApart(String from, String to, String checksum) =>
    Isolate.run(() => _unpack(from, to, checksum));

/// Unpacks the gzipped file at [from] into [to] and deletes it. Throws when
/// its SHA-256 is not [checksum].
Future<void> _unpack(String from, String to, String checksum) async {
  final part = File(from);
  if ('${await sha256.bind(part.openRead()).first}' != checksum) {
    part.deleteSync();
    throw const LocalModelException('The download was damaged.');
  }
  final unpacked = File('$to.tmp');
  await part.openRead().transform(gzip.decoder).pipe(unpacked.openWrite());
  unpacked.renameSync(to);
  part.deleteSync();
}
