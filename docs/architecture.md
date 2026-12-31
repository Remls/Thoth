# Architecture

State is plain `ChangeNotifier` objects. Logic stays out of widgets so it can be tested with temp directories and fakes. What the app stores is in [library-format.md](library-format.md).

`lib/` is sorted by area, with `main.dart` and `session.dart` at the top. `test/` is flat.

| Folder | Holds |
| --- | --- |
| `ai/` | the AI providers, prompts, and translation and summary jobs |
| `transcription/` | transcribing with Gemini or on the device |
| `voice_over/` | making and playing voice-overs |
| `speakers/`, `languages/`, `settings/` | speaker names, the language list and fonts, settings and app updates |
| `playback/` | the players, media session, fullscreen and picture-in-picture |
| `subtitles/` | SRT, readings, transcript edits and subtitle drawing |
| `library/` | files on disk, the library screen, search, trash and backups |
| `recording/` | the open recording's screen and tabs |
| `editing/` | trim, split and combine |
| `export/` | sharing and making videos |
| `importing/` | files, links and import steps |
| `jobs/` | `Job`, its bars and the foreground service |
| `media/` | ffmpeg |
| `ui/` | shared widgets, theme and formatting |

## Screens

- `LibraryScreen` is the first screen: folders and recordings, imports, shared files, library search, selecting several recordings and the mini player. It pushes `RecordingScreen` for the open recording.
- `RecordingScreen` holds the app bar, the video and the player. `TranscriptTab`, `TranslationTab` and `SummaryTab` are its tabs. What they share is in `RecordingView`: the tab shown, search, selected lines, panel drafts and starting jobs.
- Pickers and action lists are bottom sheets built from `showSheet`, `SheetBody` and `SheetOption` (`ui/sheet.dart`). Overflow menus use `MenuButton`.
- Messages are notices (`ui/notice.dart`), not snackbars. `showNotice()` and `showFailure()` show a card at the top of the screen. A notice leaves after `noticeDuration`, a failure stays until it is dismissed, and a `busy` notice until it is taken down.

## Session and settings

- `Session` owns the open recording, its cues, its `Playback`, and the running jobs.
- `Settings` wraps `SharedPreferences` and the Keystore-backed secrets.
- `LanguageList` is the user's language list. Direction, font, font size, prompt notes and where subtitle lines are cut come from it. Languages are not hardcoded elsewhere.
- `Library` is the on-disk layout. Sidecar paths come from its methods, such as `sidecarFile()` and `translationFile()`, and are never built by hand. `metadata.json` is read and written only through `readMeta()` and `updateMeta()`.

## Jobs

- Jobs extend `Job`: a status line, `progress` for what the status names, `partCount` for a job in parts, streamed output, cancel. `JobBar` draws a segment for each part, and `JobRing` draws the job as a whole (`overall`).
- `Job.setStatus()` puts its status together with `statusLine()`: `Recording 2 of 5, part 3 of 13: detecting text (4:08 of 10:01)`. In front is what the job is on, the largest first. In brackets is how much of the action is done. `setParts()` names what it counts with `of`. A notification puts the import step in front (`Job.statusIn()`), and with several jobs running it adds the percentage to a status that does not say how much is done.
- `JobKeeper` runs the foreground service with its notification while any job runs. Model downloads, app updates, backups and restores are jobs too, started with `Session.runAppJob()`.
- Video export dialogs show one at a time, from a queue (`showDueVideos()`). `openingRecording()` holds them back while a notification's recording opens, then shows that recording's finished video first. A dialog the app closes, rather than the user, goes back in the queue.
- An update that finishes off screen posts a notification that opens the installer. A backup that finishes off screen waits for the app to return before it asks where to save.

## AI providers

`TextProvider` lists the providers with their names, links and logos. `Settings` keeps a key and a model for each. `Settings.screenTextProvider` reads the text shown in videos, and `Settings.textProvider` does the other text jobs. `AiClient` is what `GeminiClient`, `AnthropicClient` and `OpenAIClient` share: requests, errors (`AiException`) and streamed replies.

