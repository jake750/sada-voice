<p align="center"><img src="assets/brand/sada-icon.png" width="96" alt="Sada icon"></p>

<h1 align="center">Sada · صدى</h1>

<p align="center"><b>Voice notes that think on your phone.</b><br>
Record in Arabic or English. Sada writes the transcript, a summary and your to-dos, and finds any note by what it meant.<br>
No server, no account. Nothing you say leaves the device.</p>

<p align="center">
<img src="docs/screenshots/home.png" width="23%" alt="Notes list">
<img src="docs/screenshots/record.png" width="23%" alt="Recording">
<img src="docs/screenshots/detail.png" width="23%" alt="Note detail">
<img src="docs/screenshots/models.png" width="23%" alt="Model manager">
</p>

## What it does

- **Record anywhere.** 16 kHz WAV with a live waveform, pause and resume, and a foreground notification so recording keeps going with the screen off. A home-screen widget starts a note in one tap.
- **Offline transcription.** Whisper (base or small, int8) through sherpa-onnx, with Silero VAD to split speech into short chunks. Works for Modern Standard Arabic, Maghrebi and Egyptian dialects, and English, with automatic language detection.
- **Summary and tasks.** A small instruct model (Qwen 3.5 0.8B or Qwen 2.5 1.5B, GGUF, via llama.cpp) returns a title, a two-sentence summary, a checklist of action items with due words, and tags, constrained to a JSON schema. With no model, a rule-based fallback still pulls out tasks from cue phrases like "I need to", "لازم", "خاصني", "يجب أن".
- **Search by meaning.** EmbeddingGemma 2 vectors (256 dims) stored next to each note. Exact keyword hits rank first, then notes that mean the same thing. Arabic search folds hamza forms, taa marbuta and harakat.
- **Transcript synced to audio.** The playing word is highlighted, tapping a word seeks to it, find-in-transcript puts markers on the waveform, and any line can be corrected by hand.
- **Models on your terms.** Nothing is bundled. Each model downloads on first use with progress, speed and time left, survives pauses and app restarts (HTTP range resume), and is checked against a pinned SHA-256 before use.
- **Share** as plain text, Markdown (with checkboxes and timestamps) or the original audio.
- **English and Arabic** (full right-to-left), light and dark themes with a circular reveal from the tap point.

## Architecture

```mermaid
flowchart LR
  subgraph UI[Flutter UI · Riverpod]
    Rec[Record screen] --> RC[RecorderController]
    Home[Notes + search]
    Detail[Note detail + player]
    Models[Model manager]
  end
  RC -- WAV + peaks --> Repo[(SQLite<br>NoteRepository)]
  RC -- enqueue --> P[Pipeline queue]
  P -- 1 transcribe --> STT[SpeechToText<br>sherpa-onnx Whisper + VAD<br>background isolate]
  P -- 2 think --> Brain[NoteBrain<br>llama.cpp GGUF · JSON schema<br>or HeuristicBrain]
  P -- 3 index --> Emb[Embedder<br>EmbeddingGemma 2]
  P -- save after each step --> Repo
  Repo -- change stream --> Home
  Home -- query vector --> Emb
  Models --> Store[ModelStore<br>resume · SHA-256]
  Store -. files .-> STT & Brain & Emb
```

- `lib/features/ai/`: engines behind small interfaces (`SpeechToText`, `NoteBrain`, `Embedder`), so the pipeline, tests and fallbacks don't care which model runs.
- `lib/features/pipeline/`: one queue, transcribe → think → index, writing to the database after each step. Notes interrupted by a crash or a killed app are recovered on start; notes recorded before a speech model existed wait and run once it is installed.
- `lib/features/models/`: a catalog with pinned URLs, sizes and hashes; a resumable downloader; a Riverpod notifier for progress.
- `lib/core/theme/`: design tokens (palette, spacing, radii, motion). See [docs/DESIGN.md](docs/DESIGN.md).

## Tech decisions

The short version. The reasoning, alternatives and trade-offs are in [DECISIONS.md](DECISIONS.md).

| Area | Choice | Why |
|---|---|---|
| App | Flutter, Riverpod 3, sqflite | One codebase for Android and iOS; Riverpod keeps engines lazy and disposable |
| Speech | sherpa-onnx + Whisper int8 + Silero VAD | Prebuilt native libs for Android and iOS, Arabic dialect coverage, runs in an isolate |
| LLM | llamadart (llama.cpp) + Qwen 3.5 0.8B Q4_K_M | Prebuilt runtimes, JSON-schema output, 0.5 GB that fits mid-range phones |
| Search | EmbeddingGemma 2 + cosine in Dart | 175 MB, multilingual, a few hundred notes need no vector DB |
| Fallback | Heuristic brain | The app is useful before any LLM is downloaded |
| Privacy | No analytics, no cloud backup, no network except model downloads | Audio and models live in app-private storage. On Android 12 and later, notes can move when a new phone is set up directly from the old one; models are downloaded again |

## Build

Requires Flutter 3.50 or newer.

```bash
flutter pub get
flutter test
flutter run            # debug on a device or emulator (arm64 or x86_64)
flutter build apk --split-per-abi --target-platform android-arm64,android-x64   # release, signed with android/key.properties if present
```

Release builds run on GitHub Actions: `npm run release` bumps the version, and the `Release` workflow builds the signed APK and attaches it to `vX.Y.Z`.

## Tests

94 tests: transcript timing and tap-to-seek lookup, recovery after a kill (WAV repair, crash counts), the
processing queue (deleting, renaming and ticking while a note processes, cancelling, re-summarising), database
migrations, the recorder (calls, Done from the notification, back, a mic that fails to open), pinned model links with mirror fallback and
free-space checks, task cues with negative cases, colour contrast in both themes, the heuristic brain in English and Arabic dialects, LLM output parsing, hybrid search ranking, the note database, resumable downloads with SHA-256 checks and a stalled connection against a local server, silence detection before Whisper, recorder maths, export formats, and widget tests for the main screens in English, Arabic RTL and dark mode.

## Licences

Code: all rights reserved (private portfolio project). Fonts: IBM Plex Sans Arabic and IBM Plex Mono, SIL OFL 1.1 (`assets/fonts/OFL.txt`). Models are downloaded from their publishers and keep their own licences (Whisper: MIT, Qwen: Apache 2.0, EmbeddingGemma: Gemma terms).
