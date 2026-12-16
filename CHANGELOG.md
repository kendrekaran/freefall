# Changelog

All notable changes to Freefall are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## Unreleased

## 0.2.0 - 2026-12-16

Security and stability release. The macOS app is unchanged in shape; the safety gates are stricter,
several crash and memory-exhaustion paths from hostile or broken model output are closed, and the
pure-logic core now builds on Windows in CI as the first step of the port (see `docs/WINDOWS.md`;
no Windows app ships yet).

### Security

- On-screen text can no longer forge `<user>`/`<screen>` tags by placing an invisible format character after `<` (`<\u{200B}user>`), and model lines quoted back in format reminders are cleaned the same way.
- The independent risk gate now asks its own specific question for every risky action: a model-written `confirm` (however innocuous its text) no longer suppresses it, right-clicks are gated like left-clicks, and risky labels are matched despite homoglyphs, fullwidth/diacritic spellings, control characters, and non-initial phrasing ("Click here to send"). Point clicks and drags check every element under the point, and Return/Space on a focused risky button asks even with Shift/Option or after an `open`.
- `look` and `done` now end the batch: commands after them in the same reply previously ran against the screen the reply started with.
- Dangerous shell text is matched in more spellings: paths (`/usr/bin/rm`, `\rm`), uppercase/long flags (`rm -R`, `chmod --recursive`), and `git push … --force` anywhere on the line.
- Typing into a password field always gets Freefall's own prompt (a model `confirm` no longer covers credentials), the focused field is re-read immediately before the first keystroke and before `set`'s select-all, and long text is typed in chunks instead of pasted when the field is secure or unclassified — approved password text no longer lands on the general pasteboard.
- Approval for a risky `open` is keyed on the full untruncated target, so two long URLs sharing a display prefix no longer share one approval; a symlinked app outside the standard folders is no longer treated as a standard app.
- API keys: Keychain items are now `WhenUnlockedThisDeviceOnly`; error-detail redaction catches lowercased/uppercased, spaced-out and short-key echoes; `listModels` refuses to send a key to a custom models URL on a different origin or over cleartext; base URLs carrying credentials (`https://user:pass@…`, `?key=…`) are rejected on input, stripped before storage, and redacted in debug output.
- Child processes (`claude`, `opencode`, helper lookups) no longer inherit secret-shaped environment variables (`*_API_KEY`, `*_TOKEN`, `*SECRET*`, …), except Claude's own auth variables; `--model`/`--effort` values starting with `-` fall back to defaults, and `extraArguments` can no longer pass flags that undo the CLI hardening (`--tools`, `--mcp-config`, `--dangerously-*`, …). OpenCode session/request ids from the server are percent-encoded into URLs instead of interpolated raw (they could previously crash the app), and OpenCode error text is token-redacted before logging or display.
- Unbounded-memory paths are capped: streaming line/SSE/turn-text accumulation, model-list and Ollama tag response bodies, generated CLI output tails, the streaming action parser's pending line, OpenCode reconnects now back off, IPv4 addresses with leading-zero octets are no longer classified as local, request timeouts are clamped, and support directories are created owner-only (`0700`).

### Added

- OpenCode provider: free models such as DeepSeek V4.1 Flash with no API key, through a local `opencode serve` process with an isolated agent: its one tool, `read`, must ask, and Freefall rejects every request (OpenCode's free models refuse requests that offer no tools). Signed-in OpenCode providers (`github-copilot/<model>`) work too.
- Commands written as DeepSeek tool-call markup are read and run.
- Instant commands: "open Safari", "go to github.com", "new tab", "scroll down" and similar requests run without a model call (Settings > Run simple requests instantly).
- App notes: tips for common apps in what the model sees, plus your own in `AppNotes.json`.
- Progress checks: the model is told when its commands changed nothing, and a task that repeats the same commands without effect stops.
- Settings has a Done button, and Escape closes it.

### Changed

- The risk gate also asks before OK or Yes in a warning dialog, Return or Space on a focused Send or Delete button, dragging onto the Trash, and typing destructive shell commands.
- Before a click, the target is checked again: a changed role, a label that became risky, or a covering window or dialog cancels the click.

### Fixed

- The command bar cut its conversation, error messages included, down to a one-pixel sliver. Errors now show in full, with Try Again and Settings… buttons.
- Invisible characters (zero-width spaces, direction marks) in on-screen labels could hide a Send or Delete button from the risk gate. They are now removed.
- Model output such as `wait inf`, `click inf,0` or `scroll down -9223372036854775808` crashed the app (trapping integer conversions); non-finite and absurd numbers are now rejected or clamped, and a turn is capped at 25 UI actions and 60 s of waiting.
- A failed `type`/`set` no longer echoes the typed text in the activity line, and DSML tool-call markup inside a quoted `say` is shown as text instead of being executed.
- CI also builds `FreefallCore` on Windows (`windows-latest`) as a portability gate; see `docs/WINDOWS.md`.

## 0.1.0 - 2026-12-15

First public release.

### Added

- Menu-bar app with a command bar (⌃⌥Space by default) for typed and spoken instructions.
- Real-time agent loop: observe the frontmost app, send it to the model, and run each command the moment its line arrives while the reply is still streaming.
- Line-based action language: `click`, `move`, `drag`, `scroll`, `type`, `set`, `key`, `open`, `wait`, `look`, `say`, `confirm`, `done`, and on-screen drawings (`circle`, `arrow`, `box`, `highlight`, `note`, `draw`, `clear`).
- Steering mid-task, double-Escape stop, and automatic pause when you use the mouse or keyboard.
- "Show me" answers with drawings on screen instead of clicks.
- Perception from the accessibility tree, with screenshots from a warm ScreenCaptureKit stream when the element list isn't enough.
- Voice input that sends at each short pause, and optional spoken replies.
- Model backends:
  - Claude Code CLI, using your Claude subscription, with a warm process and a standby.
  - Anthropic Messages API format: MiniMax, DeepSeek, Kimi (Moonshot), OpenRouter, Anthropic API and any other Anthropic-compatible endpoint.
  - OpenAI Chat Completions format: OpenAI, Google Gemini, Groq, LM Studio and any other OpenAI-compatible endpoint.
  - Ollama's native API for local models.
- Settings for the AI provider: API key, model, base URL, Refresh models and Test connection.
- Model menu in the command bar listing Claude Code models and configured API models.
- API keys stored in the macOS Keychain, never logged.
- Thinking turned off where providers allow it, with an automatic fallback for models that reject the setting.
- Safety layers: model-written `confirm`, a model-independent risk gate for send, buy and delete actions, approval for password fields and guarded shortcuts, password fields never read, and on-screen text treated as data.
- Debug modes: `--bench`, `--dry-run`, `--run-task` (one real task with confirmations declined and a 120 s timeout), `--list-models`, `--dump-screen`, `--panel-snapshot` and `--version`, with `--model <id>` and `--base-url <url>` options and `FREEFALL_<PRESET>_API_KEY` key overrides.
- Unit tests for the core logic, with a stub HTTP server and a fake Claude Code CLI, so tests need no network or keys.
- Build and signing scripts, CI, and project documentation.
