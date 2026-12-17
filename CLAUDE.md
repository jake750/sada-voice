# Sada (صدى)

Flutter (Android first) offline voice notes: record → Whisper (sherpa-onnx) → summary/tasks (llamadart GGUF) → hybrid search (EmbeddingGemma). No server, no account.

## Map
- `lib/features/ai/` engines behind interfaces (`SpeechToText`, `NoteBrain`, `Embedder`); `HeuristicBrain` is the no-model fallback.
- `lib/features/pipeline/pipeline.dart` queue: transcribe → think → index, writes after every step.
- `lib/features/models/` catalog (pinned URLs + SHA-256), resumable downloader, manager.
- Design tokens: `lib/core/theme/` (see `docs/DESIGN.md`). Decisions: `DECISIONS.md`.
- Strings: `lib/l10n/app_en.arb` + `app_ar.arb`, run `flutter gen-l10n`.

## Checks (same as CI)
`flutter analyze` and `flutter test` must pass before pushing.

## Releases
- Push straight to `main`, no PRs.
- `npm run release [patch|minor|major|X.Y.Z]` bumps `pubspec.yaml` (+ About row), commits, pushes. CI (`release.yml`) builds the signed APK and publishes `vX.Y.Z`.
- Signing secrets come from `scripts/setup-signing.ps1` (the user runs it once). Keystore: `~/.android/sada-release.keystore`, never committed.
- After a release watch both `Release` and `Check` runs.
