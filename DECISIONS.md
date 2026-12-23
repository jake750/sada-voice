# Decisions log

Every call made while building Sada autonomously, with the reason. Newest at the bottom.

## Name
**Sada · صدى** ("echo"). Short, pronounceable in Arabic and English, and it is literally what the app does: your voice comes back to you as text, a summary and tasks. Kept the working name.

## Platform and framework
- Flutter, Android first. iOS folder kept and plugins chosen to support iOS, but only Android is built and tested.
- Flutter stable was not installed on the dev machine; installed stable to `C:\flutter`.

## Speech to text: sherpa-onnx + Whisper (int8)
- `sherpa_onnx` (k2-fsa) runs ONNX models through one native library on arm64, armeabi, x86 and x86_64, has a maintained Dart API, and also ships Silero VAD. One dependency covers VAD + ASR.
- Rejected `whisper_ggml` (Whisper only, ffmpeg dependency) and `whisper_flutter_new` / `whisper_kit` (stale or iOS-only).
- Models offered (multilingual, so Arabic MSA and dialect are covered as well as Whisper can):
  - **Whisper Base int8** (default): encoder 29.1 MB + decoder 130.7 MB + tokens 0.8 MB = ~161 MB. Fast on a mid-range phone.
  - **Whisper Small int8** (accurate): 112.4 + 262.2 + 0.8 MB = ~375 MB. Noticeably better on Arabic, ~3x slower.
- Silero VAD (0.6 MB) cuts audio into speech chunks of at most ~20 s, because Whisper only sees 30 s windows. Chunk start/end give segment timestamps; word times inside a chunk are spread by character length (good enough for tap-to-seek, honest about being approximate).
- Language: auto-detect by default, or pinned to Arabic / English in settings (pinning helps Darija, which Whisper sometimes detects as another language).

## Summary + tasks: llamadart (llama.cpp) + small GGUF instruct model
- `llamadart` wraps llama.cpp, loads plain GGUF files from a path, streams tokens, and also does embeddings, so one engine covers the LLM and semantic search.
- Rejected `flutter_gemma` (discontinued, moved to flutter_edge_ai; LiteRT path needs minSdk 30 and arm64 only, Gemma `.task` files are gated behind a Hugging Face login, which breaks "no account").
- Models (Apache-2.0, ungated, downloadable without login):
  - **Qwen3.5 0.8B Q4_K_M** (default, 533 MB): multilingual incl. Arabic, fits 3–4 GB RAM phones.
  - **Qwen2.5 1.5B Instruct Q4_K_M** (better, 1.12 GB): stronger Arabic summaries, needs ~6 GB RAM phones.
- The LLM is asked for strict JSON (`title`, `summary`, `tasks[]`, `tags[]`) in the language of the note. Output is parsed defensively; if parsing fails we fall back to the on-device heuristic below.
- **Heuristic fallback (no model needed):** extractive summary (top sentences by keyword weight) + rule-based task finder for English and Arabic/Darija cue phrases ("need to", "don't forget", "لازم", "خاصني", "ما تنساش", "يجب"). The app is fully usable before any LLM is downloaded, and the UI says which engine produced the summary.

## Semantic search: EmbeddingGemma 2 (GGUF) via llamadart
- `embeddinggemma-2` UD-Q4_K_XL (176 MB), 100+ languages incl. Arabic, Apache-2.0, ungated. Uses the model's query/document prefixes.
- Vectors are stored as Float32 BLOBs in SQLite; search is a brute-force cosine in Dart (fine below ~10k notes, measured in tests). Results blend semantic score with keyword hits so exact words always rank.
- Without the embedding model, search falls back to keyword search over title, transcript, summary and tags.

## Model downloads
- Own downloader (`dio` byte-range requests): progress, pause/resume across app restarts (`.part` files + `Range` header), SHA-256 verification after download (hash computed in a background isolate), atomic rename on success, delete corrupt files.
- Hashes are pinned in `lib/features/models/model_catalog.dart`, taken from the Hugging Face LFS metadata on 2026-12-17.