Prompts in `ai/prompts.dart` match fixtures in `test/fixtures/`. A prompt change updates its fixture.

## Playback

- `Playback` is the player interface. `MediaSessionPlayback` plays audio files with `JustAudioPlayback` and videos, picture and sound together, with `VideoPlayback`. It shows them in the system media session through `PlaybackHandler`.
- `playbackSource` reads a recording's codecs with ffprobe. A file Android cannot play gets a converted copy in its sidecar folder, made once and left out of backups and zips.
- The active cue is the shortest one that contains the current time.

## Transcription

`Session.transcriberFor()` picks a `Transcriber`: `GeminiTranscriber`, or `LocalTranscriber` when it is chosen and a model has the language. The choice is a `TranscriptionProvider`, made for each transcription, folder summary and import, where null follows Settings. The first `Settings.load()` stores Gemini as the default when there is a Gemini key, else the local model.

### On the device

- `TinyAsr` calls the TinyASR library in its own isolate, and `cuesOf()` makes subtitles of the words it hears. These transcripts have no speakers or readings.
- `LocalModelStore` keeps the downloaded models in `tinyasr/` in the app's support folder, outside the library and its backups. `localModels` lists each file's size and checksum at one fixed revision. A download that stops early leaves a `.part` file and carries on from it.
- `libtinyasr.so` is in `android/app/src/main/jniLibs/`, built by `tool/tinyasr/build.sh` from one fixed commit.

### With Gemini

- **Preparing.** A recording is uploaded as it is when Gemini takes its format and its bitrate is at most `uploadAsIsBitrate` (32 kbps). Anything else goes through `prepareForTranscription()` into `.upload.tmp.opus`: an 80 Hz high-pass, `dynaudnorm`, then mono 16 kHz Opus at 32 kbps.
- **Parts.** Audio longer than `chunkMaxMinutes` (15) is cut about every `chunkTargetMinutes` (10), at the middle of the longest silence within a minute of each mark (`planParts()`). Parts are transcribed in order, and `joinSrtParts()` shifts and renumbers their cues.
- **Speakers.** Each part's prompt asks for a speaker label on every line, and carries the previous part's last 10 lines and up to two lines from each speaker so far (`forPart()`, `speakerSamples()`). A part that comes back without labels is given to the last speaker before it, or to speaker 1 (`labelledPart()`). Labels are taken out of the joined transcript when one speaker has every line (`withoutLoneSpeaker()`).
- **Failures.** Each finished part is saved in `.transcript.parts.tmp.json`, so a failed run carries on from the part it stopped at. A part that fails with a network error, 429 or 5xx is tried twice more.

### Timestamps

Three guards repair SRT timestamps at different points, and all three are needed: the clamp in `parseSrt`, `cleanModelSrt` before a model's reply is stored, and `repairSrtFile` on restore.

## On-screen text

On-screen text is detected and read in two jobs, so the user can choose what is sent to a model. `DetectTextJob` looks a video through with `TextScan` on the device and keeps what it finds as pictures. `ReadTextJob` reads the chosen ones with the model of `Settings.screenTextProvider` and stores them in `onscreen.json`. Given a second of the video instead, it looks through the 25 seconds either side, reads the text shown at that second, and adds what is not stored yet. It then translates the new text into each language the recording is translated into, with the model for translations. A language that fails is skipped, and the Translation tab offers it.

`TextScan` finds the text and when it shows, in any language, without reading it. Each result has its times, its place and PNGs of the text, turned upright.

