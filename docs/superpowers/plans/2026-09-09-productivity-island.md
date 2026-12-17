# Hidden Island 0.3.0 Implementation Plan

> **For agentic workers:** Use superpowers:subagent-driven-development for independent module tasks and focused review. The root integrates native UI and verifies the installed build. No commits or worktree deletion: the original checkout contains untracked product source.

**Goal:** Deliver the file shelf, durable recent tasks with concrete navigation, and countdown as one verified native release.

**Architecture:** Independent observable stores feed the existing AppModel and single overlay. Pure countdown transitions and existing task state remain testable without the UI. System file/bookmark APIs own file references; no file content copying or speculative task progress.

**Tech Stack:** Swift 5.8.1, SwiftUI, AppKit, Foundation, Python bridge, native swiftc scripts.

**Spec:** `docs/superpowers/specs/2026-09-09-productivity-island-design.md`

## Global Constraints

- macOS 13 minimum; no new third-party dependencies.
- One continuous panel, physical safe-area compact height, existing 260ms animation and reduce-motion behavior.
- File references only; 20 shelf entries; 100 history entries / 7 days; countdown 1 second through 24 hours.
- Modules optional; no unsolicited page switches; no persistence of demo data; no modification of global Agent hooks.
- All stores use the injected data directory and atomic JSON writes, with visible error states.
- Keep the existing untracked working tree and duplicate controller file; no commits/pushes.

## Task 1: File Shelf

**Files:** Create `Sources/HiddenIsland/ShelfStore.swift`, `ShelfView.swift`, `Tests/ShelfTests/main.swift`, `scripts/test-shelf.sh`.

**Interfaces:** Produce `ShelfItem` and `ShelfStore` exactly as Spec section 6; `ShelfView(store:)`. The root adds module settings, external drag detection and geometry.

- [x] Write behavioral tests with temporary files: duplicate adds retain one item, removing it leaves the source on disk, loading a second store retains references, missing files remain removable, 21st item is rejected, remote URLs are rejected, corrupt JSON preserves original evidence.
- [x] Run `bash scripts/test-shelf.sh`; observe missing implementation or incorrect behavior before implementation.
- [x] Implement bookmark-backed atomic persistence, bounded validation and readable error handling. Use `Data.write(options: .atomic)` and a sidecar quarantine for corrupt JSON.
- [x] Build native add/drop/drag-out/Quick Look/Finder/share/remove UI with SF Symbols and fixed row dimensions. Enable file actions only for a resolvable existing URL.
- [x] Run shelf tests and self-review ownership, asynchronous drop updates and missing-resource handling.

## Task 2: Countdown

**Files:** Create `Sources/IslandCore/CountdownState.swift`, `Sources/HiddenIsland/CountdownStore.swift`, `CountdownView.swift`, `Tests/CountdownTests/main.swift`, `scripts/test-countdown.sh`.

**Interfaces:** Produce `CountdownState`, `CountdownStore`, `CountdownView(store:)`, `CountdownCompactView(store:)` as Spec section 6. Root calls `tick(now:)` from the existing model timer.

- [x] Write time-controlled tests, e.g. `start(seconds: 60, now: 100)` then `remaining(at: 110) == 50`; pause at 110 then resume at 200 gives deadline 250; tick 260 finishes exactly once.
- [x] Run `bash scripts/test-countdown.sh` before implementing; preserve failure evidence.
- [x] Implement validated state transitions, single completion signal and restart/disable semantics. Persist commands and phase changes only.
- [x] Implement preset/custom input, fixed monospaced remaining time, icon controls and compact progress ring. Localize labels in Chinese; surface invalid values and persistence errors.
- [x] Run state/store tests, including future/expired restore, paused restore, invalid duration and add-time boundaries.

## Task 3: Recent Tasks and Navigation Metadata

**Files:** Modify `Sources/IslandCore/TaskState.swift`, `bridge/island_bridge.py`, `bridge/test_bridge.py`; create `Sources/HiddenIsland/TaskHistoryStore.swift`, `Tests/HistoryTests/main.swift`, `scripts/test-history.sh`.

**Interfaces:** Add optional `workingDirectory: String?`, `resultPaths: [String]?` to Event/Record; preserve old event decoding. Produce `TaskHistoryStore` per Spec. The root owns TaskHistoryView, AppModel ingestion wiring, actual URL routing and documentation.

