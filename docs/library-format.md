# Library format

The library is a folder in the app's private storage. Each recording has a hidden sidecar folder next to it, `.<name>/`, with everything made for it. Backups are zips of the same layout. The app must keep reading what older versions wrote, so a change to a stored format needs to read the old form too.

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
      onscreen.json
      notes/<id>.jpg
      playback.mkv or playback.m4a
    .summary-flat.md  .summary-hier.md
  .languages.json
  .trash/
```

Folders are one level deep. English stays in `translation.srt`, `summary.md` and `voiceover.m4a`, and other languages have their code in the name. `furigana.srt` is the transcript with readings in Aozora ruby notation (`｜漢字《かんじ》`), written only for Japanese transcripts that have readings. `transcript.srt` stays plain. Summaries are markdown, and a time of the recording in one is written `[12:34]` or `[1:02:34]`.

## metadata.json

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
  "ignoredAreas": [{"box": [0.75, 0, 0.25, 1]}, {"box": [0, 0.9, 0.2, 0.1], "start": 60, "end": 90.5}],
  "importedAt": "2025-03-01T05:00:00Z",
  "importedFrom": "https://example.com/watch?v=abc",
  "originalTitle": "The title on its site",
  "description": "What the uploader wrote"
}
```

- `version` is `metaVersion`. A higher number read from the file is kept.
- `lang` is the transcript's language. Absent means `dv`.
- `context` is the user's note about the recording, sent with the transcription, translation, summary and speaker name prompts along with the file name.
- `speakerNames` maps a speaker number to the name the user gave it.
- `speakerOverrides` maps `"<cue>:<line>"` to the speaker the user moved that line to.
- `notes` are the notes in the recording, ordered by time. Pictures sit in `notes/`.
- `tracks` are the separate recordings a mixed recording was made from: each file's name without the extension, and the `[start, end]` stretches between its silences, in seconds, ordered by start and rounded to the hundredth.
- `nameSuggestions` maps a speaker number to the name the text model suggested (`SpeakerNamesJob`, `speakers/speaker_names.dart`): its confidence (`sure`, `likely` or `guess`), the reason, and the time of the line that shows it. Deleting the transcript clears it.
- `nameHintHidden` is set when the user turns down the offer to suggest names for the recording, asks for names, or dismisses them.
- `trackNamesHidden` is set when the user closes the track names bar.
- `voices` maps a speaker number to the voice the user chose for it in voice-overs. The empty key is for lines without a speaker. Speakers not in it get a voice by number (`voicesFor()`).
- `ignoredAreas` are the places in a video whose text a full run leaves out. `box` is left, top, width and height as fractions of the picture. `start` and `end` are in seconds, and are left out for the whole video.
- `importedAt` is when the recording came into the library, in UTC to the second. Imports and link imports set it to the time of import, trim keeps the original's date, split gives every piece the earliest date among the originals, and combine gives the result the earliest date among its parts. `migrateSidecars()` gives each recording without it the file's last-modified time, and restore sets each file's last-modified time from its zip entry first. The "Date imported" sort reads it.
- `importedFrom` is the web link a link import downloaded the recording from, as the user entered it (Craig links as `https://craig.horse/rec/<id>?key=<key>`). Trim keeps it, split keeps it on every piece, and combine keeps it when every part has the same one. A value that is not an http or https link is dropped. The recording menu's Open link opens it, and Export and share can send it as text.
- `originalTitle` and `description` are the title and description the site gave a downloaded video, in full. Trim and split keep both. Combine keeps the title when every part has the same one, and joins the different descriptions with an empty line between them. They are sent with the same prompts as `context`, as text the uploader wrote: the title when it differs from the file name, and up to 5,000 characters of the description. A local model does not get them. The recording menu's Description shows them, and can delete both.

Every key is optional and empty values are left out. The file is deleted when nothing is left. Reads never throw: a missing or unparseable file, or a key of the wrong type, reads as the default, and bad map entries, bad notes, bad tracks and speech pairs, bad ignored areas, and invalid language codes are dropped. Unknown keys are kept through writes. Writes go to `.metadata.tmp.json` and are renamed into place.

## onscreen.json

`onscreen.json` holds the text shown in a video, ordered by time:

```json
{
  "version": 1,
  "texts": [
    {"id": "abc-0", "start": 3, "end": 10.2, "text": "…", "box": [0.25, 0.6, 0.5, 0.2], "translations": {"en": "…"}}
  ]
}
```

- `start` and `end` are in seconds, rounded to the hundredth.
- `text` is as written on screen, in its own language.
- `box` is where the text is when it shows best: left, top, width and height as fractions of the picture. It is left out when not known.
- `translations` maps a language code to the text in that language. It is left out when there are none. Changing `text` in the app drops them.
- `added` is `true` for text the user added, from a frame or by typing it. It is left out for text a full run found. Older versions did not store it.

The file is deleted when no text is left. An unparseable file reads as empty, and entries without an id, times or text are dropped.

## Older versions

Older versions kept these values in `lang`, `context.txt`, `speakers.json`, `speaker-overrides.json` and `notes.json`. `migrateSidecars()` moves them into `metadata.json` at every launch and at the end of every restore, keeping values `metadata.json` already has, then deletes the old files.

## Other files

- `voiceover.json` lists what each passage of a voice-over says, in which voice and when. `voiceover.m4a` is as long as the recording.
- `playback.mkv` or `playback.m4a` is a copy of a recording Android cannot play as it is. Backups leave it out.
- `.summary-flat.md` and `.summary-hier.md` are a folder's summaries.
- `.languages.json` is the user's language list.
- Files in sidecar folders whose names start with a dot and contain `.tmp` are working files. Backups skip them.
