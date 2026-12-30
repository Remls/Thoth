import '../library/library.dart';
import '../session.dart';
import '../ui/notice.dart';
import 'transcript_edits.dart';

/// Runs [change] on the open recording unless a job is rewriting its files.
void editTranscript(
  Session session,
  void Function(TranscriptEditor editor) change,
) {
  if (blockedByJob(session.recordingBusy(session.recording!.relPath))) return;
  try {
    session.edit(change);
  } on LibraryException catch (e) {
    showNotice(e.message);
  }
}
