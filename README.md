# Dropout: Drum Trainer

An iPhone app that trains drummers' timekeeping. It plays a click, listens to
you through the mic, and shows how many milliseconds ahead of or behind the
beat each hit lands.

**[Get it on the App Store](https://apps.apple.com/us/app/dropout-drum-trainer/id6850479442)**

The project's code name is still `TimingTrainer`.

<p align="center">
  <img src="docs/images/live.png" width="300" alt="The live screen: locked in at −8 ms, with the beat pulse, the mic waveform, and recent hits on a scale from −100 to +100 ms">
</p>

- **Live feedback:** each hit lands on a ms scale, early or late, with a rolling
  average of the last eight.
- **Tells you from the click:** it learns the sound of its own click, leaves it
  out of your score, and keeps lining up to it while you play.
- **Two tests:** Standard clicks on every beat. Dropout clicks less and less
  often while you keep playing.

It plays through the phone's speaker, since it has to hear its own click.
Headphones and Bluetooth aren't supported.

## Build

Needs a Mac with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
xcodegen generate
open TimingTrainer.xcodeproj
```

The timing logic is a Swift package with its own tests, no device needed:

```sh
cd Packages/TimingKit && swift test
```

## Docs

- [`VISION.md`](VISION.md): what the app does and how it should look
- [`docs/PLAN.md`](docs/PLAN.md): build plan, decisions and known gaps
- [`docs/TESTFLIGHT.md`](docs/TESTFLIGHT.md): building and uploading

The [website](https://thegoldenmule.com/timing-trainer/) is in `site/` and
publishes to GitHub Pages on every push that changes it.
