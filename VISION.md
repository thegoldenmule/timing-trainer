# Dropout: Drum Trainer — App Vision

An iOS app that helps drummers find out how tight their time really is. You play
along to a metronome on a drum pad (or anything that makes a sharp sound), the
app listens through the microphone, and it tells you how many milliseconds
ahead of or behind the beat each hit landed.

The App Store name is **Dropout: Drum Trainer**, and it says **Dropout** under
the icon. It shares that name with the Dropout test mode. The code still calls
the app `TimingTrainer`.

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
- **It keeps lining up while you play.** The app re-learns its own click from
  the count-in on, removes it from what it hears, and sets 0 ms to where the
  click is really heard. Your hits shift by the same amount, so changing the
  volume or moving the phone doesn't skew the numbers.
- **The app's click is never scored.** With nobody playing there is no result.
- **The app must hear itself.** Calibration only works when the mic can hear
  the click, so the app plays through the phone's speaker. Headphones and
  Bluetooth aren't supported: the app refuses to calibrate or play on them.
- **No fallbacks.** If calibration fails, you try again or you don't play.
  There is no tap-along mode and no estimate from the system's reported
  latencies.

### 2. Hit detection

- Onset detection on the mic signal: find the sharp attack of each stroke.
- Needs to be robust to room noise and to the metronome's own click leaking
  into the mic (ignore or subtract known click times when using the speaker).
- Timestamp each onset in the same clock as the scheduled clicks
  (audio sample time, not wall-clock time).

### 3. Matching and scoring

- Expected hit times come from a pattern timeline (for v1: one note per
  beat; later: any pattern, see below).
- Each detected hit is paired with the closest expected beat (within a
  window, e.g. ± half a beat). Hits with no beat nearby are ignored or
  counted as extra.
- Offset per hit in ms after the latency correction.
- **Bad taps count.** A tap far from the player's other taps is still scored as
  early or late if it's within 0.4 of a beat (250 ms at most) of an otherwise
  unplayed beat. Past that it's one missed beat plus one extra.

### 4. Session summary

Shown when a test ends and saved to history:

- Date, mode, tempo, duration
- Average offset (do you tend to rush or drag?)
- Consistency (standard deviation of offsets)
- Number of hits / missed beats
- A simple timeline chart of offset per hit

## Test modes

Every test starts with a one-bar count-in of clicks that isn't scored, and
every test runs until you tap Stop. Nothing ends on its own.

The click is a short, beepy tone. That sound lets the app filter its own
click out of what the mic hears.

### Standard
Fixed tempo set at the start. The click plays every beat for the whole test.

### Dropout
Tests your internal clock. The click steps down in rate while you keep
playing quarter notes. Each step switches straight to the next rate; the
click never fades in volume:

1. Quarter notes (every beat)
2. Half notes
3. Whole notes (once per bar)
4. Once every two bars
5. Silence, until you tap Stop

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
   switch (Standard / Dropout), a big glowing Start button, and a small history
   icon. Nothing else.
2. **Calibrate:** a single pulsing circle while the app listens to its own
   clicks, then a checkmark. Happens automatically when needed.
3. **Live session:**
   - A beat pulse in the center that flashes on each click. On beats with no
     click in Dropout mode it shows only a faint ghost where the beat is.
   - A basic scrolling waveform of the mic input (the last few seconds), so
     you can see what the app hears, your hits and the click included.
   - The waveform colors tell sounds apart: the app's own click is purple, your
     hits are green, and other room sound is gray. Each click also keeps a
     full-height purple tick, so it shows even when a hit lands on top of it. A small legend under it shows
     both, and flashes each time the app picks out its own click. It reads
     `CALIBRATING` with a spinner while it lines up to its click, at the start
     and whenever the sound changes (phone moved, volume changed), then
     `CLICK · 0 MS`, or `CAN'T HEAR CLICK`.
   - The average only shows while you're playing (four hits in the last eight
     beats). Otherwise it says `LISTENING`.
   - A horizontal timing strip: the center line is "on the beat" and each hit
     drops a dot left (early) or right (late), colored by accuracy, fading out
     over a few seconds so you see the recent spread. Marks along it give the
     scale in ms.
   - One big rolling number: the average offset of the last eight notes
     (`−8 ms`), so it follows you when you get back on track. The whole-session
     average is on the summary.
   - A Stop button ends the session. (A stick hitting the screen won't
     register on a capacitive touchscreen, so there's no need to guard it.)
4. **Summary card:** in the Wrapped style. The headline number counts up
   (average offset), with one word under it (`RUSHING` / `DRAGGING` /
   `LOCKED IN`), a consistency score, and the timing strip for the whole
   session. For Dropout mode, one small bar per stage shows where the drift
   began. Confetti only for a genuinely tight session, so it still means
   something.
5. **History:** a scrolling list of compact cards (date, tempo, mode, the big
   number in its accuracy color). Tap one for its full summary card. A small
   privacy policy link sits at the foot, also when the list is empty.

### Motion

- Numbers count up when they appear; cards slide up and fade in.
- Hits pop in with a quick spring; the beat pulse is a short scale/glow.
- Respect Reduce Motion: show final states without animation.

## Later: playing patterns over the click

Not for the first version, but the design should leave room for it. The click
only gives the pulse. The drummer plays a **pattern**, and the app scores each
note of that pattern against where it should land relative to the click, even
though most notes don't coincide with a click.

- **A pattern** is a list of note positions within a beat or a bar, as
  fractions of the beat. It can be anything:
  - straight quarters (`0`) or eighths (`0, 1/2`)
  - triplets (`0, 1/3, 2/3`)
  - swung eighths (`0, 2/3`, or another swing ratio)
  - a groove or figure spanning a bar or more, with rests, e.g. a basic rock
    beat or a syncopated phrase
- **Choosing the pattern:** the drummer picks it before the test from a small
  set of presets. A simple pattern editor (tap positions onto a bar grid) can
  come after that.
- **Scoring:** the pattern repeats over the click and gives the expected time
  of every note. Each detected hit is matched to its expected note and the
  offset measured as usual. Missed notes and extra hits are counted separately
  rather than skewing the timing numbers.
- **Feedback:** besides the overall offset, show accuracy per position in the
  pattern (e.g. "the swung 'and' is late", "the last note of the bar rushes").
  That's where a lot of real timing problems hide.
- **Maybe later still:** working out the pattern from what you play instead of
  having to pick it.
- **Build implication now:** keep "expected hit times" as their own piece (a
  pattern-driven timeline) separate from hit detection and matching. v1 is
  just the pattern "one note per beat", and the Dropout mode only changes
  which beats get a click, not what is expected from the drummer.

## Out of scope (for now)

- Speed-up / tempo-ramp drills
- Accounts, cloud sync, long-term progress tracking
- Odd time signatures and complex patterns (playing patterns over the click is planned, see above)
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
7. Dropout mode