- **Stills.** `MediaTools.readStills()` streams the video through a pipe as raw RGB, 5 stills a second and 960 pixels on the longer side. `NcnnTextFinder` reads them in its own isolate and runs PP-OCRv5's mobile detection model on one still a second.
- **Blocks.** `linesIn()` turns the model's map into boxes that keep the tilt of the text. `blocksOf()` joins nearby lines of one tilt, size and color. Rows that line up at the middle or an end can be further apart, as in a message on ruled lines. Each line's color is that of its brightest pixels (`RgbPicture.tintOf()`), which keeps subtitles apart from a sign behind them. Rows of different colors that show at the same time are joined afterwards (`TextBlock.isNextTo()`).
- **Times.** `TextTracker` follows each block through the stills between, so times are right to 0.2 seconds. `TextLook` tells the same text from other text by its strokes, so a moving background does not end it and a new caption in the same place does. Two captions that share words can look 0.38 alike, and one caption from still to still rarely less than 0.5, so the limit is `_sameText`, or `_sameMoving` once text has moved. Text that already looks like something else ends as soon as the model finds other letters in its place. Text that slowly turns into something else ends where it stopped looking like it did when the model last found it, once the model misses it 3 times in a row.
- **Covered text.** When something stands in front of a caption, its parts are level and show at the same time, so they become one text (`continuesIn()`). `_momentsOf()` picks up to 3 stills that each show a part the others do not, and the model puts the text together from their pictures. Text that moves gets one.
- **Long videos.** A video over 15 minutes is looked through in parts of about 10 minutes. What finished parts have is saved in `.onscreen.parts.tmp`, so a failed run carries on from the part it stopped at while the video's size and modified time are the same. `joinSameText()` joins text that shows across a cut.
- **Choosing.** `.onscreen.tmp` in the sidecar folder holds the detected texts: `detected.json` with their times and places, the PNGs and patches of each, and `choice.json` with which are left out and which were read. A new run replaces it once it is done. `DetectedTexts` reads it, and `ChooseTextScreen` shows it. All are chosen at first except those `isLasting()` finds, and a text that was read is not chosen until the user ticks it again. The first time after a detection, what is read replaces the stored text. Later choices add to it.
- **The grid.** `ZoomGrid` builds only the tiles in view. A pinch draws the grids of the two nearest column counts over each other, built once per pinch and moved with a transform, so the tile between the fingers stays there. Pictures are decoded at the size of the largest tile, so another size needs no new decoding.
- **Left out.** Tiny print, specks, text the model is unsure of, short text it saw only once unless it is certain of it, text shown for less than about a second, such as captions one word at a time, and text shown for more than 60% of a video over a minute long, such as a logo.
- **One frame.** "Add from this frame" shows the picture at the playback position (`chooseFrameArea()`) and reads all of it, or a box drawn on it as one text. `TextFinder.findAt()` finds the text in that picture alone, without leaving out what is brief or unsure, and `followFrom()` follows it through 25 seconds before and after for its times. Text that is lost within a second gets 4 seconds. In a box, the text found inside it is followed, or all of the box when there is none.
- **Ignored areas.** `showIgnoredAreas()` lets the user box parts of the picture, for the whole video or part of it (`ignoredAreas` in `metadata.json`). When detecting, `linesOutside()` drops each line that is more than half in them, before lines are joined into blocks, so nothing there is followed, cut out or sent. "Add from this frame" does not use them. Saved parts of an unfinished run count only while the areas are the same. Trim, split and combine move them with `areasBetween()` and `joinAreas()`.
- **Added text.** Text from "Add from this frame" or typed in is stored with `added` and stays when newly detected text replaces the rest.
- **Repeats.** Text that comes back in the same place is one detected text with several times. `TextPatch` compares the brightness of small squares in the full pictures, and all of them have to match, so one different letter makes it another text. Text straight over a moving background rarely matches and shows again. `SavedReadings` keeps what was read, with its patches, in `.onscreen.read.tmp.json`, also when a run fails. Another run then sends only what it does not have, as long as the video, the model and the prompt are the same. "Add from this frame" always asks the model. Clearing temporary files deletes the detected texts and the readings, and so does "Delete all", which also deletes the saved parts. "Rerun" keeps the readings. Clearing temporary files keeps the saved parts of every unfinished job, which have `.parts.tmp` in their names.
- **Reading.** The pictures go to the model at most 20 at a time, and it writes down each text as it is written. Gemini 3 and later take pictures of up to `_smallPicture` pixels at the low media resolution, for about a quarter of the tokens. Larger ones go in requests of their own at the normal resolution. Texts the model left out are asked for once more. A request that fails with a network error, 429 or 5xx is tried twice more.
- **Tidying.** `joinSameText()` joins finds of the same text less than 2 seconds apart. `withoutSpeech()` drops text that repeats the transcript, such as subtitles in the picture. A video counts as subtitled when most of its longer texts repeat the speech and have at least half of what is said meanwhile. In other videos only a text with at least 80% of a spoken line goes, so a name that is also spoken stays.
- **Lasting text.** `isLasting()` finds text that shows for more than 60% of a video over a minute long, or for more than 30% when they come back 5 times or more, such as a banner. It is detected but not chosen. "Remove text that stays on screen" in the on-screen text sheet uses `withoutLasting()`, which does the same line by line to stored text. It adds up all the times a line shows, and counts a line with covered letters (`…`) as the line it matches.
- `libtextfinder.so` holds ncnn with only the layers this model needs, listed in `tool/text_finder/CMakeLists.txt`. ncnn crashes without an error when a layer it needs is missing, so another model may need more of them. `libomp.so` next to it is the NDK's OpenMP. Linked into `libtextfinder.so` instead, OpenMP stops when the thread that loaded a model ends, and the next load aborts the app. `tool/text_finder/build.sh` builds both and `model.sh` converts the model in `assets/text_finder/`.
- **Over the video.** `TranslationLayer` shows the translations of what is on screen, in the small player on the Translation and Summary tabs and in fullscreen. `placeTranslations()` gives each one place for as long as it shows, high in the picture and clear of the text there (`box`) and of other translations at that time, at most 3 at once. Text that shows only briefly with it counts less, so a label that stays for minutes does not end up low because of a title that shows for seconds. A translation is 0.8 times the size of subtitles (`translationFontSize()`). It has up to two lines, or as many as fit in 1.5 times the height of its text. A translation that reads the same as the text is left out. It shows for as long as it takes to read, 4 to 10 seconds, and never past the end of its text (`translationShows()`). After a jump into the middle of a text that time starts at `Session.landedAt`. It shows in the language of the chosen translation. With the transcript as subtitles it shows only when it is translated into the transcript's language (`Session.overlayLang()`). `Settings.screenTranslations` turns it off, from the fullscreen Subtitles sheet.
- **With other steps.** The Transcribe form can detect on-screen text while it transcribes, or right after when it transcribes on the device. It is also an import step of its own (`StepKind.screenText`, videos only), with or without Transcribe. An import only detects, so its translations and summaries have the transcript alone. A video without speech fails only when it has no on-screen text either. Trim and split cut on-screen text at the same points with `screenTextsBetween()`, and combine moves it with `mergeScreenTexts()`.
- **Notification.** A finished detection opens the choice when tapped (`detectedTap`).
- **Exported videos.** `ExportedTexts` lays the translations out over the frame with the same `PlacedTranslations` as the players, at 0.8 times the size chosen for subtitles and clear of the corner logo. ffmpeg gets them as pictures of the area they cover, 5 a second.
- **Screens.** A video's `TabStrip` on the Transcript tab has the button that opens `showOnScreenTextSheet()`. `transcriptRows()` puts each `ScreenText` after the line it starts in. With on-screen text and no transcript the tab shows the text alone. `editScreenText()` edits one, and shows the picture inside its `box`.

