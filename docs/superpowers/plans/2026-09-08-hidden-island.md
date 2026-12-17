# Hidden Island Implementation Plan

> **For agentic workers:** Use superpowers:subagent-driven-development for independent adapter work; the primary agent owns native UI and integration. Steps use checkboxes for tracking.

**Goal:** Ship a locally runnable macOS menu bar app with compact task icons beside the physical notch and selectable real event adapters for seven Agent applications plus command tasks.

**0.1.1 correction:** The user's screenshot feedback supersedes the original mask/strip design. Remove the full-width mask and lower collapsed strip; keep App icons and status beside the notch at its exact height. Completed tasks below record the original implementation where noted; current acceptance is in `docs/verification.md`.

**0.1.2 correction:** Render the collapsed island in one window with one continuous black background across both wings and the reserved notch area. Verify the entire island screenshot, including its center, rather than capturing each wing separately.

**Architecture:** SwiftUI / AppKit UI consumes sanitized JSON events from an atomic per-event local spool. A Python standard-library bridge normalizes vendor hooks, merges configuration with backups, and wraps generic command tasks. No account, cloud backend, private chat database, or screen reading is required.

**Tech Stack:** Swift 5.8, macOS 13, Swift Package Manager, AppKit, SwiftUI, Python 3 standard library.

**Spec:** `docs/product-proposal.md`

## Global Constraints

- Never render text inside the physical notch. Collapsed panels add zero height below the safe area, with at most three distinct App icons on the left and a compact state/count on the right.
- Preserve existing application settings and hooks; no automatic global hook installation during tests.
- Events are observational and fail open. No permission decision or auto-continuation output.
- Display only real progress, phases and elapsed time; application presence does not prove active tasks.
- Native UI in Chinese, app IDs in ASCII. Use SF Symbols and real installed application icons.
- User approved implementation including expanded applications; no further design approval gate.

## Event Contract

```json
{"schemaVersion":1,"eventId":"uuid","appId":"codex","sessionId":"session","turnId":"turn","kind":"started","phase":"thinking","timestamp":1788858000.0,"project":"project","progress":null}
```

`turnId` is optional. `kind`: started, activity, waiting, completed, failed, cancelled, ended. `phase`: thinking, reading, writing, running, searching, compacting, waiting, finished, unknown. `appId`: codex, cursor, claude, gemini, windsurf, opencode, copilot, terminal. Optional `isDemo` defaults false. `progress` is a finite fraction in [0,1], only supplied by a real source. Project is a basename, never a prompt. Spool: `~/Library/Application Support/HiddenIsland/events/*.json`. Unique files are written atomically; native reader consumes them. Bridge copied to `.app/Contents/Resources/bridge/island_bridge.py`.

## Task 1: Event Bridge and Adapters

Files: `bridge/island_bridge.py`, `bridge/test_bridge.py`, `bridge/opencode-plugin.mjs`, `docs/integrations.md`.

- [x] Write failing behavioral tests covering vendor mappings, session IDs, tool failure vs turn failure, sensitive text exclusion, invalid input, concurrent spool writes, config install/uninstall preservation and idempotence, wrapper exit propagation.
- [x] Run `python3 -m unittest discover -s bridge -p 'test_*.py'` and observe expected failures.
- [x] Implement `normalize(app, event, payload)`, atomic events, CLI `hook`, `install`, `uninstall`, `status`, `run`, and OpenCode event plugin. Config operations use JSON parsers and fail without modification on unsupported formats.
- [x] Verify same tests pass. Document official sources, installed-vs-verified states and supported configuration locations. Final: 29 tests.

## Task 2: Native Task State and Geometry

Files: `Package.swift`, `Sources/IslandCore/TaskState.swift`, `Sources/IslandCore/NotchGeometry.swift`, `Tests/IslandCoreTests/TaskStateTests.swift`.

- [x] Write tests with hand-authored events: concurrent sessions remain separate, stale updates cannot regress terminal state, new turns reset elapsed time, disabled sources stay hidden, overdue activity becomes unknown not complete, progress rejects NaN / bounds, no-notch screen returns no mask.
- [x] Run `swift test`, diagnose missing Xcode PlatformPath, then execute the same assertions using `bash scripts/test-core.sh`; implement reducer and geometry. Final: 14 tests.
- [x] Expose `TaskEvent: Codable`, `TaskLedger.ingest(_:)`, `TaskLedger.tasks`, and notch frame calculation for UI.

## Task 3: Native Product UI

Files: `Sources/HiddenIsland/AppDelegate.swift`, `AppModel.swift`, `SettingsView.swift`, `IslandView.swift`, `OverlayController.swift`.

- [x] Implement independent persisted mask / task toggles, source toggles, connection controls, login launch, completion reminders, fullscreen preference, compact size, search/filter.
- [x] Use non-activating panels for strip and expanded tasks, Escape and outside-click collapse, no hover expansion; settings window is a normal activatable window.
- [x] Read real NSScreen safe areas and reposition on display changes; mask does not intercept clicks; exit removes overlays. Track awake / sleep state without declaring missing tasks successful.
- [x] Add explicit appearance preview which cannot mark integrations connected. Installed app icons come from NSWorkspace.
- [x] Diagnose SwiftPM platform failure and build with direct swiftc; run native app and inspect actual screenshot, toggles, real command task lifecycle and compact-strip expansion.

## Task 4: Packaging and Acceptance

Files: `scripts/build-app.sh`, `Resources/Info.plist`, `README.md`, `docs/verification.md`.

- [x] Build `.app`, include bridge and app icon, apply local ad-hoc signing, launch locally. Install outside File Provider directory; strict verification passes there.
- [x] Run core + bridge tests and real command task integration. Inspect settings toggles, overlay geometry, completion, quit/relaunch and corrected sidebar. Record remaining hardware/UI checks in verification.md.
- [x] Review code for event loss, settings corruption, privacy leakage and UI usability; fix confirmed issues. Independent re-review has no remaining findings.
- [x] Record real-app verified / fixture verified / manual remaining distinctions and leave launchable artifact.
- [ ] Follow-up acceptance requiring source app or hardware interaction: seven actual Agent sessions, external monitor switching, Spaces/fullscreen, system menu click-through, sleep/wake and Escape interaction. No synthetic event is counted as that evidence.

## Execution Notes

- The empty repository is already isolated from other work; implementation uses `codex/hidden-island`.
- Task 1 owns only `bridge/` and `docs/integrations.md`; primary agent owns Swift, packaging and integration. Shared contract above is fixed before work starts.
- Task 1 consumes vendor JSON and produces TaskEvent. Task 2 consumes TaskEvent and produces task models. Task 3 consumes task models; Task 4 packages both. No overlapping editable files between the independent worker and primary agent.
