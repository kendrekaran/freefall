# Windows port plan

Freefall 0.2.0 is a macOS app. This document records what is already portable, what the Windows
build currently does, and the plan for a real Windows product — no Windows app is shipped yet, and
nothing here should be read as one.

## Status in 0.2.0

- `FreefallCore` (the pure-logic core: action language, agent loop, risk gate, model backends) is
  kept buildable on Windows. CI runs a `windows-latest` job that installs Swift 6.4.2 and builds
  the `FreefallCore` target (`swift build --target FreefallCore`). The AppKit executable target is
  not built on Windows yet.
- Tests do **not** run on Windows yet: the test stubs assume Darwin behaviour (a `URLProtocol`
  stub server and the `fake-claude.py` process fixture). Porting the harness is part of the plan
  below; until then the Windows job is a build gate, not a test gate.
- A few Darwin-only call sites have labelled stubs so the core compiles (see
  `Sources/FreefallCore/PlatformCompat.swift`):
  - `Logger`/`OSAllocatedUnfairLock` from the `os` module → minimal shims (`Logger` discards
    messages; Windows logging via ETW/EventLog comes with the port).
  - `CGEventFlags` → a value-type stand-in with the same bit values.
  - POSIX `kill`/`SIG*` → no-op. Every caller already terminates the process first
    (`Process.terminate()`); the hard kill becomes TerminateProcess-by-handle in the port.
  - `ClaudePipeReading` (POSIX `read` on pipes) → reports EOF on Windows. CLI *status* probes
    therefore return no output there for now; the port reads pipes with `ReadFile`.
  - `SecRandomCopyBytes` → the standard library's system random generator (CSPRNG-backed).

## What carries over unchanged

`FreefallCore` is designed to be reused as-is: the action language and parser, the agent loop with
its risk gate and confirmation flow, observation formatting, coordinate mapping, the Claude Code
stream-json protocol, the HTTP model backends and provider presets, the OpenCode backend, instant
commands and app notes. The Windows app reimplements only the platform layer behind the existing
contracts (`Perceiving`, `ActionExecuting`, settings/keys, UI).

## Subsystem mapping

| macOS (today) | Windows (port) | Notes |
| --- | --- | --- |
| Accessibility tree (`AXUIElement`) | UI Automation (`IUIA` tree walk) | Different taxonomy: control types/patterns replace AXRoles; element identity and focus semantics differ. The observation formatter and risk gate consume the normalized `UIElementInfo`, so they carry over. |
| `CGEvent` HID posting | `SendInput` (`KEYEVENTF_UNICODE` for text) | Subject to UIPI: cannot send input to elevated windows from a medium-integrity process. Injected events are flagged by the OS (`LLKHF_INJECTED`), replacing the synthetic-event tag used for takeover detection. |
| ScreenCaptureKit | `Windows.Graphics.Capture` | Item-based capture; no per-app exclusion filter — Freefall's own windows must be hidden during capture. Secure desktop (UAC prompts) is uncapturable. |
| Carbon `RegisterEventHotKey` | `RegisterHotKey` or a low-level keyboard hook | Hook requires a pumped message thread; hotkey is message-bound. |
| Keychain (`SecItem`) | Credential Manager or DPAPI blobs | DPAPI has no per-app identity — any same-user process can decrypt. Credential Manager items are per-user; neither matches Keychain's `WhenUnlockedThisDeviceOnly` strength. Document the weaker guarantee in the Windows privacy text. |
| `SFSpeechRecognizer` + `AVAudioEngine` | WASAPI capture + `Windows.Media.SpeechRecognition` (or the Speech SDK) | Different offline language-pack behaviour; the "on-device unless it falls back" signalling must be rebuilt, not assumed. |
| `AVSpeechSynthesizer` | `Windows.Media.SpeechSynthesis` / SAPI | Voice availability differs per machine. |
| Login-shell `claude` discovery (`zsh -lc`) | `where.exe`, PATH, registry App Paths | No shell startup files are executed — an improvement. |
| `NSWorkspace.open` / app index | `ShellExecute` / `Process.Start`, Start-menu `.lnk` + App Paths enumeration | Association and UAC behaviour differ; risky `open` approvals (exact-target keys from 0.2.0) carry over in `AppLauncher`'s replacement. |
| `NSApplication` accessory app + menu-bar item | Tray-hosted WinUI 3 app (`NotifyIcon`) | No Dock icon equivalent change; the command bar becomes a tray popup/panel. |
| Permissions (TCC: Accessibility, Screen Recording, Mic, Speech) | Windows consent APIs (mic/camera) cover some of it | There is no Accessibility/Screen-Recording consent model; the limits are integrity levels (UIPI) instead. The onboarding flow must explain what can't be automated (elevated apps). |
| `UserDefaults` settings | File or registry settings behind the same contracts | `AppSettings` mixes persistence with AppKit types today; a platform-neutral contract layer comes first. |
| `build_app.sh` + codesign | MSIX packaging + `signtool` | Release signing needs a Windows code-signing certificate; CI can build unsigned packages meanwhile, clearly labelled. |

## Milestones

1. **Core on Windows (done in 0.2.0):** conditional imports, shims, Windows CI build gate.
2. **Core tests on Windows:** replace the `URLProtocol` stub with a loopback HTTP stub server and
   run `fake-claude.py` via `python` explicitly; enable `swift test` in the Windows job.
3. **Headless Windows agent:** UIA perception + `SendInput` actuation behind the existing
   contracts, CLI debug modes (`--dump-screen`, `--dry-run`) with no GUI. This is the first
   genuinely usable Windows build, and the fastest way to shake out UIA/SendInput differences.
4. **Tray app:** command bar, confirmation prompts, settings (Credential Manager/DPAPI keys),
   global hotkey, voice in/out, overlay drawings. Manual QA against the macOS safety behaviour:
   declined confirmations stop the batch, password fields are never read, the risk gate asks
   before Send/Delete even when the model forgets `confirm`.
5. **Installer:** MSIX (or a signed installer), update story, and a release workflow mirroring
   `release.yml`.

## Known limits to design around

- **Integrity levels (UIPI):** a medium-integrity Freefall cannot click/type into elevated
  (admin) windows, and cannot capture the secure desktop. The macOS app has no equivalent limit;
  the Windows UX must say so instead of failing silently.
- **Key storage is weaker.** DPAPI/Credential Manager do not provide per-app isolation on Windows.
  The privacy documentation for a Windows build must state this plainly.
- **Speech privacy differs.** Windows speech recognition may be cloud-backed depending on the
  machine's settings; "audio never leaves the Mac" cannot be promised the way the macOS build
  promises it with an on-device recognizer.
