
## Looks, motion and panels

- Ten looks in Account › Appearance: QsoundsXpro Dark/Light, Apple Dark/Light (system font, iOS colours),
  Midnight Studio, Graphite, Lagos Sunset, Forest, Neon Night, High Contrast. Motion: Full, Fast or Off.
- Colours come from `lib/ui/tokens.dart` (`Qs.*`, one `QsPalette` per look); `lib/ui/qs_theme.dart` builds the
  Material theme from the same palette.
- Panels that can be shown or hidden (the "Panels" menu in the top bar): `lib/ui/dock.dart`.
- The animated start screen (with "Developed by Qudroid Systems") starts the services: `lib/services/boot.dart`.

## Recorder

Record from the microphone (44.1 kHz WAV), then edit: select, cut, copy, paste, delete, trim, silence, fade in/out,
normalize, amplify, noise gate, change speed, reverse, insert silence, trim silence, undo/redo, export.
Smart tools: find the tempo, check the timing against a grid (score, early/late histogram, markers on the waveform),
turn a drum take into a sequencer pattern (beta).

## AI (needs the server's ANTHROPIC_API_KEY)

- Sequencer › ✨: describe a groove, get a pattern.
- Recorder › Check my timing › Ask the AI coach.

## Sign in with Google / Apple

- Google: create OAuth client ids (iOS, Android, Web) in Google Cloud, then build with
  `--dart-define=GOOGLE_CLIENT_ID=<iOS/macOS client id> --dart-define=GOOGLE_SERVER_CLIENT_ID=<web client id>`.
  iOS/macOS also need the reversed client id as a URL scheme in Info.plist (see the google_sign_in package docs).
  Put all the client ids in the server's `GOOGLE_CLIENT_IDS`.
- Apple: turn on "Sign in with Apple" for the app id in the Apple Developer account and add the capability in Xcode
  (iOS and macOS Runner targets). The button shows on iPhone, iPad and Mac.


## Keys: sounds for keyboard players

The **Keys** view plays a MIDI keyboard (or the on-screen keys, or A–L on the computer keyboard)
through up to four layers, with splits, transposition, sustain and saved sets that Live Loops
scenes can switch.

Sounds:
- **Built in** (every device): electric and stage piano, organs, strings, pad, choir, synth bass, bells.
- **SoundFonts (.sf2)** (every device): add files under Keys › SoundFonts.
- **Audio Units** (Mac, iPad, iPhone): Keys › Plug-ins › Find my plug-ins. Hosted with AVAudioEngine
  in `macos/Runner/MainFlutterWindow.swift` and `ios/Runner/AppDelegate.swift`.
- **VST3** (Windows, Mac): hosted by the `native/qsvst3` library (VST3 SDK 3.8, MIT; miniaudio).
  - Windows: built automatically by `flutter build windows` (needs Git; CMake fetches the SDK).
  - Mac: run `native/qsvst3/build_mac.sh` once (needs CMake: `brew install cmake`). It installs
    `libqsvst3.dylib` in `~/Library/Application Support/QsoundsXpro/`. For a release, copy it into
    the app bundle's `Contents/Frameworks/`.

Effects and synth (built in, every device):
- **Effects** (⚙︎ on a layer): filter with envelope, key tracking and LFO, drive, bit crusher, tone EQ,
  chorus, delay and reverb, per layer, with presets (`lib/audio/keys/keys_fx.dart`).
- **Synth** (Keys › Synth): two oscillators (sine, triangle, saw, pulse, wavetable, FM) with unison, sub,
  noise and an envelope; factory and own patches. Rendered into notes, so it works everywhere
  (`lib/audio/keys/synth_engine.dart`). The patch browser searches by name, category and wave, and
  keeps favourites (`lib/screens/keys/patch_browser.dart`).
  The factory patches made for the live engine are in `lib/audio/keys/factory_live.dart`.
  Patches save to and load from `.qspatch` files, wavetables inside (`lib/audio/keys/patch_file.dart`).
- **Live engine** (Mac, Windows): a synth patch's "Live engine" switch plays it with `native/qssynth`
  (our own C++ DSP, miniaudio): a filter on every note, mod envelope, 2 LFOs, an 8-slot mod matrix,
  glide/mono, MPE and Scala (.scl) microtuning, delay and reverb.
  - Windows: built automatically by `flutter build windows`.
  - Mac: run `native/qssynth/build_mac.sh` once (needs CMake). It installs `libqssynth.dylib` in
    `~/Library/Application Support/QsoundsXpro/`; for a release, copy it into `Contents/Frameworks/`.
  - Engine checks: `cmake --build native/qssynth/build --target qssynth_test && native/qssynth/build/qssynth_test`.

MIDI devices are routed in Drum Kit › MIDI devices: **Auto** sends channel 10 to the drums and every
other channel to Keys; each device can also be set to Drums, Keys or Live Loops.
