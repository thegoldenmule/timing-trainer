# Drum Timing Trainer — App Vision

An iOS app that helps drummers find out how tight their time really is. You play
along to a metronome on a drum pad (or anything that makes a sharp sound), the
app listens through the microphone, and it tells you how many milliseconds
ahead of or behind the beat each hit landed.

## Core idea

1. The app plays a click at a tempo you choose.
2. You play along.
3. The app detects each of your hits from the mic input, matches it to the
   nearest expected beat, and measures the offset (negative = rushing,
   positive = dragging).
4. When you stop, you get a summary of how you did. Summaries are saved to a
   simple history list.

No accounts, no progress tracking or long-term analytics: just one-off tests
you start and stop when you like, and a history you can scroll through.

## Key pieces

### 1. Latency calibration

Phone audio has delay on both ends (output to speaker/headphones, mic to app),
and it varies a lot by route: built-in speaker, wired headphones, Bluetooth.
To get honest millisecond numbers the app has to measure this.

- Before a session (or when the audio route changes), the app plays a few
  clicks and listens for them through the mic.
- The gap between when it scheduled each click and when it heard it is the
  round-trip latency. Average it and subtract it from every measured hit.
- Store the calibration per audio route so it isn't needed every time.
- Caveat: with headphones the mic can't hear the click, so calibration
  may need a fallback (e.g. a "tap along to calibrate" mode, or a known
  per-device output latency value from the system plus input latency).

### 2. Hit detection

- Onset detection on the mic signal: find the sharp attack of each stroke.
- Needs to be robust to room noise and to the metronome's own click leaking
  into the mic (ignore or subtract known click times when using the speaker).
- Timestamp each onset in the same clock as the scheduled clicks
  (audio sample time, not wall-clock time).

### 3. Matching and scoring

- Expected hit times come from a grid generator (for v1: one point per
  beat; later: subdivisions, see below).
- Each detected hit is paired with the closest expected beat (within a
  window, e.g. ± half a beat). Hits with no beat nearby are ignored or
  counted as extra.
- Offset per hit in ms after the latency correction.

### 4. Session summary

Shown when a test ends and saved to history:

- Date, mode, tempo, duration
- Average offset (do you tend to rush or drag?)
- Consistency (standard deviation of offsets)
- Number of hits / missed beats
- A simple timeline chart of offset per hit

## Test modes

### Standard
Fixed tempo set at the start. The click plays every beat for the whole test.

### Fading click
Tests your internal clock. The click gradually thins out while you keep
playing quarter notes:

1. Quarter notes (every beat)
2. Half notes
3. Whole notes (once per bar)
4. Once every two bars
5. Silence

The app still knows where every beat should land, so it keeps scoring you
through the sparse and silent stretches. The summary shows offset per stage,
so you can see exactly where your time starts to drift.

Stage lengths can start as a fixed number of bars each; making them adjustable
can come later.

## Look and feel

Simple, clean and vibrant. Bright colors on a dark background, very little text,
very few controls. Visual feedback does the talking. The style comes from
Terminal Wrapped (`thegoldenmule/terminal-wrapped`, see
`docs/plans/ui-design.md` §3 there).

### Principles

- **One thing per screen.** Each screen has one job and one main action.
- **Show, don't tell.** A hit is a dot, a glow or a color, not a sentence.
  Numbers are big and few.
- **Few controls.** Home is a tempo, a mode toggle and a big start button.
  Everything else can wait or doesn't exist.
- **Feedback you can read from the drum stool.** The live screen has to be
  readable at arm's length, mid-groove, with a glance.

### Palette (borrowed from Terminal Wrapped)

| Role | Color |
|---|---|
| Background | `#020617` (slate-950), surfaces `#0b1120` |
| Brand gradient | purple `#a855f7` → teal `#14b8a6` → green `#22c55e` |
| Text | `#f8fafc`; secondary `#94a3b8` (slate-400, the minimum for small text) |
| On the beat | green `#22c55e` / `#34d399` |
| A little off | amber `#fcd34d` |
| Way off | orange `#fb923c` → red `#ef4444` |
| Rushing / dragging accents | blue `#38a3f5` (ahead) / coral `#df7a52` (behind) |

