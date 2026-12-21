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

## Out of scope (for now)

- Speed-up / tempo-ramp drills
- Accounts, cloud sync, long-term progress tracking
- Subdivisions, odd time signatures, complex patterns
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
