# Next steps on the Mac

Written for a Claude Code session running on the user's Mac. Work through
these in order. Follow `CLAUDE.md` (commit and push after each meaningful
change). Everything in `Packages/TimingKit` except `AudioIO` was built and
tested on Linux; **nothing in `App/` or `Sources/AudioIO` has ever been
compiled**, so expect compile errors there.

## 1. Tooling

```sh
xcode-select -p            # Xcode must be installed (iOS 17+ SDK)
brew install xcodegen      # if missing
```

## 2. Package tests on macOS

```sh
cd Packages/TimingKit
swift build && swift test  # expect 110 passing, as on Linux
```

Fix anything macOS-specific before going further.

## 3. Generate and build the app

```sh
xcodegen generate
xcodebuild -project TimingTrainer.xcodeproj -scheme TimingTrainer \
  -destination 'platform=iOS Simulator,name=iPhone 16' build
```

Fix compile errors until it builds cleanly. Never edit the generated
`.xcodeproj`; change `project.yml` or the sources. The code its authors were
least sure of:

- **AudioIO** (`Packages/TimingKit/Sources/AudioIO`): the `AVAudioSinkNode`
  closure (`UnsafeMutableAudioBufferListPointer`, `_withUnsafeGuaranteedRef`,
  `AudioTimeStampFlags.hostTimeValid`), `dst.update(from:count:)` when filling
  click buffers, `AVAudioApplication.shared.recordPermission` cases,
  `utsname` decoding.
- **App/Design + Home/Calibrate/Live**: `keyframeAnimator` / `phaseAnimator`
  usage, the `CountUpText` Animatable modifier, `sensoryFeedback(trigger:)`
  returning `SensoryFeedback?`, Double/CGFloat mixing in `Canvas` code,
  `@State` holding an `@Observable` `AppModel` with a `@MainActor` default
  argument.
- **App Summary/History**: `SessionStripView` Canvas helpers, `let`s inside
  the `GeometryReader` in `StageBarsView`, `HistoryView` toolbar placements and
  `navigationDestination(for: UUID.self)`, `case 85...:` on an `Int`.

Commit and push once it builds.

## 4. Run in the Simulator

The simulator uses `SimulatedSessionEngine` (a simulated drummer), so every
screen works without audio hardware. Check each flow:

1. Home: drag the tempo, switch Standard / Dropout, Start.
2. Calibrate: 12 pulses, then a checkmark.
3. Live: count-in, beat pulse, mic waveform scrolling with each hit, dots on the strip, running number. Dropout
   steps down to silence and keeps going until **Stop** is tapped.
4. Summary: count-up, verdict, strip, stage bars (Dropout), confetti only for
   a tight session.
5. History: the session is listed; tap opens it; long-press deletes.

Also check every `#Preview` renders. Fix and push.

## 5. On an iPhone

Set a development team in Xcode, run on a device, and work through
`docs/DEVICE_TESTING.md` in order. Record results in that file (or a new
`docs/DEVICE_RESULTS.md`), fix what fails, and push.

Reminders for device work:
- Speaker route only. Headphones must be refused; with AirPods connected the
  click should stay on the speaker (verify).
- No calibration fallbacks: a failed calibration means retry or don't play.
- The `-simulatedAudio` launch argument runs the simulated drummer on a
  device, to separate UI problems from audio problems.

## 6. Open product question

See "Open questions" at the end of `docs/PLAN.md`. Ask the user rather than
deciding.
