import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:thoth/craig_import.dart';
import 'package:thoth/craig_import_dialog.dart';
import 'package:thoth/job.dart';
import 'package:thoth/library.dart';

import 'fake_media_tools.dart';

void main() {
  test('craigRecordingName uses the start time', () {
    expect(
      craigRecordingName(DateTime(2026, 1, 2, 3, 4)),
      'Craig 2026-01-02 03.04',
    );
    expect(craigRecordingName(null), 'Craig recording');
  });

  test('craigImportEnding says what became of an import', () async {
    final root = Directory.systemTemp.createTempSync('craig_ending_test');
    addTearDown(() => root.deleteSync(recursive: true));
    CraigImportJob importing(String name) => CraigImportJob(
      library: Library(root),
      link: (id: 'AbCdEf123456', key: 'k'),
      folder: root,
      outputStem: name,
      media: FakeMediaTools(),
      clientFactory: () => MockClient(
        (_) async => http.Response(jsonEncode({'code': 'invalid_key'}), 401),
      ),
    );

    final failed = importing('call');
    await failed.run();
    expect(failed.state, JobState.failed);
    expect(craigImportEnding(failed), "Import failed: The link's key is wrong");

    final cancelled = importing('call')..cancel();
    await cancelled.run();
    expect(craigImportEnding(cancelled), 'Import cancelled');

    final done = importing('call')..state = JobState.done;
    expect(craigImportEnding(done), 'Imported call');
  });
}