## Recording
- `record` (WAV, 16 kHz mono PCM16, which is what Whisper wants, so no conversion step), amplitude stream for the live waveform, pause/resume.
- Background recording: `flutter_foreground_task` foreground service with `foregroundServiceType="microphone"` and a persistent notification (Android 14+ requirement).
- `just_audio` for playback with a position stream that drives the transcript highlight.

## Data
- SQLite via `sqflite`, plain SQL with a small migration table. No code generation step, so the project builds fast on a weak laptop.
- Audio files live in app documents storage. Nothing leaves the phone; the only network calls are the model downloads, from Hugging Face / GitHub, started by the user.
- **A new phone:** `allowBackup="false"` stopped cloud backups, but on Android 12+ some makers still move the data
  phone to phone and others don't. Now it is said outright: cloud backups exclude everything, a direct transfer
  takes the notes and leaves the models (`data_extraction_rules.xml`). Android 11 and older keep both off, because
  their rules can't separate the two on every version. The stored audio paths are corrected at launch
  if the recordings are somewhere else.

## State and architecture
- Riverpod (`flutter_riverpod`, Notifier API, no codegen).
- Feature-first folders, each with data / domain / presentation where it earns its keep. AI engines sit behind interfaces (`SpeechToText`, `NoteBrain`, `Embedder`) so tests use fakes and the heuristic fallback is a real implementation of the same interface.

## Design
See `docs/DESIGN.md` for the research, direction and tokens.

## App icon
An ember record dot, its first echo as a full ring, and a second echo that leaves through a gap at the top right
(صدى = echo). Paper rings on warm ink, so it reads in both launcher themes; the monochrome layer gives Android 13+
themed icons. Below 24 px only the dot and the inner ring survive, which is still the mark. Sources in `assets/brand/`.

