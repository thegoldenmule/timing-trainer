# Dropout: Drum Trainer

An iOS app that trains drummers' timekeeping. It plays a metronome, listens to
the drummer through the mic, and shows how many milliseconds ahead of or behind
the beat each hit lands. **Read `VISION.md` first.** It is the source of truth
for what the app does, how it should look, and what is deliberately out of
scope.

## Working rules

- **Always commit and push.** After each meaningful change, commit with a clear
  message and push to the remote right away. Sessions run in throwaway
  containers, so unpushed work is lost.
- **Everything goes in `main`.** Work, commit and push there directly. No
  feature branches, worktrees or pull requests. If a subagent needs an isolated
  copy, bring its work into `main` and remove the copy before finishing.
- **Always upload to TestFlight.** After every change to the app, once it's
  committed and pushed, upload a new build without asking (steps in
  `docs/TESTFLIGHT.md`) and say which build number to install. It's the only
  way the user can test. Docs-only changes don't need a build. Without a Mac,
  say that the build still has to be uploaded.
- Keep `VISION.md` current: when a decision changes the product (a new mode,
  a dropped feature, a new screen), update it in the same commit.
- Don't build what `VISION.md` lists as out of scope or "later" unless asked.
  Do keep the structure ready for it (see "Architecture" below).

## Layout and commands

- `docs/PLAN.md`: the build plan, decisions and work breakdown.
- `docs/TESTFLIGHT.md`: how to build and upload to TestFlight.
- `docs/MAC_NEXT_STEPS.md`: what to do next on a Mac (build, simulator, device).
- `Packages/TimingKit`: Swift package. `TimingCore`, `TimingSimulation`,
  `AudioCore` and `SessionKit` are pure Swift and build on Linux; `AudioIO`
  is iOS only (files wrapped in `#if canImport(AVFoundation) && os(iOS)`).
  - Build and test: `cd Packages/TimingKit && swift build && swift test`
- `App/`: the SwiftUI app. `project.yml` is the XcodeGen spec; the
  `.xcodeproj` is generated and never committed. On a Mac:
  `brew install xcodegen && xcodegen generate && open TimingTrainer.xcodeproj`.
  Never edit the generated project by hand.

## Product principles (short version)

- Very simple: few screens, few controls, very little text.
- Bright, vibrant colors on a dark background (palette in `VISION.md`, borrowed
  from Terminal Wrapped). Feedback is visual: dots, glows, color, big numbers.
- Readable at a glance from the drum stool.
- No accounts, no long-term analytics. Just one-off tests and a history list of
  summaries.

## Tech stack

- Swift + SwiftUI, iOS only.
- `AVAudioEngine` for both click playback (`AVAudioPlayerNode`, scheduled
  sample-accurately) and mic capture, so both share one sample clock.
- `AVAudioSession` with a low I/O buffer. Speaker route only: the app must
  hear its own click to calibrate, so headphones and Bluetooth are refused,
  and there are no calibration fallbacks (see VISION.md).
- SwiftData (or a small JSON store) for session summaries.

## Architecture

Keep these as separate, testable pieces:

1. **Clock / metronome:** schedules clicks; knows which beats are audible
   (Dropout mode only changes this).
2. **Expected timeline:** produces the expected hit times from tempo and
   pattern. v1 is "one note per beat", but later it must handle any pattern
   (swing, triplets, grooves with rests). Never hard-code "hits land on
   clicks" elsewhere.
3. **Onset detector:** turns mic audio into hit timestamps in sample time.
4. **Latency calibration:** measures round-trip delay per audio route.
5. **Matcher / scorer:** pairs hits with expected times, computes offsets,
   counts misses and extras, builds the session summary.
6. **UI:** SwiftUI views that only read state from the above.

All timing math happens in audio sample time, never wall-clock time.
Offsets are in milliseconds: negative = early (rushing), positive = late
(dragging).

## Testing

- Unit-test the pure logic (expected timeline, matcher, scoring, onset
  detection on recorded/synthetic buffers) with XCTest. These must not need a
  device or a microphone.
- Audio I/O and latency can only be checked properly on a real device; say so
  rather than claiming it works from the simulator.
- This repo may be worked on from Linux cloud sessions with no Xcode. In that
  case, keep the pure logic buildable as a Swift package where practical
  (`swift build` / `swift test`), and be explicit about what wasn't built or run.
