# Sada · صدى: design direction

## Research notes (what we borrowed, and from where)

| Reference | Pattern worth borrowing |
|---|---|
| Google Recorder (Pixel) | Transcript is the scrubber: words light up as audio plays, tap a word to seek, search matches are marked on the playback bar |
| Apple Voice Memos (iOS 18) | One big record control at the bottom of the list; transcript and waveform are two views of the same recording; current word highlighted |
| Whisper Memos | Summary "tabs" that sit beside the transcript; action items pulled out of the talk |
| Just Press Record | Recording starts with a single tap, zero setup screens before the first note |
| Otter | Processing state is visible per note in the list (no silent spinners) |

Mistakes the good ones avoid and we avoid too: no account wall before the first recording, no modal "processing…" that blocks the app, never lose a recording if the app is killed (file is written while recording, the note row exists from second one).

## Direction

- **Product.** A voice notebook that turns spoken thoughts in Arabic or English into a transcript, a summary and a task list, entirely on the phone.
- **Character.** Intimate, exact, a little warm.
- **World.** A desk lamp at night, a tape recorder, ink on paper. Sada (صدى) means echo.
- **Moments.** (1) The record screen: a live ink waveform and the echo rings around the record button, driven by the voice. (2) The transcript while playing: the current word carries a marker-pen highlight that travels with the audio.
- **Signature.** Echo rings: concentric rings that ripple out from the record control while it listens, and appear (still) on the app icon and the empty state. Used nowhere else.

## Tokens

- Neutrals: warm ink ramp. Light: paper `#F6F4EF`, surface `#FFFFFF`, raised `#EFECE5`, text `#1B1A17 / #5C5850 / #6E6A61`. Dark: `#121211`, `#1A1918`, `#232220`, text `#EDEBE6 / #A8A39A / #8E8980`.
- Accent: ember `#E0532F` (record, primary action, active word). On light text use `#B23E1F` (contrast ≥ 4.5:1).
- Semantic: done green `#35784C`, error `#BC3F2C` toned to the palette.
- Type: IBM Plex Sans Arabic (Latin + Arabic in one family), IBM Plex Mono for timers and durations (tabular). Weights 400/500. The 600 file ships for the phone's "bold text" setting, which would otherwise be drawn as a smeared 500.
- Spacing: 4 pt grid; page edges 20, cards 16–20 padding, list gap 12.
- Radius: controls 12, cards 20, sheets 28. Nested radii respected.

## Motion tokens (lib/core/theme/motion.dart)

| Token | Use | Flutter |
|---|---|---|
| bounce | appear, open, pop | 420 ms, `Cubic(.34, 1.56, .64, 1)` |
| soft | move, layout | 360 ms, `Cubic(.22, 1.2, .36, 1)` |
| exit | close | 260 ms, `Cubic(.36, 0, .66, -.56)` (≈30 % faster than open) |
| press | tap feedback | 140 ms ease-out, scale .94 |

Rules: strong bounce only on the main element of a moment (record button, sheet). Text being read never bounces. Lists stagger 50 ms, max 8 items. Every motion collapses to a short fade when the OS asks for reduced motion (`MediaQuery.disableAnimations`).
