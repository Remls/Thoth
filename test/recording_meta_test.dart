import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:thoth/library/library.dart';
import 'package:thoth/library/notes.dart';
import 'package:thoth/library/recording_meta.dart';

void main() {
  late Directory root;
  late Library library;
  late File recording;

  File metaFile() => library.sidecarFile(recording, Sidecar.metadata);

  void writeRaw(Object content) {
    metaFile()
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content is String ? content : jsonEncode(content));
  }

  RecordingMeta read() => readMeta(library, recording);

  setUp(() {
    root = Directory.systemTemp.createTempSync('recording_meta_test');
    library = Library(root);
    recording = File(p.join(root.path, 'a.mp3'))..writeAsStringSync('x');
  });

  tearDown(() => root.deleteSync(recursive: true));

  void expectDefaults(RecordingMeta meta) {
    expect(meta.version, metaVersion);
    expect(meta.lang, isNull);
    expect(meta.context, '');
    expect(meta.speakerNames, isEmpty);
    expect(meta.speakerOverrides, isEmpty);
    expect(meta.notes, isEmpty);
    expect(meta.tracks, isEmpty);
    expect(meta.unknown, isEmpty);
    expect(meta.isEmpty, isTrue);
  }

  test('a missing file reads as the defaults', () {
    expectDefaults(read());
  });

  test('a missing sidecar folder reads as the defaults', () {
    expect(library.sidecarDir(recording).existsSync(), isFalse);
    expectDefaults(read());
  });

  for (final (name, content) in [
    ('empty', ''),
    ('not JSON', '{"lang": "ja",'),
    ('a list', '[1, 2]'),
    ('a string', '"ja"'),
    ('null', 'null'),
  ]) {
    test('a file that is $name reads as the defaults', () {
      writeRaw(content);
      expectDefaults(read());
    });
  }

  test('a file that is not UTF-8 reads as the defaults', () {
    metaFile()
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync([0x7b, 0xff, 0xfe, 0x7d]);
    expectDefaults(read());
  });

  test('reads every key', () {
    writeRaw({
      'version': 1,
      'lang': 'ja',
      'context': '  A talk  ',
      'speakerNames': {'1': 'Host'},
      'speakerOverrides': {'3:0': '2'},
      'notes': [
        {'id': 'b', 'time': 20, 'text': 'later'},
        {'id': 'a', 'time': 1.5, 'text': 'first', 'image': 'a.jpg'},
      ],
    });
    final meta = read();
    expect(meta.lang, 'ja');
    expect(meta.context, 'A talk');
    expect(meta.speakerNames, {'1': 'Host'});
    expect(meta.speakerOverrides, {'3:0': '2'});
    expect([for (final n in meta.notes) n.id], ['a', 'b']);
    expect(meta.notes.first.time, 1.5);
    expect(meta.notes.first.image, 'a.jpg');
    expect(meta.unknown, isEmpty);
  });

  test('name suggestions round-trip and bad ones are dropped', () {
    writeRaw({
      'nameSuggestions': {
        '1': {
          'name': ' A ',
          'confidence': 'sure',
          'reason': 'r',
          'time': 4.256,
        },
        '2': {'name': 'B', 'confidence': 'odd'},
        '3': {'name': ''},
        '4': 'C',
      },
      'nameHintHidden': true,
    });
    final meta = read();
    expect(meta.nameSuggestions.keys, ['1', '2']);
    expect(meta.nameSuggestions['1']!.name, 'A');
    expect(meta.nameSuggestions['1']!.confidence, Confidence.sure);
    expect(meta.nameSuggestions['2']!.confidence, Confidence.guess);
    expect(meta.nameSuggestions['2']!.time, isNull);
    expect(meta.nameHintHidden, isTrue);

    updateMeta(library, recording, (m) => m);
    final json = jsonDecode(metaFile().readAsStringSync()) as Map;
    expect(json['nameSuggestions'], {
      '1': {'name': 'A', 'confidence': 'sure', 'reason': 'r', 'time': 4.26},
      '2': {'name': 'B', 'confidence': 'guess'},
    });
    expect(json['nameHintHidden'], isTrue);

    updateMeta(
      library,
      recording,
      (m) => m.copyWith(nameSuggestions: {}, nameHintHidden: false),
    );
    expect(metaFile().existsSync(), isFalse);
  });

  test('keys of the wrong type read as their defaults', () {
    writeRaw({
      'version': 'one',
      'lang': 5,
      'context': ['x'],
      'speakerNames': 'Host',
      'speakerOverrides': [1],
      'notes': {'id': 'a'},
      'tracks': {'name': 'a'},
    });
    expectDefaults(read());
  });

  test('drops an invalid language code', () {
    writeRaw({'lang': 'JA!'});
    expect(read().lang, isNull);
  });

  test('drops map entries that are not strings', () {
    writeRaw({
      'speakerNames': {'1': 'Host', '2': 3, '3': null, '4': {}},
    });
    expect(read().speakerNames, {'1': 'Host'});
  });

  test('drops notes without a string id and numeric time', () {
    writeRaw({
      'notes': [
        {'id': 'a', 'time': 1},
        {'id': 2, 'time': 1},
        {'id': 'c'},
        {'id': 'd', 'time': '1'},
        'note',
        null,
        {'id': 'e', 'time': 2, 'text': 7, 'image': '../x.jpg'},
      ],
    });
    final notes = read().notes;
    expect([for (final n in notes) n.id], ['a', 'e']);
    expect(notes.last.text, '');
    expect(notes.last.image, isNull);
  });

  test('reads tracks, dropping bad ones and bad speech pairs', () {
    writeRaw({
      'tracks': [
        {
          'name': '1-a',
          'speech': [
            [20, 25.5],
            [0, 5],
            [7, 7],
            [9, 8],
            [1],
            ['1', 2],
            [1, 2, 3],
            null,
          ],
        },
        {'name': '2-b'},
        {'name': '3-c', 'speech': 'x'},
        {'name': ''},
        {'name': 4},
        'track',
      ],
    });
    final tracks = read().tracks;
    expect([for (final t in tracks) t.name], ['1-a', '2-b', '3-c']);
    expect(tracks[0].speech, [
      (start: 0.0, end: 5.0),
      (start: 20.0, end: 25.5),
    ]);
    expect(tracks[1].speech, isEmpty);
    expect(tracks[2].speech, isEmpty);
  });

  test('reads and writes ignored areas, dropping bad ones', () {
    final stored = [
      {
        'box': [0.75, 0, 0.25, 1],
      },
      {
        'box': [0, 0.9, 0.2, 0.1],
        'start': 60,
        'end': 90.5,
      },
    ];
    final meta = RecordingMeta.fromJson({
      'ignoredAreas': [
        ...stored,
        {
          'box': [0, 0, 1],
        },
        {
          'box': [0, 0, 1, 1],
          'start': 9,
          'end': 3,
        },
        'x',
      ],
    });
    expect(meta.isEmpty, isFalse);
    expect(meta.unknown, isEmpty);
    expect(jsonDecode(jsonEncode(meta.toJson()))['ignoredAreas'], stored);
  });

  test('writes tracks to the hundredth and leaves out empty speech', () {
    updateMeta(
      library,
      recording,
      (m) => m.copyWith(
        tracks: const [
          Track(
            name: '1-a',
            speech: [(start: 0, end: 5.004), (start: 20.126, end: 31)],
          ),
          Track(name: '2-b'),
        ],
      ),
    );
    expect(jsonDecode(metaFile().readAsStringSync())['tracks'], [
      {
        'name': '1-a',
        'speech': [
          [0, 5],
          [20.13, 31],
        ],
      },
      {'name': '2-b'},
    ]);
    expect(read().tracks.first.speech.last, (start: 20.13, end: 31.0));
  });

  test('keeps unknown keys through a write', () {
    writeRaw({
      'lang': 'ja',
      'future': {'nested': true},
      'list': [1, 2],
    });
    updateMeta(library, recording, (m) => m.copyWith(context: 'A talk'));
    final json = jsonDecode(metaFile().readAsStringSync()) as Map;
    expect(json['future'], {'nested': true});
    expect(json['list'], [1, 2]);
    expect(json['lang'], 'ja');
    expect(json['context'], 'A talk');
  });

  test('keeps a newer version number', () {
    writeRaw({'version': metaVersion + 1, 'lang': 'ja'});
    expect(read().version, metaVersion + 1);
    updateMeta(library, recording, (m) => m.copyWith(context: 'x'));
    final json = jsonDecode(metaFile().readAsStringSync()) as Map;
    expect(json['version'], metaVersion + 1);
  });

  test('writes the version and leaves out empty values', () {
    updateMeta(library, recording, (m) => m.copyWith(lang: 'ja'));
    expect(jsonDecode(metaFile().readAsStringSync()), {
      'version': metaVersion,
      'lang': 'ja',
    });
  });

  test('writes indented JSON and leaves no partial file', () {
    updateMeta(
      library,
      recording,
      (m) => m.copyWith(speakerNames: {'1': 'Host'}),
    );
    expect(metaFile().readAsStringSync(), '''
{
  "version": 1,
  "speakerNames": {
    "1": "Host"
  }
}
''');
    expect(
      [
        for (final f in library.sidecarDir(recording).listSync())
          p.basename(f.path),
      ],
      ['metadata.json'],
    );
  });

  test('round-trips every key', () {
    final notes = [
      const Note(id: 'b', time: 9, text: 'two'),
      const Note(id: 'a', time: 3, text: 'one', image: 'a.jpg'),
    ];
    updateMeta(
      library,
      recording,
      (m) => m.copyWith(
        lang: 'ko',
        context: ' ctx ',
        speakerNames: {'1': 'Host'},
        speakerOverrides: {'0:1': '2'},
        notes: notes,
      ),
    );
    final meta = read();
    expect(meta.lang, 'ko');
    expect(meta.context, 'ctx');
    expect(meta.speakerNames, {'1': 'Host'});
    expect(meta.speakerOverrides, {'0:1': '2'});
    expect([for (final n in meta.notes) n.id], ['a', 'b']);
    expect(meta.notes.first.image, 'a.jpg');
  });

  test('an update keeps the keys it does not change', () {
    updateMeta(library, recording, (m) => m.copyWith(lang: 'ja'));
    updateMeta(
      library,
      recording,
      (m) => m.copyWith(speakerNames: {'1': 'Host'}),
    );
    final meta = read();
    expect(meta.lang, 'ja');
    expect(meta.speakerNames, {'1': 'Host'});
  });

  test('removes the file when nothing is left', () {
    updateMeta(library, recording, (m) => m.copyWith(context: 'x'));
    expect(metaFile().existsSync(), isTrue);
    updateMeta(library, recording, (m) => m.copyWith(context: ''));
    expect(metaFile().existsSync(), isFalse);
  });

  test('keeps the file while unknown keys remain', () {
    writeRaw({'future': 1, 'context': 'x'});
    updateMeta(library, recording, (m) => m.copyWith(context: ''));
    expect(jsonDecode(metaFile().readAsStringSync()), {
      'future': 1,
      'version': metaVersion,
    });
  });

  test('an update over an unparseable file starts from the defaults', () {
    writeRaw('{broken');
    updateMeta(library, recording, (m) => m.copyWith(lang: 'ja'));
    expect(jsonDecode(metaFile().readAsStringSync()), {
      'version': metaVersion,
      'lang': 'ja',
    });
  });

  test('an update with nothing to store and no file writes nothing', () {
    updateMeta(library, recording, (m) => m);
    expect(library.sidecarDir(recording).existsSync(), isFalse);
  });

  test('importedAt reads an ISO time and drops anything else', () {
    writeRaw({'importedAt': '2025-03-01T10:00:00+05:00'});
    expect(read().importedAt, DateTime.utc(2025, 3, 1, 5));
    writeRaw({'importedAt': 'soon'});
    expect(read().importedAt, isNull);
    writeRaw({'importedAt': 12});
    expect(read().importedAt, isNull);
    markImported(
      library,
      recording,
      at: DateTime.utc(2025, 3, 1, 5, 0, 0, 123),
    );
    expect(
      jsonDecode(metaFile().readAsStringSync())['importedAt'],
      '2025-03-01T05:00:00Z',
    );
  });

  test('importedFrom keeps web links and drops anything else', () {
    writeRaw({'importedFrom': 'https://example.com/v?id=1'});
    expect(read().importedFrom, 'https://example.com/v?id=1');
    for (final bad in ['file:///sdcard/a.mp3', 'not a link', 'https://', 7]) {
      writeRaw({'importedFrom': bad});
      expect(read().importedFrom, isNull, reason: '$bad');
    }
  });

  test('originalTitle and description are trimmed, or dropped', () {
    writeRaw({'originalTitle': ' Tides ', 'description': 'One.\n\nTwo.\n'});
    expect(read().originalTitle, 'Tides');
    expect(read().description, 'One.\n\nTwo.');
    writeRaw({'originalTitle': ' ', 'description': 7});
    expect(read().originalTitle, isNull);
    expect(read().description, '');
    updateMeta(library, recording, (m) => m);
    expect(metaFile().existsSync(), isFalse);
  });

  test('sharedSource needs one link and title, and joins descriptions', () {
    final other = File(p.join(root.path, 'b.mp3'))..writeAsStringSync('x');
    const nothing = (link: null, title: null, description: '');
    expect(sharedSource(library, [recording, other]), nothing);
    const first = (
      link: 'https://example.com/a',
      title: 'Tides',
      description: 'About tides.',
    );
    markImported(library, recording, source: first);
    expect(sharedSource(library, [recording]), first);
    expect(sharedSource(library, [recording, other]), (
      link: null,
      title: null,
      description: 'About tides.',
    ));
    markImported(library, other, source: first);
    expect(sharedSource(library, [recording, other]), first);
    markImported(
      library,
      other,
      source: (link: first.link, title: 'Reefs', description: 'About reefs.'),
    );
    expect(sharedSource(library, [recording, other]), (
      link: first.link,
      title: null,
      description: 'About tides.\n\nAbout reefs.',
    ));
  });

  group('migrateSidecars', () {
    File old(String rel, String content) => File(p.join(root.path, rel))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content);

    List<String> filesIn(String rel) => [
      for (final f in Directory(p.join(root.path, rel)).listSync())
        p.basename(f.path),
    ]..sort();

    test('gives recordings without importedAt their modified time', () {
      final when = DateTime(2024, 1, 2, 3, 4, 5);
      recording.setLastModifiedSync(when);
      final other = File(p.join(root.path, 'set', 'b.mp3'))
        ..createSync(recursive: true);
      markImported(library, other, at: DateTime.utc(2020));
      File(p.join(root.path, 'notes.txt')).writeAsStringSync('x');

      migrateSidecars(root.path);

      expect(read().importedAt, when.toUtc());
      expect(readMeta(library, other).importedAt, DateTime.utc(2020));
      expect(Directory(p.join(root.path, '.notes')).existsSync(), isFalse);
    });

    test('moves every old file into metadata.json', () {
      old('.a/lang', 'ja\n');
      old('.a/context.txt', 'A talk\n');
      old('.a/speakers.json', '{"1": "Host"}');
      old('.a/speaker-overrides.json', '{"0:0": "2"}');
      old('.a/notes.json', '[{"id": "n", "time": 3, "text": "hi"}]');
      old('.a/transcript.srt', 'srt');
      old('.a/notes/n.jpg', 'picture');

      migrateSidecars(root.path);

      expect(filesIn('.a'), ['metadata.json', 'notes', 'transcript.srt']);
      final meta = read();
      expect(meta.lang, 'ja');
      expect(meta.context, 'A talk');
      expect(meta.speakerNames, {'1': 'Host'});
      expect(meta.speakerOverrides, {'0:0': '2'});
      expect([for (final n in meta.notes) n.text], ['hi']);
    });

    test('keeps the values metadata.json already has', () {
      writeRaw({
        'lang': 'ko',
        'speakerNames': {'1': 'Guest'},
        'future': true,
      });
      old('.a/lang', 'ja\n');
      old('.a/speakers.json', '{"1": "Host"}');
      old('.a/context.txt', 'A talk');

      migrateSidecars(root.path);

      final meta = read();
      expect(meta.lang, 'ko');
      expect(meta.speakerNames, {'1': 'Guest'});
      expect(meta.context, 'A talk');
      expect(meta.unknown, {'future': true});
      expect(filesIn('.a'), ['metadata.json']);
    });

    test('deletes unreadable old files and moves nothing from them', () {
      old('.a/lang', 'NOT A CODE\n');
      old('.a/speakers.json', 'not json');
      old('.a/notes.json', '{"id": "n"}');
      File(p.join(root.path, '.a/speaker-overrides.json'))
          .writeAsBytesSync([0x7b, 0xff, 0x7d]);
      old('.a/context.txt', 'kept');

      migrateSidecars(root.path);

      final meta = read();
      expect(meta.lang, isNull);
      expect(meta.speakerNames, isEmpty);
      expect(meta.speakerOverrides, isEmpty);
      expect(meta.notes, isEmpty);
      expect(meta.context, 'kept');
      expect(filesIn('.a'), ['metadata.json']);
    });

    test('old files with nothing in them leave no metadata.json', () {
      recording.deleteSync();
      old('.a/speakers.json', '{}');
      old('.a/context.txt', '  \n');
      migrateSidecars(root.path);
      expect(Directory(p.join(root.path, '.a')).listSync(), isEmpty);
    });

    test('reaches folders and the trash', () {
      old('set/.b/lang', 'ja\n');
      old('.trash/1/.c/lang', 'ko\n');
      migrateSidecars(root.path);
      expect(filesIn('set/.b'), ['metadata.json']);
      expect(filesIn('.trash/1/.c'), ['metadata.json']);
    });

    test('leaves files outside sidecar folders alone', () {
      old('set/lang', 'ja\n');
      old('set/notes.json', '[]');
      migrateSidecars(root.path);
      expect(filesIn('set'), ['lang', 'notes.json']);
    });

    test('does nothing for a library without old files', () {
      recording.deleteSync();
      old('.a/transcript.srt', 'srt');
      migrateSidecars(root.path);
      expect(filesIn('.a'), ['transcript.srt']);
    });

    test('does nothing for a missing library', () {
      migrateSidecars(p.join(root.path, 'missing'));
      expect(Directory(p.join(root.path, 'missing')).existsSync(), isFalse);
    });
  });
}
