# Build plan

Merged from three planning passes (audio, timing model, app/UI). `VISION.md`
says *what*; this says *how* and *in what order*. Update it when decisions
change.

## Decisions (resolving where the three plans differed)

| Topic | Decision |
|---|---|
| Repo layout | One local package `Packages/TimingKit` + an XcodeGen app in `App/`. `TimingTrainer.xcodeproj` is generated, never committed. |
| Minimum OS | iOS 17, iPhone, portrait, dark only. Swift 6 tools; Swift 5 language mode in the package where strict concurrency gets in the way. |
| Time unit | **Session samples** (Double) at the hardware rate. Sample 0 = host time `T0` when the click player starts. Clicks are scheduled at `Int64` rounded positions; expected times stay unrounded Doubles. Times are always computed as `origin + k·samplesPerBeat`, never accumulated. |
| Sign | `offsetMs = (hit − expected)/sr·1000`. Negative = early (rushing). |
| Latency | One measured round-trip residual `R` per audio route, applied to onsets before matching. The detector used for calibration and for hits is the same, so its fixed delay cancels. |
| Click vs expected | `ClickSchedule` decides what is *heard*. `ExpectedTimeline` decides what is *expected* (from the pattern). Nothing assumes hits land on clicks. |
| Count-in | One bar of clicks before beat 0, never scored. (Added to VISION.md.) |
| Matching | `NearestMatcher` first (greedy, ±half-gap windows). `AlignmentMatcher` (monotonic Viterbi-style, tracks drift through silence) produces the final summary. `LiveTracker` runs the same alignment one hit at a time for the live screen, so the running mean agrees with the summary (earlier matches can be revised as hits arrive). A tap that breaks away from the player's line costs a flat 4 and leaves the line where it was, up to 0.4 of a gap (max 250 ms). Whether anyone was playing is judged with breakaways off, so room noise isn't scored. |
| Verdict | `T = max(8 ms, 1.5% of a beat)`. Rushing if mean < −T and significant; dragging if > +T; otherwise locked in; fewer than 8 matched hits = not enough data. |
| Accuracy colors | `AccuracyBand` from \|offset\|: ≤10 ms on beat (green), ≤25 slightly off (amber), ≤50 off (orange), >50 way off (red). Constants in one struct, pure logic in TimingCore. |
| Confetti (`isTight`) | ≥32 matched hits, ≥30 s, \|mean\| ≤ 5 ms, sd ≤ 12 ms, misses and extras ≤ 5% each; Dropout also needs every reached stage \|mean\| ≤ 15 ms and the silence stage reached. Tunable constants. |
| Persistence | One JSON file per session in Application Support (`HistoryStore` in TimingCore, Linux-testable). No SwiftData. Settings in UserDefaults; calibrations in a small JSON store. |
| Dropout default | quarters 4 bars → halves 4 → wholes 4 → every two bars 4 → silence until the user stops. Steps switch instantly; the click never fades in volume. No session ever ends on its own. |
| Real-time audio | Input via `AVAudioSinkNode` (fallback `installTap`) copied into a lock-free SPSC ring (swift-atomics). Detection, mapping and matching run off the audio thread. |
| Live UI feed | Matched hits go into a small lock-guarded `HitRingBuffer` that the Live screen drains each frame in a `TimelineView` + `Canvas`. Dots don't go through Observation. |
| Click sound | (Approved by the user.) Short tonal burst (≈2.5 kHz + 5 kHz partial, ≤1 ms attack, ~25 ms decay) so the hit detector can notch it out on the speaker route. |
| Stop | A Stop button on the Live screen. No tap-anywhere. |
| App name | **Dropout: Drum Trainer** on the App Store, **Dropout** under the icon (was "Timing Trainer"). The bundle ID, target, scheme, modules and repo keep the old name. |
| Mode name | The step-down mode is called **Dropout** (was "Fading"). |
| Own click | `ClickTracker` learns the click live (median of recent windows that agree), subtracts it at any volume, gates what is left, and moves zero to its real arrival (`offsetSamples`, on top of `R`). Results are saved as `clickChecks`. |
| Live waveform | A basic scrolling waveform of the raw mic input on the Live screen, fed by `MicLevelMeter` (5 ms peak buckets) on `LiveSession.mic`. |

## Package: `Packages/TimingKit`