Color shows how close a hit was. Position (left = early, right = late) shows
the direction, so the screen never relies on color alone.

Soft glows behind key elements, e.g. `0 0 32px -4px` of the accent color at
about 45% opacity.

### Typography

- System font (SF Pro), **black weight, tabular numbers** for the big stats
  (`+12 ms`, the tempo).
- Small all-caps eyebrow labels with wide letter spacing (`RUSHING`,
  `STAGE 3 · WHOLE NOTES`).
- The headline number can use the brand gradient as its fill.

### Key screens

1. **Home:** a big tempo number (drag or scroll to change), a two-option mode
   switch (Standard / Fading), a big glowing Start button, and a small history
   icon. Nothing else.
2. **Calibrate:** a single pulsing circle while the app listens to its own
   clicks, then a checkmark. Happens automatically when needed.
3. **Live session:**
   - A beat pulse in the center that flashes on each click (and fades out
     with the click in Fading mode, leaving a faint ghost where the beat is).
   - A horizontal timing strip: the center line is "on the beat" and each hit
     drops a dot left (early) or right (late), colored by accuracy, fading
     over a few seconds so you see the recent spread.
   - One big running number: the current average offset (`−8 ms`).
   - Tap anywhere (or a single stop button) to end.
4. **Summary card:** in the Wrapped style. The headline number counts up
   (average offset), with one word under it (`RUSHING` / `DRAGGING` /
   `LOCKED IN`), a consistency score, and the timing strip for the whole
   session. For Fading mode, one small bar per stage shows where the drift
   began. Confetti only for a genuinely tight session, so it still means
   something.
5. **History:** a scrolling list of compact cards (date, tempo, mode, the big
   number in its accuracy color). Tap one for its full summary card.

### Motion

- Numbers count up when they appear; cards slide up and fade in.
- Hits pop in with a quick spring; the beat pulse is a short scale/glow.
- Respect Reduce Motion: show final states without animation.

## Later: playing subdivisions over the click

Not for the first version, but the design should leave room for it. The
drummer plays something busier than the click, e.g. the click plays quarters
and you play eighths, sixteenths or triplets, and the app still scores every
note against where it should land.

- **The idea:** score hits against a grid of subdivision points inside each
  beat, not just the clicks. Quarter-note scoring is the same thing with one
  point per beat.
- **Finding the subdivision:** for each stretch of playing (say a beat or a
  bar), try candidate grids (1, 2, 3, 4, 6 points per beat) and pick the one
  that explains the hits best. The penalty for a finer grid keeps it from always
  choosing sixteenths. That lets you switch feels mid-session (straight
  sixteenths into a triplet fill) without telling the app.
- **Simpler first step:** let the drummer pick the subdivision before the test
  and only detect it automatically later.
- **Feedback:** the summary can break down accuracy by beat position (e.g.
  "the 'e' and 'a' of each beat rush"), which is where a lot of real timing
  problems hide.
- **Build implication now:** keep the "expected hit times" as their own piece
  (a grid generator) separate from detection and scoring, so subdivisions plug
  in later without rewriting the matcher.

## Out of scope (for now)

- Speed-up / tempo-ramp drills
- Accounts, cloud sync, long-term progress tracking
- Odd time signatures and complex patterns (subdivisions are planned, see above)
- MIDI or e-kit input (could be a nice later add, since it skips the mic
  detection problem entirely)

## Technical starting point

- Swift + SwiftUI
- `AVAudioEngine` for both playing the click (sample-accurate scheduling via
  `AVAudioPlayerNode`) and capturing the mic, so both share one sample clock
- `AVAudioSession` with a low I/O buffer duration for low latency; read
  `outputLatency` / `inputLatency` and watch route-change notifications
- Onset detection: start simple (energy/amplitude envelope with threshold and
  refractory period), improve if needed (spectral flux)
- Persistence: SwiftData (or a small JSON file) for session summaries

## Rough build order

1. Metronome that plays sample-accurately at a chosen tempo
2. Mic capture + onset detection, printing hit timestamps
3. Latency calibration
4. Matching hits to beats and computing offsets
5. Live session screen + summary screen
6. History list
7. Fading click mode
