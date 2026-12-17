# Music Island Implementation Plan

> **For agentic workers:** Use superpowers:subagent-driven-development for the independent media adapter, with primary-agent ownership of native presentation and integration. Steps use checkboxes for tracking.

**Goal:** Deliver HiddenIsland 0.2.0 with automatic Now Playing controls, simultaneous Agent visibility, and one animated native island.

**Architecture:** A bundled, pinned BSD-3-Clause MediaRemote Adapter streams media into an independent observable MediaMonitor. AppModel selects visible activities without converting music into Agent tasks. One top-anchored native window owns the continuous black shape, compact controls and expanded music/tasks content.

**Tech Stack:** Swift 5.8, AppKit, SwiftUI, Combine, macOS 13+, CMake/Objective-C media helper. Direct swiftc build remains supported.

**Spec:** `docs/competitive-research-2026-09-08.md`, P0 scope approved by user. P1/P2 remain subsequent releases.

## Global Constraints

- Keep the existing continuous black notch surface; compact height is exactly the screen safe top, currently 32 pt.
- No source-app hooks or unrelated settings changes. Preserve current untracked project files on `codex/hidden-island`.
- Music automatically follows the current media source. Capabilities and command feedback come from real media state.
- Missing artwork must not reuse a previous source/track image. Paused progress is stationary.
- Default detailed expansion remains click-based. Optional delayed hover only reveals compact transport controls.
- Agent events never steal an already open music view. Respect reduced motion.
- Build and launch the complete .app; UI previews and real playback verification are recorded separately.

## Task 1: Media Backend

Own `Sources/IslandCore/MediaState.swift`, `Sources/HiddenIsland/MediaMonitor.swift`, `Vendor/MediaRemoteAdapter/`, `scripts/build-media.sh`, `scripts/test-media.sh`, `Tests/MediaTests/main.swift`. Primary agent wires the app build script.

Interface: `MediaSnapshot: Equatable` with `bundleID`, `title`, `artist`, `album`, `artwork: Data?`, `isPlaying`, `duration: Double?`, `elapsed`, `observedAt`, `rate`, `canPlayPause`, `canSkipNext`, `canSkipPrevious`, `canSeek`, and `position(at: Double) -> Double`. `MediaCommand` has `playPause`, `next`, `previous`, `seek(Double)`.

`MediaMonitor: ObservableObject` publishes `snapshot: MediaSnapshot?`, `connection: String`, `pendingCommand: Bool`, and writable `error: String?`; exposes `start()`, `stop()`, `refresh()`, `send(_ command: MediaCommand)`, `openPlayer()`. All published writes occur on the main queue. Helper building emits `.build/media/MediaRemoteAdapter.framework` plus bundled script/license paths documented by implementer.

- [x] Add failing state tests: full replacement, null vs absent diff fields, source/track changes clear artwork, malformed data, paused/time-clamped progress, stream reset, command target mismatch.
- [x] Vendor minimal source at upstream SHA `73f14ab1568371e6e3c44063f21c34c5e2712c4d`, build locally, preserve license.
- [x] Implement bounded stream parsing, lifecycle cleanup, bounded restart, asynchronous commands and source-target checks. Unavailable adapters report a useful status and can retry manually.
- [x] Run `bash scripts/test-media.sh` and a read-only real media query. Actual Apple Music playback confirmed; 16 media checks pass.

## Task 2: Unified Native Island

Own `AppModel.swift`, `OverlayController.swift`, `IslandView.swift`, new `MusicView.swift`, `NotchGeometry.swift`, existing core tests and runner, settings and AppDelegate.

- [x] Add regression checks for expanded/compact top anchoring, music-only placement and additional transport width, preserving bounded width and zero idle overlay.
- [x] Add music/hover preferences and selected `music`/`tasks` detail mode. Music preview is explicitly separate from the live MediaMonitor and never sends real commands.
- [x] Implement one native panel with one continuous background and a 260 ms interruptible transition. Avoid geometry/root-view mutation on every task clock tick. Keep transparent hit area bounded to the actual window.
- [x] Render artwork, metadata, playback buttons, local progress interpolation, source opening and connection/error states; keep activity badges usable while media plays.
- [x] Add delayed hover transport reveal with cancellation and reduced-motion behavior. Keep tab identity when task state changes.
- [x] Verify via `bash scripts/test-core.sh`, native compilation and CUA interactions. 19 core checks pass; physical compact/expanded frames and 8 animation intermediate frames verified.

## Task 3: Integration and Acceptance

Own `scripts/build-app.sh`, `scripts/check-layout.swift`, Info.plist, README, verification record.

- [x] Bundle/sign framework and helper, bump to 0.2.0, install to `~/Applications/HiddenIsland.app`.
- [x] Run core/media/bridge tests, strict code signing, actual process and window geometry checks. 19 + 16 + 29 checks pass.
- [x] Use native screenshots for compact, expanded, paused, music plus task, source missing and Escape states; verify Apple Music controls. Hover interaction, reduced-motion setting and broader hardware scenarios remain manual acceptance cases recorded in `docs/verification.md`.
- [x] Run independent UI and final release reviews; resolve all actionable lifecycle, parser, focus, empty-state and stale seek findings.
- [x] Record measured evidence and remaining player/hardware cases. Updated application is running; task/music display settings restored on, test playback paused, temporary browser/server closed.

## Execution Ledger

- Setup: approved P0 scope, existing isolated feature branch; no commit/push requested.
- Interface scan: Task 1 produces MediaSnapshot/MediaMonitor; Task 2 consumes them; Task 3 bundles Task 1 helper and Task 2 native UI. Backend and presentation have disjoint file ownership.
- Ruling: operate in the existing feature workspace because all current product files are untracked and there is no committed baseline to create a useful alternate worktree.
- Ruling: choose the approved core music release, leaving optional timer/file/calendar modules to later versions as ranked in the research.
- Ruling: final handoff is the installed native application and preserved source workspace. No Git integration action was requested; there is no committed baseline to merge.
- Acceptance boundary: system media selection did not follow the QuickTime/Chrome fixture in this environment. These are explicitly recorded as unverified/unsuccessful compatibility cases, not as completed playback integrations.