| Target | Contents | Builds on Linux |
|---|---|---|
| `TimingCore` | TempoGrid, TimeSignature, Pattern + presets, Stage/StageMap/ClickSchedule, ExpectedTimeline, matchers, LiveTracker, OffsetStats, Scorer, Verdict, AccuracyBand, OffsetFormatter, SessionSummary, HistoryStore | yes |
| `TimingSimulation` | Seeded RNG, `SyntheticPerformer` (generates hits with bias / jitter / drift / misses / extras) | yes |
| `AudioCore` | Biquad, envelope followers, RobustStats, InputRing (SPSC), TimelineMapper, ClickRenderer, ClickScheduler (lookahead windowing over `ClickSchedule`), EnergyOnsetDetector + SubSampleLocator, ClickBleedModel, LoopbackCalibrator, TapAlongCalibrator, LatencyEstimator, RouteKey, CalibrationRecord + store, `SimulatedAudioIO` | yes |
| `SessionKit` | The protocols the app depends on (`SessionEngine`, `LiveSession`, `LiveHit`, `EngineEvent`), `HitRingBuffer`, `MatchingWorker`, `SimulatedSessionEngine` | yes |
| `AudioIO` | AVAudioSession / AVAudioEngine adapters, `MachHostClock`, the real `SessionEngine` | iOS only (`#if canImport(AVFoundation) && os(iOS)`) |

Dependencies: `TimingSimulation → TimingCore`, `AudioCore → TimingCore`,
`SessionKit → TimingCore, TimingSimulation`, `AudioIO → AudioCore, SessionKit, TimingCore`.

## App: `App/`

```
App/TimingTrainerApp.swift
App/PrivacyInfo.xcprivacy   no tracking, no collected data; UserDefaults and boot time reasons
App/Flow/      AppModel, RootView, SessionController, Route
App/Screens/   Home/ Calibrate/ Live/ Summary/ History/ Permission/
App/Design/    Palette, AccuracyColor, Typography, Glow, GradientText, Eyebrow, CountUpText, Motion, Haptics
App/Preview/   PreviewFixtures
project.yml    XcodeGen spec (iOS 17, mic usage string, portrait, dark, no background audio)
```

Flow: Home → (mic permission) → (Calibrate if no valid calibration for the route) →
Live (count-in, tap to stop) → Summary → Home. If the mic is refused, a screen
offers Settings or a way back to Home. History opens from Home as a
full-screen cover, with a privacy policy link at its foot. Interruptions, route changes and backgrounding end the
session (partial summary saved if ≥ 8 matched hits). The simulator and
previews use `SimulatedSessionEngine`; on a device, the `-simulatedAudio` launch
argument does too, in debug builds only.

Screen details, motion and tokens: see VISION.md "Look and feel"; the UI
planning notes are summarised in each screen's file header as it's built.

## Work breakdown

Linux can build and test everything except `AudioIO` and `App/`. Those are
written here but can only be compiled on a Mac.

### Wave 0 — serial (scaffold, done before fan-out)
- Package with all five targets and placeholder tests; `swift build && swift test` pass on Linux.
- `project.yml`, a minimal app that shows a dark screen, `.gitignore`.
- Shared contract code that several streams need from day one:
  `TempoGrid`, `TimeSignature`, `ClickEvent`, `DetectedHit`, `AccuracyBand`,
  and the `SessionKit` protocols (`SessionEngine`, `LiveSession`, `LiveHit`, `EngineEvent`).

### Wave 1 — parallel (independent directories)
| Stream | Scope | Verify |
|---|---|---|
| **A. Timing model** | TimingCore steps: Pattern + presets, Stage/StageMap/ClickSchedule, ExpectedTimeline, TimingSimulation, NearestMatcher, OffsetStats/Scorer/Verdict/SessionSummary, OffsetFormatter, HistoryStore | `swift test` (Linux) |
| **B. Audio DSP** | AudioCore: Biquad/envelopes/RobustStats, InputRing, TimelineMapper, ClickRenderer, ClickScheduler, EnergyOnsetDetector + SubSampleLocator, ClickBleedModel, calibrators, CalibrationRecord/store, SimulatedAudioIO | `swift test` (Linux), synthetic signals |
| **C. Design system + screens** | App/Design, Home, Calibrate, Live views (against SessionKit protocols and fake data), PreviewFixtures | Mac only: previews/simulator |
| **D. iOS audio adapters** | AudioIO: AVAudioSession controller, AVAudioEngine graph (player + sink node), MachHostClock, interruption/route handling | Mac + device only |

