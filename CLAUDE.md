# CLAUDE.md

Project guidance for Claude Code in this repo.

## What this is

A Flutter app for Android that transcribes recordings with Gemini or on the device with TinyASR, then translates and summarizes them with Gemini, Claude or ChatGPT (OpenAI's Responses API).

## Run and test

```bash
dart format lib test
```

```bash
flutter analyze
```

```bash
flutter test
```

Analysis must be clean and every test must pass before a step is reported done.

- Release build: `flutter build apk --release --split-per-abi`. Phones take `app-arm64-v8a-release.apk`.
- Signing reads `android/key.properties`, which is gitignored and holds the keystore password. Never print or commit it.
- Raise the build number in `pubspec.yaml` (`version: name+build`) for every build that goes on a phone.

## Billing in tests

Do not run a real transcription, translation or summary. Unit tests use `MockClient` and `FakeMediaTools` (`test/fake_media_tools.dart`). On the emulator, turn on airplane mode before starting a job:

```bash
adb shell cmd connectivity airplane-mode enable
```

Split and combine use only ffmpeg and are free. Listing models is free.

## Flutter version notes

Flutter 3.50, Dart 3.14.

- Material comes from `package:material_ui/material_ui.dart`.
- Dot shorthands are used throughout (`.center`, `.rtl`).

## Architecture

State is plain `ChangeNotifier` objects.

`lib/` is sorted by area, with `main.dart` and `session.dart` at the top. `test/` is flat.

- `ai/`: the AI providers, prompts, and translation and summary jobs
- `transcription/`, `voice_over/`, `speakers/`, `languages/`, `playback/`, `settings/`
- `subtitles/`: SRT, readings, transcript edits and subtitle drawing
- `library/`: files on disk, the library screen, trash and backups
- `recording/`: the open recording's screen and tabs
- `editing/`: trim, split and combine
- `export/`: sharing and making videos
- `importing/`: files, links and import steps
- `jobs/`: `Job`, its bars and the foreground service
- `media/`: ffmpeg
- `ui/`: shared widgets, theme and formatting

- `LibraryScreen` (`library/library_screen.dart`) is the first screen: the folders and recordings, imports, shared files, library search, selecting several recordings and the mini player. It pushes `RecordingScreen` (`recording/recording_screen.dart`) for the open recording.
- `RecordingScreen` holds the app bar, the video and the player. `TranscriptTab`, `TranslationTab` and `SummaryTab` are its tabs. What they share is in `RecordingView` (`recording/recording_view.dart`): the tab shown, search, selected lines, panel drafts and starting jobs.
- `Session` (`session.dart`) owns the open recording, its cues, its `Playback`, and the running jobs.
- `Playback` (`playback/playback.dart`) is the player interface. `MediaSessionPlayback` (`playback/media_session.dart`) plays audio files with `JustAudioPlayback` and videos, picture and sound together, with `VideoPlayback` (`playback/video_playback.dart`), and shows them in the system media session through `PlaybackHandler` (`audio_service`).
- `playbackSource` (`playback/playback_source.dart`) checks a recording's codecs with ffprobe. A file Android cannot play gets a converted copy in its sidecar folder, made once and left out of backups and zips.
- `Settings` wraps `SharedPreferences` and the Keystore-backed secrets.
- `TextProvider` (`ai/text_provider.dart`) lists the AI providers with their names, links and logos. `Settings` keeps a key and a model for each. `AiClient` (`ai/ai_client.dart`) is what `GeminiClient`, `AnthropicClient` and `OpenAIClient` share: requests, errors (`AiException`) and streamed replies.
- `Library` (`library/library.dart`) is the on-disk layout. Sidecar paths go through `sidecarDir()` and `sidecarFile()`, and per-language files through `translationFile()`, `translationFuriganaFile()`, `summaryFile()`, `voiceOverFile()` and `voiceOverInfoFile()`. Do not build them by hand. `metadata.json` is read and written only through `readMeta()` and `updateMeta()` (`library/recording_meta.dart`).
- `LocalModelStore` (`transcription/local_models.dart`) keeps the TinyASR speech models the user downloads, in `tinyasr/` in the app's support folder, outside the library and its backups. `localModels` lists each file's size and checksum at one fixed revision. A download that stops early leaves a `.part` file and carries on from it.
- `Transcriber` (`transcription/transcription_job.dart`) is what a transcription runs on: `GeminiTranscriber` (`transcription/gemini_transcription.dart`), or `LocalTranscriber` (`transcription/local_transcription.dart`) when it is chosen and a model has the language. `Session.transcriberFor()` picks it. The choice is a `TranscriptionProvider`, made for each transcription, folder summary and import plan (`TranscriberChoice`, `transcription/transcriber_choice.dart`), where null follows Settings. The first `Settings.load()` stores Gemini as the default when there is a Gemini key, else the local model. `TinyAsr` (`transcription/tiny_asr.dart`) calls the TinyASR library in its own isolate, and `cuesOf()` (`transcription/spoken_words.dart`) makes subtitles of the words it hears. Local transcripts have no speakers or readings.
- `libtinyasr.so` is in `android/app/src/main/jniLibs/`, built by `tool/tinyasr/build.sh` from one fixed commit.
- `JobKeeper` (`jobs/job_keeper.dart`) runs the foreground service with its notification while any job runs. Model downloads, app updates, backups and restores are jobs too, started with `Session.runAppJob()`. An update that finishes off screen posts a notification that opens the installer (`installTap`), and the Update button offers a finished download again (`completeUpdate()`). A backup that finishes off screen waits for the app to return before it asks where to save (`untilOnScreen()`).
- `LanguageList` (`languages/languages.dart`) is the user's language list, stored in `<library>/.languages.json`. Direction, font, font size, prompt notes and where subtitle lines are cut come from it. Do not hardcode language checks elsewhere.
- Jobs extend `Job` (`jobs/job.dart`): a status line, `progress` for what the status names, `partCount` for a job in parts, streamed output, cancel. `JobBar` (`jobs/job_bar.dart`) and `JobRing` (`jobs/job_ring.dart`) draw them.
- Pickers and action lists are bottom sheets built from `showSheet`, `SheetBody` and `SheetOption` (`ui/sheet.dart`). Overflow menus use `MenuButton` (`ui/menu.dart`).
- `openTrimScreen` (`editing/trim_picker.dart`) opens the trim screen for sharing and for `trimRecording` (`editing/save_trim_screen.dart`), whose `TrimJob` saves the part as a new recording. Trim and split write what they carry over with `SplitCarry` and `writeCarried()` (`editing/rechunk.dart`).
- Imports go through the import sheet (`importing/import_sheet.dart`), which returns the folder and an `ImportPlan` (`importing/import_plan.dart`). `ImportPlan.steps` is the order the steps run in. Links go through `LinkField` (`importing/link_field.dart`). yt-dlp reads a link's details in a `LinkRead` (`importing/link_read.dart`), which the download takes over when the import starts first. `importing/video_quality.dart` holds the download qualities, their yt-dlp options, and the sizes worked out from the formats yt-dlp lists.
- `LinkImports` (`importing/link_imports.dart`, `Session.linkImports`) starts link imports and says which names a new recording can have.
- `ImportPresets` (`importing/import_presets.dart`) are the named import settings, kept in `Settings`, and the starred one the import sheet opens with. `builtInPreset` is part of the app and is never stored. `ImportOptions` (`importing/import_options.dart`) holds the rows that set a preset's values, shared by the import sheet and the preset editor (`importing/import_presets_screen.dart`). A preset keeps `settingsLang` for "Use default" languages, a null quality for the default one, and a folder's name whether or not the folder exists. `Session.settledPlan()` fills the languages in when an import starts. A voice-over step reads a translation the same plan makes, so it needs Translate on. A missing folder is made when an import runs, and removed again if its download never comes and it is empty.
- `Session.imports` (`ImportRuns`, `importing/import_steps.dart`) runs each imported recording's steps as ordinary jobs, one at a time across all recordings, and keeps runs in memory only. A failed step holds its run until it is retried, skipped or stopped. `showImportSteps` (`importing/import_steps_sheet.dart`) shows a run.
- Messages are notices (`ui/notice.dart`), not snackbars: `showNotice()` and `showFailure()` show a card at the top of the screen through the `NoticeHost` around the app. A notice leaves after `noticeDuration`. A failure stays until it is dismissed, and a `busy` one until it is taken down.
- Pure logic stays out of widgets so it can be tested with temp directories and fakes.
- `ShareActivity.kt` takes what other apps share and passes it to `MainActivity`. There must only ever be one `MainActivity`, since every copy draws with the same Flutter engine.
- `MainActivity.kt` extends `AudioServiceActivity` and hosts the share, save-as, job service and PiP channels.

## Library layout

```
audios/
  <folder>/
    <name>.mp3
    .<name>/
      metadata.json
      transcript.srt  transcript.txt  furigana.srt
      translation.srt  translation.<code>.srt  furigana.<code>.srt
      summary.md  summary.<code>.md
      voiceover.m4a  voiceover.<code>.m4a  voiceover.json  voiceover.<code>.json
      notes/<id>.jpg
      playback.mkv or playback.m4a
    .summary-flat.md  .summary-hier.md
  .languages.json
  .trash/
```

Folders are one level deep. `furigana.srt` is the transcript with readings in Aozora ruby notation (`｜漢字《かんじ》`), written only for Japanese transcripts that have readings. `transcript.srt` stays plain.

`metadata.json` holds the recording's small values, two-space indented:

```json
{
  "version": 1,
  "lang": "ja",
  "context": "A note about the recording",
  "speakerNames": {"1": "Name"},
  "speakerOverrides": {"3:0": "2"},
  "notes": [{"id": "abc", "time": 12.5, "text": "…", "image": "abc.jpg"}],
  "tracks": [{"name": "1-name", "speech": [[0, 5.2], [20, 25.75]]}],
  "nameSuggestions": {"2": {"name": "Name", "confidence": "likely", "reason": "…", "time": 4}},
  "nameHintHidden": true,
  "trackNamesHidden": true,
  "voices": {"1": "Kore"},
  "importedAt": "2025-03-01T05:00:00Z",
  "importedFrom": "https://example.com/watch?v=abc"
}
```

- `version` is `metaVersion`. A higher number read from the file is kept.
- `lang` is the transcript's language. Absent means `dv`.
- `context` is the user's note about the recording, sent with the transcription, translation and summary prompts along with the file name.
- `speakerNames` maps a speaker number to the name the user gave it.
- `speakerOverrides` maps `"<cue>:<line>"` to the speaker the user moved that line to.
- `notes` are the notes in the recording, ordered by time. Pictures sit in `notes/`.
- `tracks` are the separate recordings a mixed recording was made from: each file's name without the extension, and the `[start, end]` stretches between its silences, in seconds, ordered by start and rounded to the hundredth.
- `nameSuggestions` maps a speaker number to the name the text model suggested (`SpeakerNamesJob`, `speakers/speaker_names.dart`): its confidence (`sure`, `likely` or `guess`), the reason, and the time of the line that shows it. Deleting the transcript clears it.
- `nameHintHidden` is set when the user turns down the offer to suggest names for the recording, asks for names, or dismisses them.
- `trackNamesHidden` is set when the user closes the track names bar.
- `voices` maps a speaker number to the voice the user chose for it in voice-overs. The empty key is for lines without a speaker. Speakers not in it get a voice by number (`voicesFor()`).
- `importedAt` is when the recording came into the library, in UTC to the second. Imports and link imports set it to the time of import, trim keeps the original's date, split gives every piece the earliest date among the originals, and combine gives the result the earliest date among its parts. `migrateSidecars()` gives each recording without it the file's last-modified time, and restore sets each file's last-modified time from its zip entry first. The "Date imported" sort reads it.
- `importedFrom` is the web link a link import downloaded the recording from, as the user entered it (Craig links as `https://craig.horse/rec/<id>?key=<key>`). Trim keeps it, split keeps it on every piece, and combine keeps it when every part has the same one. A value that is not an http or https link is dropped. The recording menu's Open link opens it.

Every key is optional and empty values are left out. The file is deleted when nothing is left. Reads never throw: a missing or unparseable file, or a key of the wrong type, reads as the default, and bad map entries, bad notes, bad tracks and speech pairs, and invalid language codes are dropped. Unknown keys are kept through writes. Writes go to `.metadata.tmp.json` and are renamed into place.

Older versions kept these values in `lang`, `context.txt`, `speakers.json`, `speaker-overrides.json` and `notes.json`. `migrateSidecars()` moves them into `metadata.json` at every launch and at the end of every restore, keeping values `metadata.json` already has, then deletes the old files.

Translations and summaries are per language. English stays in `translation.srt` and `summary.md`, and other languages go in `translation.<code>.srt` and `summary.<code>.md`. A Japanese translation keeps its readings in `furigana.ja.srt`.

A translation into a language other than English reads `translation.srt` when the recording is not English and has one, with the transcript after it as a reference (`withOriginal()`). Otherwise it reads the transcript. The empty Translation panel's "English first" button and the New translation dialog's "Translate to English first" checkbox write `translation.srt` in the same job before the target. Summaries that translate first follow the same rule and never add an English pass.

A voice-over (`VoiceOverJob`, `voice_over/voice_over.dart`) reads a translation aloud with a Gemini speech model. `passagesOf()` (`voice_over/speech.dart`) joins nearby lines by one speaker into short passages. Each passage is its own request, since Gemini's pauses between passages cannot be told from the ones inside them. When the API's request limit is reached, all requests wait as long as it asks, up to 2 minutes. A longer wait fails the job, and a daily limit's failure says how much is saved and when to continue. `Settings.voiceLimit()` remembers that limit for each model, for the cost the voice-over sheet shows, and forgets it when a run gets past it or the Gemini key changes. `placementsOf()` puts each passage at its subtitle time. Over a crowded stretch it speeds the speech up evenly, to at most `maxSpeechSpeed`, so that passages start at most `latestStart` late. `voiceOverIsLate()` finds voice-overs that can be timed better, and updating one moves its speech without new requests. `voiceover.m4a` is as long as the recording, and `voiceover.json` lists what each passage says, in which voice and when, so an update asks only for passages that changed. Finished speech is saved in `.voiceover.<code>.parts.tmp.pcm` and `.json` so a failed run carries on with the model it began with, whatever Settings says since. Both are deleted when the voice-over is written or the user starts over. Deleting a translation deletes its voice-over. Passages start where those of the current voice-over do, so a cut recording keeps its passages (`voiceOverPassages()`). `CarriedVoiceOvers` (`voice_over/carried_voice_overs.dart`) takes voice-overs through trim, split and combine without new requests. A passage that lost lines or sound is marked `cut` in `voiceover.json` and is spoken again by the next update. Combine and split keep a voice-over when every recording has one in that language. The automatic voices are written to `voices`, so speakers keep them. `voice_over/voices.dart` lists Gemini's 30 studio voices. "More voices" reads its voice library with `Session.voiceLibrary()`, kept in memory for an hour.

`RecordingAudio` (`voice_over/recording_audio.dart`, `Session.audio`) switches the open recording between its own sound and a voice-over, keeping the position. `AudioButton` and `showAudioSheet()` (`voice_over/audio_sheet.dart`) offer the choice in the player and in fullscreen. A sound recording plays the voice-over file itself. A video, or "Original underneath", needs a copy, `.listen.<code>.<stamp>[.under].tmp<ext>` in the sidecar folder, which `addVoiceOver()` (`media/media_tools.dart`) makes without re-encoding the picture. The stamp is the voice-over's last-modified time and size. Copies are kept until the user clears temporary files, and `deleteOldCopies()` deletes those whose voice-over has changed or gone. `makingCopy` is true while one is made. The choice lasts until another recording is opened. Exports take a voice-over as a `VoiceTrack` (`export/export_recording.dart`): `voicedSound()` gives the sound to use, mixed with the original when both play, and `exportRecording()` writes a copy that has only its sound or length changed. `VideoPicture.controller` changes when a video moves to another copy, so read it again after a rebuild.

Transcription with Gemini uploads the recording as it is when Gemini takes its format and its bitrate is 32 kbps or less (`uploadAsIsBitrate`). Anything else goes through `prepareForTranscription()` into `.upload.tmp.opus` in the sidecar folder: an 80 Hz high-pass, `dynaudnorm`, then mono 16 kHz Opus at 32 kbps. Audio longer than `chunkMaxMinutes` (15) is cut about every `chunkTargetMinutes` (10), each cut moved to the middle of the longest silence within a minute of its mark (`planParts()`). Each part is stream-copied into `.upload.part.tmp<ext>` and transcribed in order. Its prompt names the part, asks for a speaker label on every line, and carries the previous part's last 10 lines and up to two lines from each speaker so far (`forPart()`, `speakerSamples()`). A part that comes back without labels is given to the last speaker before it, or to speaker 1 (`labelledPart()`). Labels are taken out of the joined transcript when one speaker has every line (`withoutLoneSpeaker()`). `joinSrtParts()` shifts and renumbers the cues. The job deletes both temp files when it ends. Each finished part is saved in `.transcript.parts.tmp.json` so a failed run carries on from the part it stopped at, and the file is deleted when the transcript is written. A part that fails with a network error, 429 or 5xx is tried twice more. Backups skip dotfiles in sidecar folders whose names contain `.tmp`.

## Guards to keep

- The three SRT timestamp guards: the clamp in `parseSrt`, the write-path cleanup `cleanModelSrt`, and the repair pass `repairSrtFile` on restore. They protect different points. Keep all three.
- Prompts in `ai/prompts.dart` match fixtures in `test/fixtures/`. A prompt change updates its fixture.
- Active-cue selection picks the shortest cue that contains the current time.

## Traps

- `dart format` reflows code. Read the current text before an exact-string edit.
- Closing the open recording removes the recording screen. Flows that close it use a context that outlives that screen.
- `AlertDialog` content with an infinite-width child renders blank. Wrap it in `SizedBox(width: double.maxFinite)`.
- Closures passed to `Isolate.run` must be created in top-level functions.
- Nothing may declare `android.permission.CAMERA`, or the system camera intent stops working. After adding a package, run `aapt2 dump permissions` on the APK.
- Release builds shrink resources. A drawable that code looks up by name must be listed in `android/app/src/main/res/raw/keep.xml`, or the lookup fails only in release builds.
- The bundled ffmpeg has no `drawtext`, libass or PNG decoder. Shared videos get their subtitles and branding drawn in Dart and piped to ffmpeg as raw frames.
- The H.264 MediaCodec encoder can finish without an error and write no video stream. `_withEncoder` in `media/media_tools.dart` checks the output and retries with mpeg4. Keep both paths.
- Text in a known language uses `fontOf(language)`, other text the bundled Noto Sans. Both fall back to `fallbackFonts` (`ui/theme.dart`): Noto Sans, then each listed language's font. A style with no font family lets a fallback font draw Latin text, and after an emoji the emoji font draws spaces and digits.
- Installing a build over a newer one fails with `INSTALL_FAILED_VERSION_DOWNGRADE`, and `flutter run` then uninstalls the app, which deletes its library.

## Emulator

- Put files in private storage: push to `/data/local/tmp`, then `adb shell run-as io.remls.thoth cp -r /data/local/tmp/<dir> app_flutter/audios/`.
- Screenshots: `adb exec-out screencap -p`.
- Test media is synthetic, made with ffmpeg (`sine` for tones, `testsrc2` for video).

## House rules

- No incident specifics in comments. A comment says what a thing is.
- Other people's libraries must keep working across updates. A change to the sidecar layout or a stored file format needs to read the old form too.
- Never use the user's own recordings or names as examples in code, tests or docs.