## Translations and summaries

- A translation into a language other than English reads `translation.srt` when the recording is not English and has one, with the transcript after it as a reference (`withOriginal()`). Otherwise it reads the transcript.
- **Parts.** A transcript of more than `linesPerPart` (400) lines is translated in parts of about that many, cut at the longest pause near each mark (`SrtBlocks`). Each part's prompt has the last 10 lines before it with their translation (`forTranslationPart()`), and its input has the on-screen text and reference transcript of its time. Finished parts are saved in `.translation.<code>.parts.tmp.json`, so a failed run carries on as long as the texts and instructions are the same. A part that reaches the model's output limit (`AiException.isCutOff`) is halved, down to 20 cues.
- "English first" in the empty Translation panel and "Translate to English first" in the New translation dialog write `translation.srt` in the same job before the target.
- Summaries that translate first follow the same rule and never add an English pass.
- On-screen text is translated in the same request as the transcript. It goes after the SRT as numbered JSON below a marker line (`withScreenTexts()`), and `splitScreenTexts()` takes the reply apart. Texts the model leaves out are asked for in a request of their own, and if that fails the subtitles stay.
- Without a transcript, on-screen text is translated and summarized alone, and can be translated into any language. On-screen text can also be translated into the language of the transcript, which then stays out of that translation. `translateScreenTexts()` with `missing` translates only the texts a language lacks.
- `Recording.translations` are the languages with subtitles and `textTranslations` those of on-screen text. The Translation tab goes by `translatedInto`, which is both.
- Each line of a recording's summary input starts with its time, and the prompt asks for times as `[12:34]` after the points that rest on one. `timesPattern` finds them, and `MarkdownView` shows those before the end of the recording as buttons that play from there. Folder summaries have none: `withoutTimes()` takes them out of the summaries they read.
- Summary input has on-screen text at its time, translated where it can be. A folder summary uses it in place of the transcript for a video without speech (`NoSpeechFailure`).