### Wave 2 — parallel (needs Wave 1)
| Stream | Scope | Depends on |
|---|---|---|
| **E. Alignment + live tracking** | AlignmentMatcher, LiveTracker, full matching test suite (drift in silence, dense patterns, swing), end-to-end simulated Dropout session | A |
| **F. Session plumbing** | SessionKit: HitRingBuffer, MatchingWorker, SimulatedSessionEngine (driven by TimingSimulation + TimingCore) | A |
| **G. Summary + History UI** | Summary card, StageBars, session strip, confetti gate, History list/detail/delete | A (SessionSummary), C |

### Wave 3 — serial (integration)
- Real `SessionEngine` in AudioIO wiring D + B + A + F; SessionController and AppModel wired to it; mic permission + MicDenied screen; calibration flow.
- Full `swift test`; update CLAUDE.md with build/test commands; a device test checklist (`docs/DEVICE_TESTING.md`).

### Later (on a device, by the user)
- Audio lab screen checks: click jitter, T0 alignment, mapping drift, loopback spread.
- End-to-end accuracy against a known-offset source; tune detector, thresholds and matcher parameters.
- Spectral-flux detector only if the energy detector fails the on-device criteria.

## Status (2026-12-21)

| Stream | State |
|---|---|
| Wave 0 scaffold | done |
| A timing model | done (merged) |
| B audio DSP | done (merged) |
| C design system + Home/Calibrate/Live | done; checked in the simulator |
| E alignment + live tracking | done (merged); MatchingWorker uses AlignmentMatcher + LiveTracker by default |
| F session plumbing | done (merged); the simulator runs on `SimulatedSessionEngine` |
| G Summary + History UI | done; checked in the simulator |
| D iOS audio + real engine | runs on a device; detection has problems (see Known gaps) and `docs/DEVICE_TESTING.md` |

Package: 138 tests passing on macOS (`swift test --parallel`).

### Known gaps
- **Own click scored as hits (fix needs a device check):** in a silent session
  the click was 21 dB louder than at calibration, past the old canceller's 8 dB
  limit, so it scored 304 "hits". `ClickTracker` replaces it; simulated from -6 to +30 dB.
- **Click changes as the phone moves (needs a device check):** build 3 still
  scored itself in silent runs, more so over time. It kept the cleanest click it
  had learned, which went stale when the phone moved. Now it re-learns whenever
  recent clicks predict each other better, the gate follows what removal really
  leaves behind, and quiet onsets repeatedly within 0.6 ms of the click are
  treated as the click. `SimulatedAudioIO` can now move the phone.
- **Quiet taps near the click:** in simulation, taps far quieter than the click
  can still be lost in what's left of it (about 4 in 60). Loud taps while the
  phone keeps moving let a few click leftovers score (about 2% of taps).
- **Room sounds as hits:** the session detector now needs 20 dB over the noise
  floor (was 3), and sessions with under 25% of notes played aren't scored.
  Very soft taps far from the phone may be missed.
- `.measurement` mode may lower the speaker volume on iPhones; not compared yet.
- The rest of `docs/DEVICE_TESTING.md` hasn't been worked through.

### Changes from the plan made while building
- **Onset detection** compares hop energy with energy 2–3 hops earlier (the
  fast/slow envelope ratio double-triggered on hit tails). Measured on
  synthetic signals: 100% recall and ≤0.05 ms median error at ≥25 dB peak SNR,
  94% at 20 dB, poor at 15 dB (spectral flux is the fallback if devices need it).
- **Click rejection** on the speaker route needs template subtraction (notches
  alone left on-beat hits undetectable). This buffers input, so live dots
  arrive about **40 ms later** than the hit. Scoring is unaffected.
- **TimelineMapper** has a shared-clock model for built-in/wired routes and an
  output-clock fit for Bluetooth, because assuming the nominal sample rate
  drifts ~12 ms over 10 minutes at a 20 ppm mismatch.
- **AlignmentMatcher** gates widened (0.75 of a gap, σ 0.35) so uniformly late
  dense patterns align correctly.
- **Host clock**: everything uses mach host ticks on Apple platforms.
- **Calibration (decided):** the app must hear its own click, so only the
  built-in speaker with the built-in mic is supported. Headphones and Bluetooth
  are refused. A failed calibration means retry or don't play: the tap-along
  calibrator, the earbud loopback and the reported-latency estimates were
  removed, and `start` throws if there's no valid calibration.

## Open questions (product)
1. A session cut short by an interruption (phone call, route change) is
   currently saved if it has at least 8 matched hits. Assumed yes; confirm.
