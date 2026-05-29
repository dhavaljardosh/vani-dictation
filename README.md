# Vani

A modern macOS menubar dictation tool.

**Double-tap Control → speak → double-tap Control → text appears in any app.**

Minimal, premium, local-first. Designed for the feel of Raycast / Notion.

---

## Features

- Menubar app (`LSUIElement`) — no dock icon, no window clutter
- Global **double-tap Control** hotkey (configurable)
- Floating HUD with dark blur, rounded corners, animated waveform
- Mic capture with `AVAudioEngine`
- Transcription interface ready for **whisper.cpp**
- System-wide text insertion via `CGEvent` (with clipboard paste fallback)
- Pulsing red recording icon in the menubar

---

## Project layout

```
Sources/Vani/
├── main.swift                       Entry point. Sets .accessory activation.
├── AppDelegate.swift                Wires everything together.
├── Managers/
│   ├── HotkeyManager.swift          Global hotkey detection (double-tap Ctrl).
│   ├── AudioRecorder.swift          AVAudioEngine-based mic recording.
│   ├── TranscriptionService.swift   Stub + whisper.cpp integration notes.
│   ├── TextInjector.swift           CGEvent typing + clipboard fallback.
│   ├── SettingsManager.swift        UserDefaults-backed settings.
│   └── Permissions.swift            Mic + Accessibility prompts.
├── UI/
│   ├── MenuBarController.swift      NSStatusItem, icon states, menu.
│   ├── HUDWindowController.swift    Floating always-on-top panel.
│   ├── HUDView.swift                SwiftUI HUD content.
│   └── WaveformBars.swift           Animated waveform.
└── Resources/Info.plist             Embedded into executable (LSUIElement, mic usage).
```

---

## Install & update

Requires **macOS 13+** and Xcode 15 / Swift 5.9.

The same command installs Vani and updates it:

```bash
./scripts/install.sh
```

It builds a release binary, wraps it as `Vani.app`, ad-hoc code-signs it,
**gracefully quits any running Vani**, replaces `/Applications/Vani.app`, and
launches the new version. Because the bundle ID and ad-hoc identity are stable
across rebuilds, your Microphone and Accessibility grants persist — no re-prompt
on update.

Install to a custom location (e.g. your user Applications folder):

```bash
./scripts/install.sh ~/Applications
```

### First run

macOS will prompt for two permissions — **both are required**:

1. **Microphone** — to record your voice.
2. **Accessibility** — for the global hotkey and for typing into other apps.
   Open **System Settings → Privacy & Security → Accessibility** and enable Vani.

Then **hold Control** anywhere to record, release to paste the transcription.

### Dev-mode (fast iteration from source)

```bash
swift run -c release
```

The `Info.plist` is embedded into the executable via `-sectcreate __TEXT __info_plist`
(see `Package.swift`), so `LSUIElement` and `NSMicrophoneUsageDescription` are
honored even without an `.app` bundle.

> **Caveat:** every `swift run` produces a binary at a different path with no
> stable code-sign identity, so macOS treats each rebuild as a new application
> and **Accessibility permission must be re-granted each time**. For anything
> beyond a quick tweak, use `./scripts/install.sh` — the ad-hoc-signed bundle
> keeps TCC grants across rebuilds.

### Uninstall

```bash
rm -rf /Applications/Vani.app
```

---

## How double-tap Control detection works

macOS sends `flagsChanged` events whenever a modifier key transitions. Unlike
`keyDown`/`keyUp`, there's no explicit "Control down" vs "Control up" — you just
see the new modifier mask and infer the transition.

`HotkeyManager` tracks state across those transitions:

1. **Control becomes pressed** alone (no ⌘/⌥/⇧ held)
  → remember the press timestamp. Mark a candidate *tap*.
2. **Any other key is pressed** while Control is held
  → disqualify the candidate (this was a combo like ⌃C, not a tap).
3. **Control becomes released**
  → if still qualified and the hold was < 400 ms, count it as one *tap*.
4. **Two taps** within `doubleTapWindow` (default 300 ms) → fire `onTrigger`.

Because `NSEvent.addGlobalMonitorForEvents` observes keys across all apps, this
requires **Accessibility** permission — exactly the same permission needed to
synthesize typing, so there's only one prompt in practice.

The monitor is installed for both `.flagsChanged` and `.keyDown`. `keyDown` is
used solely to disqualify combos; we never inspect the specific key for the
default `doubleControl` style. The other styles (`controlSpace`, `controlShift`)
use `keyDown` with a modifier mask check.

---

## Settings

Stored in `UserDefaults`. Accessible via the menubar dropdown:

- `Double-tap Control` *(default)*
- `Control + Space`
- `Control + Shift` (+ Space key)

Switching hotkey styles hot-reloads the event monitors — no restart needed.

---

## Plugging in whisper.cpp

The stub lives at `Sources/Vani/Managers/TranscriptionService.swift`. Replace
`performTranscription(url:)` with a call to whisper.cpp.

**Recommended path (Objective-C++ bridge):**

1. Clone and build whisper.cpp:
  ```bash
   git clone https://github.com/ggerganov/whisper.cpp
   cd whisper.cpp && make
  ```
2. Add `libwhisper.a` and `whisper.h` to the Xcode target (or use
  `whisper.xcframework`).
3. Create `WhisperBridge.mm`:
  ```objc
   // WhisperBridge.h
   @interface WhisperBridge : NSObject
   + (NSString *)transcribeWavAt:(NSString *)audioPath modelAt:(NSString *)modelPath;
   @end
  ```
4. In `TranscriptionService.performTranscription(url:)`, convert the recorded
  audio to 16 kHz mono PCM (use `AVAudioConverter` or resample during
   recording), then call `WhisperBridge.transcribeWavAt:modelAt:`.
5. Ship a quantized model such as `ggml-base.en-q5_1.bin` in the bundle's
  Resources and resolve with `Bundle.main.url(forResource:withExtension:)`.

The rest of the app doesn't care — as long as `transcribe(audioURL:completion:)`
eventually calls `completion(text)` on any queue, the HUD dismisses and text is
injected automatically.

---

## Architecture

```
 ┌─────────────────┐    ┌──────────────────┐
 │  HotkeyManager  │───▶│   AppDelegate    │
 └─────────────────┘    │                  │──▶ MenuBarController
                        │  toggleRecording │──▶ HUDWindowController
                        │                  │──▶ AudioRecorder
                        │                  │──▶ TranscriptionService
                        │                  │──▶ TextInjector
                        └──────────────────┘
                                 ▲
                                 │
                        SettingsManager (UserDefaults)
```

Each manager owns one responsibility and exposes a tiny API. `AppDelegate` is
the only coordinator — it never reaches inside a manager.

---

## License

MIT.