## Voice-overs

`VoiceOverJob` reads a translation aloud with a Gemini speech model.

- **Passages.** `passagesOf()` joins nearby lines by one speaker into short passages. Each is its own request, since Gemini's pauses between passages cannot be told from the ones inside them. New passages start where those of the current voice-over do, so a cut recording keeps its passages (`voiceOverPassages()`).
- **Timing.** `placementsOf()` puts each passage at its subtitle time. Over a crowded stretch it speeds the speech up evenly, to at most `maxSpeechSpeed`, so that passages start at most `latestStart` late. `voiceOverIsLate()` finds voice-overs that can be timed better, and updating one moves its speech without new requests.
- **Request limits.** When the API's limit is reached, all requests wait as long as it asks, up to 2 minutes. A longer wait fails the job, and a daily limit's failure says how much is saved and when to continue. `Settings.voiceLimit()` remembers the daily limit for each model, and forgets it when a run gets past it or the Gemini key changes.
- **Carrying on.** Finished speech is saved in `.voiceover.<code>.parts.tmp.pcm` and `.json`, so a failed run carries on with the model it began with, whatever Settings says since. Both are deleted when the voice-over is written or the user starts over.
- **Updating.** `voiceover.json` lists what each passage says, in which voice and when, so an update asks only for passages that changed. Deleting a translation deletes its voice-over.
- **Voices.** `voices.dart` lists Gemini's 30 studio voices. "More voices" reads its voice library, kept in memory for an hour. Automatic voices are written to the metadata, so speakers keep them.
- **Editing.** `CarriedVoiceOvers` takes voice-overs through trim, split and combine without new requests. A passage that lost lines or sound is marked `cut` and is spoken again by the next update. Combine and split keep a voice-over when every recording has one in that language.

`RecordingAudio` (`Session.audio`) switches the open recording between its own sound and a voice-over, keeping the position. The choice lasts until another recording is opened.

- A sound recording plays the voice-over file itself. A video, or "Original underneath", needs a copy, which `addVoiceOver()` makes without re-encoding the picture: `.listen.<code>.<stamp>[.under].tmp<ext>` in the sidecar folder. The stamp is the voice-over's last-modified time and size.
- Copies are kept until the user clears temporary files. `deleteOldCopies()` deletes those whose voice-over has changed or gone.
- `VideoPicture.controller` changes when a video moves to another copy, so read it again after a rebuild.
- Exports take a voice-over as a `VoiceTrack`. `voicedSound()` gives the sound to use, mixed with the original when both play, and `exportRecording()` writes a copy that has only its sound or length changed.