- [x] Add tests for Codable round-trip with old/new events, bounded normalized absolute paths, separate session-only rounds, no demo persistence, 7-day/100-entry trimming, stale update refusal, restart unknown status, corrupt storage and clearing without resurrection from unchanged records.
- [x] Run `bash scripts/test-history.sh` and focused Python tests to see failures first.
- [x] Implement optional metadata propagation without changing the existing lifecycle ordering. Preserve metadata on subsequent events that omit it; reset result metadata on a genuinely new run.
- [x] Implement durable history keyed by record ID plus startedAt, visible errors, deduplication and clearing watermarks to avoid instant reappearance.
- [x] Extend terminal wrapper with repeated `--result PATH` and real cwd metadata. Normalize allowed incoming metadata; preserve command exit/kill behavior.
- [x] Run history, existing core and full bridge tests. Do not install hooks or invoke real Agent tasks.

## Task 4: App and Overlay Integration

**Files:** Modify `AppModel.swift`, `OverlayController.swift`, `IslandView.swift`, `AppDelegate.swift`, `SettingsView.swift`, `IslandCore/NotchGeometry.swift`; create `TaskHistoryView.swift` and focused integration tests.

**Consumes:** Three completed stores and views from Tasks 1-3. **Produces:** a fully navigable four-module island and native settings/menu entries.

- [x] Test compact entry cap/utility-only geometry, disable/hide behavior and direct-navigation URL validation.
- [x] Inject stores using `dataDirectory`, bridge change notifications, persist accepted real task updates and tick countdown. Add module defaults and resolve disabled-page selection.
- [x] Add four compact icon tabs, history current/recent view and search/filter controls. Open Codex UUID threads via `codex://threads/<id>`, local projects and results using NSWorkspace, and provide explicit copy-session fallback for other sources.
- [x] Extend geometry using `utilityCount: Int = 0`; cap compact slots at three. Keep the host-size-based background fix.
- [x] Detect local file drags approaching the notch, show the file receiving surface even when idle, recover previous selection after cancelled drag and retain file view on accepted drop.
- [x] Add setting toggles and direct commands in the status menu. Verify source state updates never steal the selected page.

## Task 5: Review, Native Acceptance and Release

**Files:** Update `Resources/Info.plist`, version labels, `README.md`, `docs/integrations.md`, `docs/verification.md`, and this plan's checkboxes.

- [x] Independently review modules and integrated app against the Spec, resolve defects and rerun affected checks.
- [x] Run core, media, artwork, surface, shelf, countdown, history, integration and Python bridge checks; build the complete app with `bash scripts/build-app.sh`.
- [x] Install 0.3.1 after quitting the old app. Native selection/preview/share/countdown/history/toggles are verified. Codex navigation, final borderless-island cross-app drag and preview-to-desktop click are user-confirmed; details in docs/verification.md. Only temporary files were used for testing; originals remain intact.
- [x] Verify installed strict signing and compact/expanded/animation geometry; inspect native screenshots for four-module coexistence, long names and empty states. Final 0.3.1 strict signing, 273x32/360x312 geometry, 11 intermediate animation frames and long filename layout passed.
- [x] Record exact completed tests, actual runtime evidence and genuine compatibility limits. Keep the installed app running; retain test windows only while the requested manual drag verification is pending.

## Progress

- Tasks 1-5 complete. Original 0.3.0 automation and native workflows are recorded in docs/verification.md. The 0.3.1 patch adds 7 drag and 8 auxiliary checks; shelf 10, integration 15 and surface 65 remain passing. Source drag completion, internal-drop rejection, early mouse protection, fixed label width and visibility-based preview cleanup are implemented and reviewed. Native internal retention and preview-to-settings collapse pass; the user confirmed the final island-to-Finder and preview-to-desktop gestures. No acceptance items remain open for this release; documented cross-device and player compatibility limits still apply.
- Ruling: execute in the current feature branch because all product sources are untracked; an empty worktree would omit the current product. No commits or pushes are part of this task.
- Ruling: the approved next-version scope is the three features recommended at the end of the preceding turn; other competitor ideas remain future candidates.
