# SDD ledger — plan: docs/superpowers/plans/2026-11-28-chantier-4-frame.md

Spec: docs/superpowers/specs/2026-11-14-flick-swift-design.md (§7 chantier 4). Branch chantier-4-frame from main e48491d. Author: autonomous mode across chantiers (HANDOFF §2); 2026-11-28 "continue until the project is entirely finished", on the PC: NO Xcode, nothing compiles or runs here. Every task is "unverified build" until the Mac (HANDOFF §0).
DESK = D:\DEV\FlickDesktop (/d/DEV/FlickDesktop). FlickServer repo also at /d/DEV/FlickServer (chantier 5).

## Pre-flight scan
| Pair / task | Produces → consumes | Finding |
|---|---|---|
| T2 → T4 | FrameScale.shared/update, Metrics.frame(scale:), Font.flick | consistent |
| T3 → T5 | IntroController play(held:)/release/covering | consistent |
| T3 / T6 | LaunchIntro must swallow controller actions via InputRouter, which only exists at T6 | CONFLICT (order) → R-C4-1 |
| T4 → T5 | FrameShell, FrameTabBar(showsExit:exit:) | consistent |
| T4 / T6 | FrameTabBar gets the `tab` action from InputRouter | T6 wires it (stated in T6 step 2) — consistent |
| T5 / T6 | `menu` → app.toggleFrame | consistent |
| T6 → T7 | InputAction.Direction, InputRouter | consistent |
| T4–T6 / T7 | new focusable controls (FrameTabBar tabs, Sidebar Flick Frame button, Controls rows) created before flickFocusable(activate:) exists | → R-C4-2 |
| T3 → T9 | -FlickNoIntro for UI tests | consistent |
| T1, T8 | independent | consistent |
| each task | tests named vs code specified | self-consistent; T1 allows "no test if not a computation" (no empty-assert test mandated) |
- Ruling R-C4-1: T3's LaunchIntro swallows SwiftUI input only (hit testing, tvOS focus/commands); T6 adds the router handler that swallows every action while an intro shows — why: the router does not exist at T3 — cost if wrong: one handler moves between tasks.
- Ruling R-C4-2: T7 converts every flickFocusable() site that exists at T7, including those added by T4–T6 — why: the engine API lands at T7 — cost if wrong: a control unreachable by controller until fixed.
- Ruling R-C4-0: no compilation on the PC; implementers self-check Swift 6 compile rules by reading; reviewers treat a likely compile error as Important — why: nothing can run here — cost if wrong: build fixes on the Mac.
- Author request 2026-11-28: at the very end, write a simple guide for the Mac-side Claude saying what to do to check everything (build, tests, fixes, device checks). Put it in docs/MAC-CHECKLIST.md and point to it from HANDOFF §0.
- Task 1: dispatched (BASE f94a23e, implementer opus)
- Task 1: implementer DONE_WITH_CONCERNS (e25da12): cause = Page.swift ScreenScroll shading strips start at contentLeft; fix stretches them to window edge by measured offset. Concerns: system scroll-edge blur still scroll-area only (iPad status bar); Settings list dims when pane scrolled (desktop same). Not compiled. → review (sonnet).
- Task 1 review (sonnet): spec ✅, quality Approved, 0 Critical/Important. ⚠️ cause unconfirmed without a capture (seam may also be the system soft scroll edge or glass edge) → MAC CHECK: `-FlickDemo -FlickSnapshot`, sidebar expanded/collapsed, at rest and scrolled; if a full-height cut remains at x=contentLeft, look at the scroll-edge effect / glass edge.
- Task 1: minor (deferred): `contentLeft > 0` used as a proxy for the sidebar layout; GeometryReader relayout during the slide.
- Task 1: complete (commits f94a23e..e25da12, review clean)
- Task 2: dispatched (BASE e25da12, implementer sonnet)
- Task 2: implementer DONE_WITH_CONCERNS (44f87e1): 151 .system(size:) → .flick(size:), all in View contexts; Int/Double/CGFloat .ui; contentBleedsUnderTop helper (Home/Detail respect tvOS top safe area); avatars in editor/switcher unscaled on tvOS. Not compiled. → review (sonnet).
- Task 2 review (sonnet): spec ✅ (⚠️ tvOS pageTop ≥ safe area + bar deferred to T4 as the brief allows), 1 Important: ambiguous `b = frame` in Metrics.frame(scale:). → fix round 1 (resume implementer).
- Task 2: minor (deferred): Font.flick maps nil weight/design to .regular/.default; Metrics.frame base (scale 1) easy to misuse unscaled; tvOS avatars in editor/switcher unscaled.
- T4 carry: pageTop on tvOS must be ≥ safe area (60) + tab bar height.
- Task 2: fix round 1/5 (1 addressed, 0 open — ambiguous Metrics.frame; commits 44f87e1..08a9008). Re-review: the fix diff is 2 lines (`b: Metrics = Self.frame`, `Self.desktopCompact : Self.desktop`); controller read it in full and verdicts ADDRESSED, no new breakage (deviation: no re-review subagent for a 2-line diff).
- Task 2: complete (commits e25da12..08a9008, review clean)
- Task 3: dispatched (BASE 08a9008, implementer opus)
- Task 3: implementer DONE_WITH_CONCERNS; GPG signing timed out (passphrase cache expired); author said "retry"; controller committed the staged work signed as 393b727. Spring matches Remotion 4.0.529 to 4e-16 (checked in Node). Concerns: Canvas closure not @Sendable / blur radius = SVG stdDeviation assumption; intro in every macOS window; tvOS focus contention intro vs Shell; T5 needs hold() for start-in-Frame. → review (sonnet).
- Ruling R-C4-3: T5 may add `IntroController.hold()` (cover the running launch intro without a new run) for Start in Flick Frame — why: the desktop holds the launch intro — cost if wrong: one extra method.
- GPG note: commits are signed (commit.gpgsign=true, pinentry); if signing times out again, ask the author (never bypass).
- Task 3 review (sonnet): spec ✅, quality Approved, 0 Critical/Important.
- Task 3: minor (deferred): `private static let` GraphicsContext.Shading may need Sendable (MAC CHECK: compile; fallback computed static var); clip applied before blur in drawLayer (soft clip edges in motion); skipped intro while held never releases (T5 caller must release in every path); onDone in .task isolation; intro in every macOS window; tvOS focus contention intro vs shell (MAC CHECK on device).
- Task 3: complete (commits 08a9008..393b727, review clean)
- Task 4: dispatched (BASE 393b727, implementer opus)
- Task 4: implementer DONE_WITH_CONCERNS; GPG timeout again; controller committed staged work signed as c5b70e9. Concerns: tvOS hidden bar unreachable by "up" if focus scroll keeps page >40 pt (Menu works); FrameTabBar extra props focus/scope; BackCommands no longer installs Escape/⌘[ at top level without dialog (Escape now reaches a focused field on macOS); switch panel leading-aligned (desktop right-aligns); introShowing + LaunchIntro.skips added. → review (sonnet).
- Ruling R-C4-4: from Task 5 on, implementers stage their work and do NOT commit; the controller commits signed (GPG passphrase prompts time out inside subagents) — cost if wrong: none (same content, one committer).
- Task 4 review (sonnet): spec ✅ (⚠️ pageTop 112 measured from safe area vs 60+80; plausible, test asserts constants), 2 Important: BackCommands change outside Frame; double .focused on avatar. → fix round 1 (resume implementer, stage only).
- Task 4: minor (deferred): Menu consumed on non-Home bar tabs on tvOS (mirrors desktop TOP_LEVEL back); FrameTabBarTests pageTop test asserts constants; switcher panel leading-aligned vs desktop right-aligned.
- Task 4: fix round 1/5 (3 addressed, 0 open — BackCommands outside Frame, single avatar focus binding, scrollToTop top page only; commits c5b70e9..2e18086). Re-review (sonnet) clean.
- T5 carry: Shell must pass `BackCommands(frame: app.frame)`; FrameShell(showsExit:true, exit: app.toggleFrame).
- Task 4: complete (commits 393b727..2e18086, review clean)
- Task 5: dispatched (BASE 2e18086, implementer opus, stage-only)
- Task 5: implementer DONE (committed by controller 1fbc996). Concerns: compile points (full() in withTaskGroup, NSApp? chaining, CommandGroup(after: .toolbar)); player fullscreen button in Frame says "Exit full screen" (desktop: "Exit Flick Frame") + PiP Frame handling not ported; scroll positions lost on Frame toggle; start-in-Frame with no main window yet; cursor hidden from FrameShell; macOS Settings now opens on General (desktop default). → review (sonnet).
- Task 5 review (sonnet): spec mostly ✅; Important: player full-screen button / mini player / fullscreenOnPlay don't follow desktop in Frame; verify AppModel.shared wiring for FrameCommands. Minor: start-in-Frame before window exists; no re-entrancy guard; test only covers restore(keepingFull:). → fix round 1 (resume, incl. the two cheap minors).
- Task 5: fix round 1/5 (3 addressed, 0 open — player follows Frame, AppModel.shared verified, re-entrancy + window wait; commits 1fbc996..7f0dafa). Re-review (sonnet) clean.
- Task 5: minor (deferred): setFrame/restoreFrame in unstructured Tasks; mini player tests not wrapped in #if os(macOS) (MAC CHECK: iOS test build); scroll positions lost on Frame toggle; cursor hidden from FrameShell.
- Task 5: complete (commits 2e18086..7f0dafa, review clean)
- Task 6: dispatched (BASE 7f0dafa, implementer opus, stage-only)
- Task 6: implementer DONE_WITH_CONCERNS (committed by controller). Concerns: isolated deinit / SettingsGroup EmptyView check / appearsActive compile points; right stick scroll not ported though the note says so; move/activate outside player → T7; router API additions fallback + on(pinned:) (intro swallow, picker shield); picker controller actions not ported; player always takes bumper seek; tvOS group without note.
- Ruling R-C4-5: right-stick scrolling is not ported (SwiftUI has no delta scroll for arbitrary scroll views; focus moves scroll the page) → the Game Controller note drops "right stick scrolls, " on Apple, parity row adapted — why: a note promising a missing control misleads — cost if wrong: port later via ScrollPosition.
- Task 6 review (sonnet): spec ❌ only on R-C4-5 (note still says right stick scrolls); otherwise ✅, design/timing sound. → fix round 1 (resume).
- Task 6: minor (deferred): GC observers never removed (singleton); repeat Task recreated on every analog change.
- Task 6: fix round 1/5 (1 addressed, 0 open — note drops right-stick clause, catalog key renamed, parity row added). Re-review: 3-line diff read in full by controller, ADDRESSED, JSON validated (deviation: no re-review subagent for a 3-line diff).
- Task 6: complete (commits 7f0dafa..HEAD, review clean)
- Task 7: dispatched (implementer opus, stage-only)
- Author 2026-11-28 (before sleeping): after chantier 4, chain chantier 5 and onward fully automatically. If GPG signing fails (no one to type the passphrase): commit with `-c commit.gpgsign=false` on chantier branches only, note it here; author re-signs on the Mac (`git rebase --exec 'git commit --amend --no-edit -S' main`). Try signed first each time.
- Author bug report 2026-11-28 (TestFlight build 2 on Apple TV): the Apple TV goes to screensaver/sleep during playback. Nothing in Swift (or desktop: mpv's own stop-screensaver, which libmpv render API does not do) prevents it.
- Ruling R-C4-6: add Task 7b (after T7, before T8): while playback is playing (not paused, not ended), iOS/tvOS `UIApplication.shared.isIdleTimerDisabled = true`, macOS `ProcessInfo.beginActivity([.idleDisplaySleepDisabled, .userInitiated])`; released on pause, end, error and player close; one owner (refcount-safe if two players), tests with an injected sleep-guard seam — why: author-reported bug, blocks normal use — cost if wrong: small.
- Chantier 5 plan drafted by agent (untracked): docs/superpowers/plans/2026-11-28-chantier-5-server.md, 17 tasks, D-C5-1..13. Controller must self-review it (esp. D-C5-5 seal/relay drop vs FlickServer requirements, D-C5-2 tvOS downloads drop) before executing after chantier 4.
- Task 7: implementer DONE_WITH_CONCERNS (committed by controller f1eacea, signed). Deviations: picker handler lets moves/A/playPause through (still pinned); picker layer set in RootView; typing blocks left/right/A, up/down leave the field (desktop rule); settings rows step on left/right; bar stays shown with spatial focus inside. Concerns: double activation with native focus (FKA); macOS beep on arrows (GCKeyboard doesn't consume); GCKeyboard permission unconfirmed; non-Shelf horizontal rows may not scroll page; per-screen focus memory not ported. → review (opus: riskiest task).
- Task 7 review (opus): Norigin port exact, R-C4-2 complete, tvOS split OK; Important: iPad player cover not on its own focus layer (shell targets reachable); typing flag may stick after field disappears. → fix round 1 (resume) incl. minors 3 (dict registry), 5 (lost key-up repeat), 6 (topLayer gating), 8b (up/down leave field while typing, desktop rule).
- Task 7: minor (deferred): double activation with Full Keyboard Access / iPad keyboard nav (spatial current should follow native focus); top layer derived from registered targets; text fields not spatial targets (desktop TextField is); wheel/drag don't hide focus; iOS root simultaneousGesture(TapGesture) needs runtime check (MAC CHECK); GCKeyboard beeps/permissions (MAC CHECK).
- Task 7: fix round 1/5 (6 addressed, 0 open — player cover layer (iOS; macOS shell disabled), typing cleared on disappear, dict registry, lost key-up, topLayer gating, up/down leave field; commits f1eacea..8e3b94e). Re-review (sonnet) clean.
- Task 7: complete (commits 286e187..8e3b94e, review clean)
- Task 7b: dispatched (BASE 8e3b94e, implementer sonnet, stage-only), brief task-7b-brief.md
- Task 7b: implementer DONE (committed 2700e15). Review (sonnet): Important: guard released on .buffering/.loading (mid-film sleep after seek/episode switch) → fix round 1 (resume) + tests default to a fake backend. Minor (deferred): holder not released if a model is dropped without leave().
- Task 7b: fix round 1/5 (2 addressed, 0 open — hold through buffering/loading-after-start, tests silence the shared backend). Re-review: controller read the production diff in full (refreshAwake intent rule, ScreenAwake.silenceForTests/InertBackend) and the 13 script-inserted test lines (all statement positions before `let/return PlayerModel(`): ADDRESSED, no new breakage (deviation: no re-review subagent; small diff).
- Task 7b: complete (commits 8e3b94e..HEAD, review clean)
- Task 8: dispatched (implementer sonnet, stage-only)
- Task 8: implementer DONE (committed e9f8ae3). Review (sonnet): Important: tvOS waiting screen has nothing focusable, breaks RemoteNavigationTests:99 → fix round 1 (resume) + catalog order + parity row cell. Minor (deferred): QR no fallback; CIContext per body eval.
- Task 8: fix round 1/5 (addressed — "Get a new code" focusable button + UI test, catalog order, parity cell). Controller read the fix diff in full: ADDRESSED. Leftover for T10: the auth.rs parity row has its Swift paths inside the Statut cell (4 cells, not 5) — fix in the ledger pass. Minor (deferred): newCode() untested.
- Task 8: complete (commits 447d4f9..HEAD, review clean)
- Task 9: dispatched (implementer sonnet, stage-only)
- Task 9 review (sonnet): spec ✅, Approved, 0 Critical/Important.
- Task 9: minor (deferred): RouteStack-wide prefersDefaultFocus relies on SwiftUI picking the pushed page's first control (MAC CHECK on tvOS; fallback takesRemoteFocusOnAppear on each page's first control); testIntroIsSkippedInUITests runs over the clone's real store; -FlickNoIntro DEBUG-only; fixed sleeps in UI tests.
- Task 9: complete (commits 1f09bcf..6b9092f, review clean)
- Task 10: dispatched (implementer sonnet)
- Task 10: complete (docs committed by controller; awk chantier-4 todo check empty). Final whole-branch review next (opus).
- Final review (opus): 0 Critical; Important I1 (leaving Frame during playback then closing the player re-enters full screen; setFrame should be sync), I2 (iOS root TapGesture affects every touch user — gate on focus.active), I3 (intro replays in every new window). Minor M1 (@Entry inputRouter needs `= nil`), M2 (onPreferenceChange self capture Sendable — MAC CHECK), M3 (flaky yields vs 32 ms covering), M4 (Back in Frame mac/iPad doesn't move spatial focus to bar — parity gap, later), M5 (double scaling picker initials), M6 (bumper closes non-dismissible dialog), M7 (Backspace not wired), M8 (quick switch off-window in narrow Frame).
- Ruling: fix wave = I1, I2, I3, M1, M3, M5, M6, M7 (one fixer, opus); M2 → MAC CHECK; M4, M8 parked (real, cosmetic/parity gap, no dependent work) — cost if wrong: small UI gaps until fixed.
- Final fix wave: dispatched (BASE 76775fb)
- UNSIGNED commit (GPG timed out, author asleep; per author instruction): da32621 final fix wave. All later unsigned commits are listed in docs/MAC-CHECKLIST.md re-sign step.
- Final fix wave re-review (sonnet): all 8 ADDRESSED, no new Critical/Important. Controller checked: no native TextField/SecureField outside FlickTextField (Backspace safe); FakeFullscreenWindow.full is settable.
- Final: minor (deferred): PinPad `erasing` duplicates the `typing` pattern; launchPlayed set by any intro end.
- CHANTIER 4 COMPLETE on branch chantier-4-frame (e48491d..da32621), not merged (nothing compiled). Next: chantier 5 on branch chantier-5-server from chantier-4-frame.