## Release and signing
Push to `main`, no PRs. `npm run release` bumps `pubspec.yaml` and the About row; `.github/workflows/release.yml`
sees an untagged version, builds a release APK (universal + arm64-only) signed from repository secrets and publishes
`vX.Y.Z`: split APKs only (`--split-per-abi --target-platform android-arm64,android-x64`, 76 MB arm64; a universal
APK would still carry sherpa-onnx's 32-bit libraries). `check.yml` runs analyze + tests on every push. The release keystore lives outside the repo
(`~/.android/sada-release.keystore`, path and passwords in the git-ignored `android/key.properties`);
`scripts/setup-signing.ps1` uploads it to GitHub secrets and is run by the owner, never by an agent.
Without `key.properties` a release build falls back to the debug key so `flutter run --release` still works;
in CI that fallback is an error.
Only arm64-v8a and x86_64 are built: llama.cpp ships no 32-bit builds, and x86_64 keeps emulators working.

## Lessons from the emulator run (2026-12-17)
- **Silence:** Whisper turns near-silent audio into short junk like `1/2"`. Clips are checked for sound (30 ms RMS
  windows) before Whisper runs, and output without a single letter is dropped.
- **Stalled downloads:** a download stream can go quiet forever with no error. The stream times out after 30 s of
  silence and retries three times, each time resuming from the `.part` file.
- **Spoken tasks first:** Qwen3.5 0.8B wrote good titles and summaries but dropped one of three English tasks and
  invented one in Arabic. Tasks quoted from the transcript (cue phrases) come first; the model's tasks are added
  only when they are new and grounded in the transcript (see Review fixes). Title, summary and tags come from the
  model.
- **Copied instructions:** the same model titled an Arabic note "3 to 7 words", copied from the prompt. The prompt
  now has no literal to copy, such titles are dropped, and the transcript's title is used instead.
- **Widget taps stacked routes:** Flutter's own deep linking pushed a route for the widget's `sada://record`
  link on top of home_widget's handler, so each tap left an extra home screen behind the recorder.
  `flutter_deeplinking_enabled` is off, and `RecordScreen.open` ignores a second open while one is showing.
- **Shared audio was named by id:** share_plus ignores `fileNameOverrides` on Android when the file has a path.
  The app now shares a copy named after the note's title from a temp folder that is emptied on each share.
- **Late search model:** notes recorded before EmbeddingGemma was installed had no vectors. The pipeline now
  backfills them in its own queue (never two model calls at once), after new recordings.
- **Search cutoff:** cosine scores of unrelated notes sit only a little below related ones, so an absolute threshold
  let "money" match a note about a website hand-over. Meaning-only hits must also be within 0.08 of the best one.
- **Arabic text:** Whisper rarely punctuates Arabic, so long runs are split before cue phrases (يجب، لا تنس، خاصني…).
  Latin tags and sizes are wrapped in bidi isolates, dates use 0-9 like durations, and playback controls stay LTR.

## Review fixes (2026-12-17)
- **Killed mid-recording:** the WAV header is written only on stop, so a kill left a file players and Whisper reject.
  At launch a note still marked recording gets its header rebuilt from the file length and is queued; a file with
  no audio is marked "audio missing".
- **Crash loops:** each processing step counts an attempt before it starts and clears it when it ends. A note that
  took the app down twice is retried once with the rule-based brain (marked "the summary model crashed on this
  note"), and after that left as failed with "too long for this phone" instead of crashing at every launch. Models
  bigger than the phone's RAM say so and lose the Recommended badge.
- **Column updates:** the pipeline and the note screen used to save whole notes, so a rename or a ticked task during
  processing was overwritten, and a note deleted while processing came back. Every write is now a column update in a
  transaction that reads the row first and does nothing if the row is gone; deleting cancels the note's job.
  A user's title and ticks survive a re-summary, and any edit clears the search vector so it is rebuilt.
- **Calls:** the recorder pauses on an interruption (a call, another app taking the mic) and says why; the user
  resumes. Done in the notification closes the record screen; back while live saves; back during start waits.
- **Engines:** they follow only the chosen models (a theme change used to rebuild them), each model is keyed by id,
  and a model is freed only after the call running on it returns.
- **Downloads:** Hugging Face links are pinned to commits; the VAD has two pinned mirrors with the same hash. A
  download needs the free space plus 10 %, and two downloads of the same file share one transfer.
- **Task cues:** Arabic cues must be whole words (كلم matched inside الكلمة), English "I'll / let's" count only
  before an action verb, and "to do" is gone. Spoken tasks come first; the model's tasks are added when they are
  new and most of their words were said, instead of being dropped whenever one cue was found.
- **Long notes:** Sada's own WAVs are read a few seconds at a time instead of whole (an hour was ~230 MB of floats),
  the language Whisper detects first is pinned for the rest of the note, and "Transcribe again in Arabic / English"
  pins it by hand.
- **Background work:** processing and model downloads run in the foreground service (data-sync type, wake lock),
  so Android doesn't kill them halfway when the user switches away. Recording swaps it for the microphone type.
- **Widget launches:** `sada://record` must carry a key the widget stores in its own data, so another app can't open
  the recorder through the link; it also does nothing before onboarding is done.
- **List weight:** the list query leaves out word timings; the note screen loads its note by id. Search text is
  normalised once per loaded note, not per keystroke. The record screen rebuilds only the clock, orb and waveform.
- **Contrast:** muted text, success and danger reach 4.5:1 on every surface in both themes (a test checks it).
- **Release safety:** the release workflow runs analyze and the tests before building, and in CI a build without
  the release key fails instead of being signed with the debug key.
- **A mic that never opens (found on the emulator):** the audio service crashed while the mic was opening, and the
  recorder's `start()` never returned. The screen stayed on "Starting the mic" with back and every button disabled.
  Opening the mic now has a 10 s limit; if it throws or times out, the empty note is deleted, the service stops,
  and the screen closes with "Couldn't start the microphone. Try again".
- **Not done, on purpose:** Opus/AAC recording (Whisper needs 16 kHz PCM; decoding would add a codec for a few MB
  per hour), removing `libmtmd.so` (llamadart's own library links against it), importing audio shared from other
  apps and a backup file (both need audio decoding and a file format; left as follow-ups), FTS5 (the list is
  small enough that normalised text in memory is fast), and an on-device integration test (the emulator check is
  manual).