## Editing

`openTrimScreen` opens the trim screen for sharing and for `trimRecording`, whose `TrimJob` saves the part as a new recording. Its times and timeline are `RangeControls`, and `RangeController` holds the range and plays it. The screen for an ignored area has them too, under the video. Trim and split write what they carry over with `SplitCarry` and `writeCarried()`.

## Importing

- The import sheet returns the folder and an `ImportPlan`. `ImportPlan.steps` is the order the steps run in. A voice-over step reads a translation the same plan makes, so it needs Translate on.
- `Session.imports` (`ImportRuns`) runs each recording's steps as ordinary jobs, one at a time across all recordings, and keeps runs in memory only. Detecting on-screen text runs beside them, in one recording at a time. It does not run while a step transcribes on the device, since both need the processor. `blockerOf()` says which run a step waits for, and the steps sheet names it. A failed step holds the steps after it until it is retried, skipped or stopped. Detecting and the other steps do not hold each other.
- Links go through `LinkField`. yt-dlp reads a link's details in a `LinkRead`, which the download takes over when the import starts first. `LinkImports` starts link imports and says which names a new recording can have. `video_quality.dart` holds the download qualities, their yt-dlp options, and the sizes worked out from the formats yt-dlp lists.
- `ImportPresets` are the named import settings, kept in `Settings`, and the starred one the import sheet opens with. `builtInPreset` is part of the app and is never stored. `ImportOptions` holds the rows that set a preset's values, shared by the import sheet and the preset editor.
- A preset keeps `settingsLang` for "Use default" languages, a null quality for the default one, and a folder's name whether or not the folder exists. `Session.settledPlan()` fills the languages in when an import starts. A missing folder is made when an import runs, and removed again if its download never comes and it is empty.

## Android

- `MainActivity.kt` extends `AudioServiceActivity` and hosts the share, save-as, job service, picture-in-picture and screen channels. Fullscreen turns to landscape through the screen channel (`turnToLandscape()`), because Flutter's own landscape does not follow the phone when auto-rotate is off. There must only ever be one, since every copy draws with the same Flutter engine. `ShareActivity.kt` takes what other apps share and passes it on.
- Nothing may declare `android.permission.CAMERA`, or the system camera intent stops working. After adding a package, run `aapt2 dump permissions` on the APK.
- Release builds shrink resources. A drawable that code looks up by name must be listed in `res/raw/keep.xml`, or the lookup fails only in release builds.

## Pitfalls

- Closing the open recording removes the recording screen. Flows that close it use a context that outlives that screen.
- `AlertDialog` content with an infinite-width child renders blank. Wrap it in `SizedBox(width: double.maxFinite)`.
- Closures passed to `Isolate.run` must be created in top-level functions.
- The ffmpeg plugin forgets the oldest runs once more have started than its history holds, and never reports the end of a forgotten run, so whatever waits for it waits forever. Every start of ffmpeg or ffprobe goes through `FfmpegRuns` in `media/ffmpeg_runs.dart`, which sets the history to its largest size and holds new runs back while a running one could be forgotten.
- The bundled ffmpeg has no `drawtext`, libass or PNG decoder. Shared videos get their subtitles and branding drawn in Dart and piped to ffmpeg as raw frames.
- The bundled ffmpeg cannot decode AV1 itself. Every call that decodes a video's picture opens it with `_pictureInput()` in `media/media_tools.dart`, which picks Android's decoder.
- The H.264 MediaCodec encoder can finish without an error and write no video stream. `_withEncoder` in `media/media_tools.dart` looks for one in the output and retries with mpeg4.
- Text in a known language uses `fontOf(language)`, other text the bundled Noto Sans. Both fall back to `fallbackFonts`. A style with no font family lets a fallback font draw Latin text, and after an emoji the emoji font draws spaces and digits.
