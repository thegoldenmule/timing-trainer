# Device testing checklist

Everything audio-related can only be checked on a real iPhone. The simulator's
audio timing is not representative, and the simulator runs
`SimulatedSessionEngine` anyway. Work through this list in order: later checks
assume earlier ones pass. Record the device model, iOS version and route for
each result.

Pass criteria come from `docs/PLAN.md` and the audio plan. Where a check fails,
the "If it fails" column says what to look at first.

## 0. Build and run

| # | Check | Pass | If it fails |
|---|---|---|---|
| 0.1 | `xcodegen generate`, build for a device | Builds with no errors | AVFoundation signatures in `Packages/TimingKit/Sources/AudioIO` (written without a compiler) |
| 0.2 | First Start shows the mic permission prompt; deny it | Mic-denied screen, Open Settings works, granting and returning goes Home | `AVAudioSessionController.requestRecordPermission`, `SessionController.recheckPermission` |
| 0.3 | Simulator / `-simulatedAudio` launch argument (debug builds only) | Whole flow works with the simulated drummer | `EngineFactory` |

## 1. Audio lab (low-level timing)

These need a temporary debug screen or logging around `AVEngineIO` and
`OnsetPipeline` (not built yet).

| # | Check | Pass | If it fails |
|---|---|---|---|
| 1.1 | Route info after `configure`: sample rate, IO buffer, reported in/out latency | 48 kHz, ~5.3 ms buffer (256 frames) on the speaker route | `.measurement` mode or the preferred rate/buffer may be refused; everything takes the actual rate, so only note it |
| 1.2 | Input and output hardware rates (`AVEngineIO.inputSampleRate` vs `sampleRate`) | Equal on built-in and wired routes | If they differ, the engine falls back to the `.independent` timeline model; check its accuracy in 3.x |
| 1.3 | Sink node delivers input: tap the phone, onsets appear in the log | Every tap produces one onset | Set `AVEngineIO.useTapFallback = true` (installTap) |
| 1.4 | Player start: `playerTime(forNodeTime: lastRenderTime)` vs `T0` | Within 1 sample of `(host − T0) · sr` | `play(at: AVAudioTime(hostTime:))` semantics; consider an `AVAudioSourceNode` click renderer |
| 1.5 | Click spacing: record the phone with a second device or interface for 5 min at 120 bpm | Click-to-click jitter < 0.1 ms, no drift vs nominal tempo beyond the device clock error | Per-click `scheduleBuffer(at:)`; lookahead timer starvation (`ClickScheduler.lateSkipped`, `AVEngineIO.lateSkipped` must stay 0) |
| 1.6 | Input→session mapping drift over 10 min (`TimelineMapper`) | < 0.1 ms | Output timestamps not reaching `ingestOutputTimestamp`; host-time flags in the sink callback |
| 1.7 | Overruns (`InputRing.overrunCount`) and mapper discontinuities over a 10 min session | 0 | Poll timer starved; raise QoS or shorten the interval |
| 1.8 | Instruments: Allocations + real-time checks on the audio thread | No allocations, locks or retain/release in the sink block | `AVEngineIO` sink closure; capture only the unmanaged ring |

## 2. Calibration

| # | Check | Pass | If it fails |
|---|---|---|---|
| 2.1 | Speaker route loopback, 10 runs in a quiet room, phone on a table | All succeed; spread of R between runs < 0.5 ms; per-run spread ≤ 1 ms | Volume too low (warn below 0.4), mic data source, `LoopbackCalibrator` windows |
| 2.2 | R plausibility | Roughly reported out + in latency + a few ms | Timestamp conventions; it's fine as long as 3.x passes |
| 2.3 | Noisy room (speech/music) | Either succeeds with spread ≤ 1 ms or fails cleanly with "Couldn't hear the clicks" | Detector thresholds |
| 2.4 | Wired headphones plugged in, press Start | Calibration fails with "Unplug headphones: the app needs to hear its own click"; no session starts | `LatencyEstimator.preferredMethod`, error message mapping |
| 2.5 | AirPods connected, press Start | Clicks still play from the phone speaker and calibration succeeds as on 2.1. If iOS routes to the AirPods instead, it must refuse like 2.4 | Session options (no Bluetooth options set) |
| 2.7 | Calibration fails (cover the mic) | Cross shown with try-again; Start never plays without a valid calibration | `LiveAudioEngineError.notCalibrated` |
| 2.6 | Re-use: restart the app on the same route | No calibration step | `CalibrationPolicy` (buffer duration, OS version, reported latency drift) |

## 3. End-to-end accuracy

Use a known-offset source: a second phone or speaker playing a track of sharp
transients at known offsets from the app's clicks, or a hardware clicker.
Speaker route only (headphones and Bluetooth are refused).

| # | Check | Pass | If it fails |
|---|---|---|---|
| 3.1 | Hits exactly on the click, 64 beats | Mean within ±2 ms of 0, no misses, no extras | R (calibration), click cancellation / bleed gate dropping on-beat hits |
| 3.2 | Constant +20 ms and −20 ms | Mean within ±2 ms of the offset | Sign convention, latency applied twice or not at all |
| 3.3 | Click-only (nobody plays), speaker route, loud volume | 0 detections | Click bleed: `LoopbackAnalysis.assumedCancellationDb`, notch Q, mic choice |
| 3.4 | Soft pad hits at playing distance (≤ 50 cm) | ≥ 95% recall | Detector thresholds; spectral-flux detector (plan step 13) |
| 3.5 | Dropout session, drummer drifts in the silence | Drift shows in the stage bars; no false misses | `AlignmentMatcher` parameters |
| 3.6 | Visual pulse vs audible click (film at 240 fps) | Flash within ~10 ms of the sound on speaker and wired; BT noticeably better than uncompensated | `LiveSession.outputLatencySamples` (R minus reported input latency) |
| 3.7 | Live dot latency | Dots appear ≤ ~60 ms after a hit (canceller adds 40 ms on speaker) | Poll interval, sink vs tap |

## 4. Interruptions and routes

| # | Check | Pass | If it fails |
|---|---|---|---|
| 4.1 | Incoming call / Siri mid-session | Session ends cleanly ("Interrupted"); partial summary if ≥ 8 hits; next Start works | `AVAudioSessionController` interruption handling |
| 4.2 | Plug in headphones mid-session | Session ends ("Audio output changed"); next Start refuses until unplugged | Route-change reasons |
| 4.3 | Connect AirPods mid-session | Output stays on the speaker and the session continues, or it ends like 4.2 if iOS moves the output | Session options |
| 4.4 | Lock the screen / switch apps mid-session | Session ends; no background audio | `SessionController.handleBackgrounded` |
| 4.5 | Settings → Developer → Reset Media Services | App recovers; next Start works | `.mediaServicesReset` handling (a fresh `AVEngineIO` per session) |
| 4.6 | Background the app during calibration | Calibration screen closes; audio stops within ~7 s | Calibration isn't cancelled in the engine yet (known gap) |
