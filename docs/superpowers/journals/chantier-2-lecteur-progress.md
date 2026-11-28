# SDD ledger — plan: /Users/seoloon/Documents/FlickSwift/docs/superpowers/plans/2026-11-15-chantier-2-lecteur.md

Spec: docs/superpowers/specs/2026-11-14-flick-swift-design.md (read in full by controller 2026-11-15).
Plan: read in full by controller 2026-11-15 against the spec.
Chantier 1 merged into main (fast-forward to 7d2d92a, 2026-11-15); branch chantier-1-socle deleted; no remote, nothing pushed.

## Carried over from chantier 1 session
- User answers: D11 = plan proposal (Ask = Resume + Start Over; Always resume = Resume only; Always start over = Play from 0, Resume in item menu). D12 = plan proposal (Display resolution kept everywhere; tvOS replaces only Frame sync + Motion smoothing by Match frame rate and dynamic range, off by default). D19 ad hoc local signing (identity "-", no team, never committed) authorised for Task 1 Step 6 only.
- Jellyfin test account unlocked; JellyfinLiveTests passed 3/3 on 2026-11-15. Rule stays: at most ONE live login attempt per run; stop on failure.
- Ruling C2-R1: AVAudioSession category .playback / mode .moviePlayback missing from plan (needed for PiP, AirPlay, background audio on iOS/tvOS) → add to Task 12/14 dispatch — cost if wrong: none.
- Ruling C2-R2: plan disk numbers stale (~20 GB free ≥ 15 GB) → Task 1 Step 0 passes if df still ≥ 15 GB.
- Parked from chantier 1 final review: add a test for the invalid-cert path through capped HTTPClient.data(for:limit:) when a chantier 2 task touches HTTPClient.
- Conventions from chantier 1 fix wave (see HANDOFF §4): UI literals go through L() / String Catalog (bundle .module); tvOS Store docs in UserDefaults (~500 KB budget); caches in Caches; ATS = NSAllowsArbitraryLoads only (NSAllowsLocalNetworking would disable it); item flags = partial patch + AppModel "catalogue changed" signal (progress reports must bump it); AppModel ready flag gates first loads.
- Builds: SCRATCH=<session scratchpad>; -derivedDataPath "$SCRATCH/dd" -clonedSourcePackagesDirPath "$SCRATCH/spm"; swift test --scratch-path "$SCRATCH/swiftpm". CODE_SIGNING_ALLOWED=NO always.

## Progress
HANDOFF updated on chantier-2-lecteur (e0c6f74).

## Pre-flight scan

| Tasks | Shared file / interface | Finding |
|---|---|---|
| T1 → T10 | MPVKit dep, `MPVMetalLayer`, Spike/ deleted in T10 | consistent |
| T1 → T4 | spike results → `MPVAbilities.current` values (D1, D2) | consistent |
| T3 → T4-T13 | Playback/Capabilities model, `EngineKind`, `PlaybackDecision.engine` | consistent |
| T3 → T6, T7, T12 | `PlaybackProvider` (markers/prerolls already exist in chantier 1) | consistent |
| T3 → T6/T7 → T11/T18 | `StreamTarget.tokenizedURL` (D6) | consistent |
| T4 ↔ T12 | `EngineContext.choice: PlayerEngineChoice` (`.alwaysMPV` case, raw "alwaysMpv" since chantier 1 fix) | consistent |
| T5 → T12 | `NativeEligibility` for subtitle-on-native relaunch | consistent |
| T8 dependency arrow | plan header "Core ← Playback ← Capabilities ← Player" vs T8 "Capabilities depends on FlickCore" | Ruling P1 |
| T8 → T10, T12, T14 | `CapabilityManager`, `Probes.softwareVideoCodecs` | consistent |
| T9 ↔ T17 | `PlayerEngine.pictureInPicture: PictureInPictureSource?` consumed in T9, type "produced" in T17 | conflict — Ruling P2 |
| T9 → T10, T11 | `PlayerEngine`, `EngineEvent`, `MPVOptions`, `apply(settings:playing:pip:)` | consistent |
| T11 (macOS host tests) | `AVDisplayCriteria` / `avDisplayManager` exist on tvOS only; test `displayCriteriaCarryFrameRateAndPQTransfer` runs under `swift test` on macOS | Ruling P3 |
| T12 → T13, T14, T17, T18 | `PlayerSession.play/reload/switchPurpose`, `EngineFactory` (real one in T14) | consistent |
| T12/T14 | AVAudioSession `.playback` / `.moviePlayback` absent from plan | Ruling C2-R1 (above) |
| T12 → T20 | progress reports → item progress visible after closing | must use chantier-1 `AppModel.commit`/`homeGeneration` signal — Ruling P4 |
| T13 → FlickUI | `Features/Player/*` in FlickUI consume FlickPlayer/FlickPlayback/FlickCapabilities, but T13 does not list Package.swift | Ruling P5 |
| T13 → T14 → T20 | `PlayIntent`, `Router.player`, `Router.play` (D9) | consistent |
| T16 ↔ T17 | T16 test `switchingEpisodeKeepsFullscreenAndPiP` before PiP exists (T17) | Ruling P6 |
| T2, T19 | parity row line numbers (274, 275, 299, 300, 270–315, 349) predate the chantier 1 fix wave | Ruling P7 |
| T13-T20 (all FlickUI) | plan predates the `L()` String Catalog convention + `noBareLiteralReachesSwiftUI` test | Ruling P8 |
| T1 Step 4 | "iPhone 17 Pro" simulator — installed is "iPhone 17" | Ruling P9 |
| T6, T20, T21 | live Jellyfin runs | rule: one live run per step, stop on login failure; never `FLICK_LIVE_WRITE` except T21 once |
| Each task self-consistency | tests vs code vs files | T1–T21 checked: T4 29 = 27 + 2; T8 10 ported tests listed; T10 deletes the Spike files T1 creates; no other task creates a file a later task contradicts |

Rulings:
- P1: FlickCapabilities depends on FlickCore only; FlickPlayer depends on Core + Playback + Capabilities — T8 text is explicit, header arrow is loose — cost: none.
- P2: T9 defines `PictureInPictureSource` (FlickPlayer, wraps `AVPictureInPictureController.ContentSource`); T17 builds `PiPController` on it — cost: none.
- P3: T11 splits criteria into a pure, all-platform part (refresh rate + `CMVideoFormatDescription` built from the `VideoStream`, tested on the macOS host) and a `#if os(tvOS)` wrapper making `AVDisplayCriteria` and setting it on the window — cost: the tvOS wrapper is compile-checked only.
- P4: closing the player / any report bumps `AppModel.homeGeneration` via `commit` (chantier 1 convention), and `catalog.invalidateItem` — cost: none.
- P5: T13 adds FlickUI → FlickPlayback, FlickPlayer, FlickCapabilities dependencies in Package.swift — cost: none.
- P6: T16 tests the handoff of PlayerModel flags (`fullscreen`, `pipActive`) across an episode switch; T17 wires the real PiP controller to that flag — cost: none.
- P7: parity rows located by content (Resume, Display resolution, Frame synchronisation, Fullscreen on play…), never by line number — cost: none.
- P8: every FlickUI string in chantier 2 goes through `L("…")` (HANDOFF §4); the guard test must stay green — cost: none.
- P9: use the "iPhone 17" simulator wherever the plan says "iPhone 17 Pro" — cost: none.
Task 1: dispatched (BASE e0c6f74, implementer opus — spike, judgment). Disk 46 GB free.
Task 1: implementer DONE_WITH_CONCERNS (commit 1806169, agent a5efe0f2f231335bf). 339 tests green, build-all ×3. No D20 stop. MPVAbilities: macOS hdrOutput=true, pip=false, hintAtRuntime=true; iOS/tvOS all false.
- Ruling R-T1-1 (filters): MPVKit 1.1.0-n9.0.2 lacks `acompressor`, `loudnorm`, `alimiter` and the `ac3` encoder (LGPL and GPL builds alike; only 13 audio filters: aformat amix anull aresample areverse asetrate atempo atrim equalizer firequalizer pan superequalizer volume). Ruling: no custom MPVKit build in chantier 2. Boost = `lavfi=[volume=<dB>]` only (no limiter); the options.rs test becomes `volumeBoostAddsGainOnlyWhenEnabled` with `"lavfi=[volume=6.02dB]"`. Volume levelling (loudnorm/acompressor) and Re-encode surround to Dolby Digital (lavcac3enc) become `adapted` (disabled, hint "Not available in this build.") on every platform; parity rows say so. Custom MPVKit build (FFmpeg with these LGPL filters) is offered to the author as a later item — why: building FFmpeg xcframeworks for 4 platforms is a project of its own, and the spec does not require these three features for v1 — cost if wrong: re-enable 3 settings and restore the limiter once a custom build exists (small, contained in options mapping + settings rows). Tell the author in the next summary.
- Carry to T9/T10: (a) display-resolution cap `vf=lavfi=[scale…]` needs copy-back decoding (`hwdec=auto-copy-safe`) while active; (b) MPVMetalLayer hops MoltenVK setters to main with `DispatchQueue.main.sync` → MPVEngine must never block the main thread on mpv (no terminate_destroy / sync commands on main), all mpv calls off-main; (c) all `load-*=no` options (load-scripts, load-stats-overlay, load-console, load-auto-profiles, load-select, load-commands, load-positioning, load-context-menu) are mandatory on macOS (LuaJIT → SIGKILL under hardened runtime) and "option not found" on iOS/tvOS — tolerate it; (d) `hwdec=auto-safe` logs two Vulkan-decode errors per file — prefer `hwdec=videotoolbox` or filter; (e) iOS views need `contentScaleFactor = traitCollection.displayScale`; (f) a C callback literal inside a @MainActor init inherits MainActor isolation → runtime trap; build callbacks in nonisolated contexts; (g) `mpv_set_property("af")` returns OK even when the chain fails.
- Tooling note: SwiftPM artifact downloads can hang on Keychain / Xcode GUI locks → use `--disable-keychain` and a private `--cache-path "$SCRATCH/spmcache"` (xcodebuild `-packageCachePath`).
- Author follow-ups: visual HDR check on an XDR display; one sandboxed run with real team signing (no disable-library-validation).
Task 1: review dispatched (package review-e0c6f74..1806169.diff, reviewer sonnet).
Task 1 review: spec ✅, quality Approved, 0 Critical/Important, 8 Minor.
- ⚠️ macOS render evidence = frame counters (VO gpu-next videotoolbox, moltenvk, 300 frames, 0 drops), no screencapture (unavailable in this environment); simulators have moving-image screenshots in SCRATCH. Ruling: accepted — mpv presenting frames through MoltenVK on a CAMetalLayer is the same path that the sim screenshots prove reaches pixels — cost if wrong: the author sees a black window on first macOS run, caught in T21 manual check. Other ⚠️ (Step 6/7/9 outputs, probe values) are implementer evidence in task-1-report.md; accepted.
- Minor carried: #5 (macOS HDR visual check missing from parity "À essayer par l'auteur") → Task 2 adds it (same file). #1/#2/#4 spike-only, folder deleted by T10; T10 must not copy those patterns (destroy-after-failed-init, update-callback cleared before release, full load-*=no on every core). #3 PiP cost measured with BLOCK_FOR_TARGET_TIME=1 → T17 re-measures with 0 if it revisits mpv PiP. #6 make-sample-media can spin on nil audio format / failed writer → parked (dev tool, minor). #7 MPVMetalLayer test → T10 adds a focused test (1×1 ignored; background setter applied on main). #8 SwiftPM cold-cache hang → HANDOFF note at chantier end.
Task 1: complete (commits e0c6f74..1806169, review clean)
Task 2: dispatched (BASE 1806169, implementer sonnet — doc inventory from desktop source).
Task 2: implementer DONE_WITH_CONCERNS (commit 1ad754f, agent a301f444933ad79f4); concerns are scope/format observations → review (reviewer sonnet).
Task 2 review: spec ✅, quality Approved, 0 Critical/Important, 5 Minor. Controller chose to fix #1 (presenter/macos.rs + mod.rs wrongly `dropped` → would hide real work), #2 (Resume says "à confirmer par l'auteur" but D11 is confirmed), #3 (Motion smoothing dependency note) — fix round 1 sent to implementer. #4/#5 parked (polish: note-row status wording, spec refs on spec-born rows). ⚠️ `todo (…)` with parenthetical: precedent exists in ledger (General › Start in Flick Frame); accepted.
Task 2 fix round 1: 2bf3385 (3 rows fixed); controller verified the 4-line diff directly (docs-only, all three fixes as asked, no other change).
Task 2: complete (commits 1806169..2bf3385, review clean, 2 minor parked)
Task 3: dispatched (BASE 2bf3385, implementer sonnet — port with full interface list).
Task 3: implementer DONE_WITH_CONCERNS (commit 90f2104, agent a74c56f62c1dca929): concerns = switchesToHDR required key, probedAt numeric Date coding, FakeProvider.reports untested → review (sonnet).
Task 3 review: spec ✅, quality Approved, 0 Critical/Important, 5 Minor. ⚠️ ClientProfile unchanged: implementer says it already matches playback.rs field for field — accepted.
- Parked: #1 switchesToHDR / engine required on decode, #2 probedAt numeric Date, #3 OSKind raw `macOS` vs desktop `macOs` — capability reports and decisions are in-process only (never persisted or exchanged with the desktop); if a later task persists them, use decodeIfPresent and .iso8601 — cost: a decode failure on an old cache, local. #4 FakeProvider.reports untested → T12 (PlayerSession reporting tests) exercises it. #5 PlaybackDecision.engine defaults to .mpv → carry to T5: the engine step sets `engine` explicitly on every path.
Task 3: complete (commits 2bf3385..90f2104, review clean)
Task 4: dispatched (BASE 90f2104, implementer opus — core logic port, 29 tests).
- Carry note (R-T1-1): the engine keeps the desktop's AC3 re-encode path and its test; T9/T19 guarantee `ac3Reencode` can't be enabled while the build lacks the ac3 encoder.
Task 4: implementer DONE (commit 2182ea0, agent a00714abf4863a100), 29/29, full 381. Notes for T5: D5 rewrites the mpv video plan regardless of engine → native-engine path must restore HDR passthrough; T5 skips its step when input.engine == .desktopParity. → review (opus).
Task 4 review: spec ✅ (27 tests compared one by one with tests.rs), quality Approved, 0 Critical/Important, 7 Minor. ⚠️ fixture init defaults spot-checked by reviewer; run results = implementer evidence — accepted.
- Carried into T5 (same target): #1 desktopParity detected by value equality → T5 replaces with an explicit marker (e.g. `EngineContext.skipsEngineStep`), fixes the doc comment; #2 native HDR path must recompute video plan, drop D5's hdr-tonemap reason and relabel; #3 D5 DV branch test; #4 mbps message assertion in bitrateLimitTriggersCappedTranscode; #5 `Unplayable: LocalizedError` (errorDescription = message); #6 TrackRequest JSON round-trip test. #7 report miscount (28 codes, not 30) — nothing missing.
Task 4: complete (commits 90f2104..2182ea0, review clean)
Task 5: dispatched (BASE 2182ea0, implementer opus — engine choice logic + T4 hand-offs as a separate commit).
Task 5: implementer stopped by usage limit; resumed via SendMessage after reset.
Task 5: implementer DONE_WITH_CONCERNS (e060049, 2d4b137), 400 tests. Concerns = judgment calls (matchDisplay+switchesToHDR counts as HDR display on mpv path; AirPlay throws Unplayable when needed server stream disallowed; NativeIneligible.context extra field; engine messages authored; every transcode = server HLS for D3) → review (opus).
Task 5 review: spec ✅, quality Needs fixes — 2 Important, 8 Minor.
- I1 (loop): native Atmos switch ignores `settings.audio.channels` (stereo choice overridden).
- I2 plan-mandated ("le reste suit le plan déjà calculé") — Ruling R-T5-1: on `.native`, an audio `.bitstream` plan other than the native E-AC3 JOC one is recomputed as the PCM plan (as if passthrough were off) with one info reason `native-audio-system` "The system player handles the audio output; passthrough settings apply to mpv only." — why: D14 (bitstream unavailable with the system player) and spec §3 table (AVPlayer passthrough is the system's own on tvOS/iOS, not Flick's setting); on AirPlay the local AVR is not the output — cost if wrong: Technical Details text on native sessions; decision engine only, no playback impact (AVPlayer ignores the plan's device).
- Minor M2 (embedded SRT in a transcode reported as "External SRT…") folded into the round (one-line wording fix).
Task 5: minor (deferred): AirPlay decision keeps local-only facts (swdec reasons, hardwareDecode, local display name in video plan) — revisit in T18.
Task 5: minor (deferred): DV profile 7 FEL in MP4 on DV display goes native; AVPlayer can't decode P7 — consider "DV profile 5/8 only" in D3; T12 runtime fallback catches it.
Task 5: minor (deferred): cross-scenario test hand-duplicates DecideTests inputs and never exercises iOS/tvOS nativeMultichannel.
Task 5: minor (deferred): `localOutputs` inner `log` shadows outer `log` (rename).
Task 5: minor (deferred): AirPlay container-only failure with direct stream refused → `.transcode(nil,nil,…)` untested/uncommented.
Task 5: minor (deferred): parity row "Direct Play AirPlay … airplay-server-hls (D7)" still todo — T18 owns it.
Task 5: minor (deferred): report miscounts cross-scenario runs (864, not 1,728).
Task 5: fix round 1/5 (3 addressed, 0 open — native Atmos honours channels; R-T5-1 native PCM + native-audio-system; SRT wording; commits 2d4b137..48c2383). Judgment: spatial-needs-bitstream dropped on native recompute — accepted by re-reviewer.
Task 5: minor (deferred): on AirPlay, nativeAtmosRoute tests the local device's nativeMultichannel though the receiver is remote — T18.
Task 5: complete (commits 2182ea0..48c2383, review clean after 1 fix round)
Task 6: dispatched (BASE 48c2383, implementer sonnet). Live: one read-only run, FLICK_LIVE_WRITE unset (not in .env.local) → liveReportRoundTrip skipped.
Task 6: implementer DONE (0b64e0e, agent a81ce2a7f211ef493): 10/10 unit, live 4 pass + liveReportRoundTrip skipped, full suite with live skipped. Controller secret check: host/user/password absent from diff and report. → review (sonnet).
Task 6 review: spec ✅, quality Approved, 0 Critical/Important, 4 Minor. ⚠️ resolved by controller: Redact.tokenKeys covers api_key=, ApiKey=, X-Plex-Token= (FlickNet/Redact.swift:6); Range-ignored 200 bounded by http.data(for:limit:) (chantier 1 cap) — accepted.
Task 6: minor (deferred): JellyfinProvider `token` widened from private to internal for the extension — consider an internal accessor.
Task 6: minor (deferred) → carry T11: external subtitle URLs have no api_key; AVPlayer/AirPlay side-loading can't authenticate.
Task 6: minor (deferred) → carry T11: `tokenized` appends api_key even if TranscodingUrl already has ApiKey (Jellyfin 10.9+ puts ApiKey in TranscodingUrl) — skip when present.
Task 6: minor (deferred): liveReportRoundTrip restores Stop at 0 when original == 0 (may not restore unplayed state).
Task 6: complete (commits 48c2383..0b64e0e, review clean)
Task 7: dispatched (BASE 0b64e0e, implementer sonnet). No FLICK_PLEX_URL → PlexLiveTests skip.
Task 7: implementer DONE (86a83de, agent a02068853c43493a0), 12 tests, no RED run on record (tests+impl written together). → review (sonnet).
Task 7 review: spec ✅, quality Approved, 0 Critical/Important. ⚠️ Redact masks X-Plex-Token (checked: Redact.swift:6); PlexProvider Sendable — compiled under strict concurrency, accepted; live Plex not possible (no server).
Task 7: minor (deferred): no RED run on record (process deviation; reviewer found every test able to fail).
Task 7: minor (deferred): test fixtures loaded with `try? … ?? Stub.empty(500)` mask a missing fixture.
Task 7: minor (deferred) → carry T11: Plex external subtitle URLs carry no token (AVPlayer side-load would need it).
Task 7: minor (deferred): PUT-before-start.m3u8 order not asserted.
Task 7: complete (commits 0b64e0e..86a83de, review clean)
Task 8: dispatched (BASE 86a83de, implementer opus — platform probes ×3 OS, judgment on SDK 26 APIs).
Task 8: implementer DONE_WITH_CONCERNS (1ed1eba, agent a9f9372ac0bb3452b): 14/14, full 430, build-all ×3, 0 GPL/smbclient.
- Ruling R-T8-1: `DisplayCapabilities.dolbyVision` = nil everywhere (availableHDRModes deprecated on iOS/tvOS 26, unavailable on macOS; no successor) — honesty rule wins over a guessed true — so T5's engine-native-dv path is dormant; DV content still reaches AVPlayer via engine-native-hdr where mpv lacks HDR output — cost if wrong: DV-capable TVs get HDR10 instead of DV until a detection API exists; tell the author.
- Concerns accepted for review: scene-based UIScreen access (UIScreen.main deprecated), UIScene connect/disconnect, extra eligibleForHDRPlaybackDidChange trigger, own iOS/tvOS display ids, no macOS audio-device hot-plug refresh (desktop parity).
- Carry → T9: `core/capabilities.rs` registry row (Task 3 scope) still todo → mark ported.
→ review (sonnet).
Task 8 review: spec ✅, quality Approved, 0 Critical/Important, 6 Minor. ⚠️ iOS/tvOS paths compile-checked only (P3-style cost accepted); DV API claim accepted under R-T8-1.
Task 8: minor (deferred) → carry T12: UIScene.willConnect may fire before the scene is in connectedScenes; first probe before any scene caches [] — re-probe displays lazily when the cached list is empty / on didActivate.
Task 8: minor (deferred): bindMemory rebinding of UInt64 buffers in AudioProbe+macOS (use withMemoryRebound / raw loads).
Task 8: minor (deferred): no macOS audio hot-plug refresh (desktop parity; kAudioHardwarePropertyDevices listener is a cheap follow-up).
Task 8: minor (deferred): route-change bursts start concurrent probes (debounce/coalesce).
Task 8: minor (deferred): osVersion string differs from desktop's long_os_version (cosmetic).
Task 8: minor (deferred) → carry T12: iOS/tvOS display ids `main` / `external-<n>`, pixel units differ from macOS points — player-window lookup must use the same scheme.
Task 8: complete (commits 86a83de..1ed1eba, review clean)
Task 9: dispatched (BASE 1ed1eba, implementer opus — engine contract + options mapping with spike carry-forwards R-T1-1, P2).
Task 9: implementer DONE_WITH_CONCERNS (0b109de, agent a81807b4a6e3648a3): 22 focused, full 452, build-all ×3. hwdec = videotoolbox / videotoolbox-copy with display cap; load-*=no listed on every OS (T10 tolerates "option not found").
- Concern 2 → carry T19 (and T13 decision input): AC3 re-encode plan would play as PCM — force `ac3Reencode = false` wherever the decision input is built until the build has the encoder (R-T1-1).
- Concern 1 (user extra mpv options can re-enable load-scripts/config → macOS SIGKILL) → left to the reviewer as a named judgment.
→ review (opus).
Task 9 review: spec ✅, quality Needs fixes — 3 Important (1 plan-mandated), 5 Minor.
- Ruling R-T9-1 (I1, plan-mandated vs `extraMPVOptionsComeLastSoTheyWin`): extras still come last and win, except a safety set that is filtered out of `extra` before appending: `osc`, `ytdl`, `script`, `scripts`, `include`, `config`, `config-dir`, and every `load-*` name. Test `extrasCannotReenableLua`. — why: under the sandbox/hardened runtime any Lua path SIGKILLs the app on every playback until the user edits Advanced settings; the desktop isn't sandboxed so its rule doesn't transfer — cost if wrong: a power user can't load mpv scripts (impossible under the sandbox anyway).
- Ruling R-T9-2 (I2): add `MPVAbilities.ac3Encoder: Bool` — `false` in every `current(_:)`, `true` in `desktopParity` (keeps the ported desktop test). Decide plans the AC3 re-encode only when `ac3Encoder`; otherwise the PCM plan. Defensive: `MPVOptions.decision` treats `.bitstream(reencoded: true)` as PCM (spdif cleared, channels set). Fix the stale "disabled in the UI" comment. — why: honesty rule D2 (never plan what the engine can't do), in the spirit of D1 — cost: one field, tests.
- I3: `endFileError` emitted only when the file ends on an error; nil = mpv gave no reason. Doc fix; T10 follows it.
- Folded minors (doc only): M2 engines route `send(.stop)` to `stop()`; M3 reword "blocking work off main" (stats/liveTiming are synchronous property reads); M4 `events` is single-consumer.
Task 9: minor (deferred): PlayerCommand not Codable (nothing serialises it).
Task 9: minor (deferred) → carry T19: Night mode / Loudness (volume levelling) silently ignored — UI must disable them (R-T1-1).
Task 9: fix round 1/5 (3 addressed + docs, 0 open — R-T9-1 safety filter, R-T9-2 ac3Encoder ability, endFileError contract; commits 0b109de..a90606f).
Task 9: minor (deferred) → carry T10: safety filter matches exact names; normalise `no-` prefix and list suffixes (`-add/-append/-set/-pre/-clr/-remove/-toggle`) before matching (e.g. `scripts-append`).
Task 9: complete (commits 1ed1eba..a90606f, review clean after 1 fix round)
Task 10: dispatched (BASE a90606f, implementer opus — libmpv interop + concurrency).
Task 10: implementer NEEDS_CONTEXT (no code): sync libmpv get/set/command take the core lock, which can wait on the vo thread, which waits on main (MPVMetalLayer main.sync) → any sync libmpv call on main can deadlock, incl. Task 9's sync stats()/liveTiming().
- Ruling R-T10-1: no libmpv call ever runs on main. `send`/`apply`/`load` validate synchronously (bounds → throws) and enqueue with `mpv_set_property_async` / `mpv_command_async` (errors arrive as reply events → logged; load failures → endFileError/plrCommand path); `liveTiming()` reads a cache the event loop keeps from observed properties (time-pos before the 250 ms throttle, speed, pause, paused-for-cache) plus the capture time (monotonic) so the UI interpolates (store.ts, ≤ 1 s ahead) — no forward estimate in the engine; `stats()` returns the cached LiveStats and kicks one async refresh (one poll stale; first call empty — Technical Details polls periodically); shutdown = async `quit`, destroy off main. Task 9's signatures stay. — why: the deadlock is structural (CA forbids off-main layer changes, MoltenVK needs them applied before continuing); the contract only needs freshness at polling cadence — cost if wrong: stats one tick behind.
Task 10: implementer DONE_WITH_CONCERNS (4dbec16, agent a9681a262299678f3): full 475, FLICK_MPV_TESTS focused 36/36 + decoder-list, build-all ×3, licence clean. R-T10-1 in place (LiveTiming gains `capturedAt`).
- Carry → T12: decoder-list mismatch note goes through an init callback for new `CapabilityManager.add(notes:)`; the T12 engine factory must connect them.
- Concerns for review: MPVEngine.swift 478 / MPVEventLoop.swift 382 lines with several types; spike deletion → parity author checklist says run from a90606f; duration/tracks/chapters held until file-loaded (beyond desktop).
- Security-guidance commit review did not run (HTTP 429) — told the author.
→ review (opus).
Task 10 review: spec ❌ (1), quality Needs fixes — 1 Important (option-not-found tolerance on every OS, must be iOS/tvOS only), 8 Minor. Folded into round 1: M1 thread asserts in all fake-core tests + background/foreground test; M2 decoder-list flag consumed only with a real callback; M3 capturedAt doc (age only when playing, × speed); M4 pending subtitles tied to the load they belong to.
Task 10: minor (deferred): playback-restart also resets the demuxer-cache-time throttle (desktop resets only last_pos); throttle test clock goes backwards.
Task 10: minor (deferred): one drain closure per wakeup (coalesce with a flag).
Task 10: minor (deferred): MPVEngine.swift / MPVEventLoop.swift hold several types — split later.
Task 10: minor (deferred): start stores the layer before its closed guard (cosmetic).
Task 10: fix round 1 implemented (5ef0663): 41/41 guarded focused, full 479, build-all ×3. → scoped re-review (sonnet).
Task 10: fix round 1/5 (5 addressed, 0 open — platform-gated option tolerance, off-main asserts, decoder-list flag, capturedAt doc, subtitles keyed by loadfile reply → playlist_entry_id; commits 4dbec16..5ef0663).
Task 10: minor (deferred): requests[id] not removed when commandAsync/setPropertyAsync throws synchronously (pre-existing small leak); loadfile-failure subtitles kept until stop.
Task 10: minor (deferred): parity.md says vid=no/vid=auto is iOS/tvOS only but the test expects it on the macOS host — align doc with enterBackground gating.
Task 10: complete (commits a90606f..5ef0663, review clean after 1 fix round)
Task 11: dispatched (BASE 5ef0663, implementer opus — AVPlayer engine, P3 split, T6 tokenized fix).
Task 11: implementer DONE_WITH_CONCERNS (c9c7759, agent af41bb37183d3b616): full 488, build-all ×3, licence clean; AVPlayer tests ungated (~12 s sample generation).
- Carry → T12: `EngineLoad.source: MediaSource?` (new) must be passed by the session or native tracks lack streamIndex; T12 sets/clears tvOS display criteria on the window (P3, `make(…, matchDisplay:)`).
- Author on-device checks: refreshRate 0 when fps unknown; PiP 2.2× subtitles on AVPlayer; subtitle position.
→ review (opus).
Task 11 review: spec ✅, Approved but 1 Important (HLS video format read once at readyToPlay → no videoReconfig / frame rate on the main native path) → fix loop. Folded minors: M1 pause-before-end, M2 setPause(false) after end, M3 seekRelative/liveTiming stale base, M4 buffering flicker at start, M5 emitBuffered fallback to ranges.last, M7 Redact case-insensitive keys, M8 no-callbacks-after-stop/reload test.
Task 11: minor (deferred): DV on AV1 (profile 10) gets AV1 codec type in display criteria; vp8/vc1/other fall back to HEVC (comment).
Task 11: minor (deferred): AVPlayerEngine.swift 637 lines — NativeTitle could move out.
Task 11: minor (deferred) → carry T16/T19: AVPlayer `videoBitrate` = indicatedBitrate (video+audio) — label it as stream bitrate in Technical Details.
Task 11: fix round 1/5 (8 addressed, 0 open — HLS late video format re-read, end/pause edges, seek base, buffering, buffered range, Redact case-insensitive, no-events-after-stop test; commits c9c7759..2f68a71).
Task 11: minor (deferred): AVPlayer togglePause after the end emits paused(true) (wantsPlay still true) — align with M2 rule.
Task 11: minor (deferred): Redact `pin=` case-insensitive substring also matches e.g. `SPIN=` (marginal).
Task 11: author on-device check: HLS KVO trigger for the late video format (Jellyfin remux on AVPlayer).
Task 11: complete (commits 5ef0663..2f68a71, review clean after 1 fix round)
Task 12: dispatched (BASE 2f68a71, implementer opus — session orchestration, many carries).
Task 12: implementer DONE_WITH_CONCERNS (97f0ddf, agent a9dae8248db9c4e9b): 27/27 focused, full 519, build-all ×3, licence clean.
- Contract extended: PlayerEngine gains `appliedOptions`, `correctVideoOutput(_:display:)`, `fallBackToPCM(exclusive:)` (no-ops on AVPlayer) → judged in review.
- FlickPlayer now depends on FlickCatalog; init gains `abilities`, `catalog`, `audioSession` (defaults).
- Carry → T13/T14: build the session on `SystemEngineFactory`; tvOS `session.displayCriteria = WindowDisplayCriteria(window:)`; providers via `Catalog.playbackProvider`.
- Carry → T15: subtitle menu on native must offer the server's streams (relaunch on mpv only works for tracks AVPlayer lists otherwise).
→ review (opus).
Task 12 review: spec ❌ (native subtitle relaunch unreachable in production), quality Needs fixes — 2 Important (stale deferred relaunch ignores generation; native subtitle relaunch path), 9 Minor. Contract extension (appliedOptions/correctVideoOutput/fallBackToPCM) judged the right shape.
- Ruling for I2: add a session entry point keyed by the server stream (`selectSubtitle(streamIndex:)` / `selectAudio`-symmetric as needed) that runs NativeEligibility and relaunches on mpv; T15's menu calls it. Test drives that entry point.
- Folded minors: M1 forced resume uses engine-level pause state; M2 volume/muted not dropped without a current title; M3 fallback-once per title + skip fallback when the re-decision is still native (AirPlay); M4 `work` pruned; M5 document mpv measured fps nil at first videoReconfig (or drop); M6 await in-flight audio-session activation; M7 external flag from the stream; M8 split PlayerSession.swift (+Events, Current); M9 tests for stale play and replaced-engine events.
- Carry → T14: `catalog:` must be passed (default nil silently disables P4 invalidation).
Task 12: fix round 1 implementer stopped by usage limit; resumed via SendMessage after reset.
Task 12: fix round 1 implemented (413f225 split, 3b1bd73 fixes): 29/29 focused, full 522, build-all ×3. → scoped re-review (sonnet). Implementer note → carry T15/T11 follow-up: D22 rank matching can mis-map subtitles in an MP4 mixing PGS and text.
Task 12: fix round 1/5 (all addressed, 0 open — generation-guarded restartLater, selectSubtitle(streamIndex:) native path, enginePaused, volume/muted ungated, per-title nativeFailure + AirPlay error, work pruned, docs, split; commits 97f0ddf..3b1bd73).
Task 12: minor (deferred): selectSubtitle before the track list arrives relaunches instead of selecting (rare).
Task 12: minor (deferred): aStaleRelaunch second half asserts work.isEmpty without idle() (slightly timing-dependent).
Task 12: complete (commits 2f68a71..3b1bd73, review clean after 1 fix round)
Task 13: dispatched (BASE 3b1bd73, implementer opus — PlayerModel/flow/clock/explain/quality ports; P5 deps; AppModel session ownership D8).
Task 13: implementer DONE_WITH_CONCERNS (8725e6e, agent a7214ff7c63fac672): 26 focused, full 548, build-all ×3, L() guard green, 31 catalog keys. AppModel gains `capabilities` and lazy `player: PlayerSession` (SystemEngineFactory + capabilities + Catalog).
- Judgment calls for review: P4 commit (end → played, position 0; earlier → position-only override); preroll failures skip to the title; "on this computer" kept on iPhone/TV; skipLabel in FlickUI; PlaybackClock now: param.
→ review (opus).
Task 13 review: spec ✅, quality Needs fixes — 2 Important (P4 commits ~98 % unwatched on every Up Next advance; a D8-displaced window keeps its countdown and unguarded subtitle pick), 5 Minor.
- Ruling R-T13-1 (I1): leaving at/after the Up Next threshold (`pos >= creditsStart ?? duration - nextUpWindowMs`, next episode or not) commits `played: true, positionMs: 0`; otherwise position-only. Clearing the override after the post-Stop invalidation is deferred (chantier-1 FlagOverride semantics; another device's later progress stays hidden until the next local playback of that item) — cost: stale resume point in a multi-device edge case; final review to triage.
- Ruling R-T13-2 (display note wording): "on this computer" on macOS, "on this device" on iOS/iPadOS/tvOS — as the plan does for the passthrough note (adapted to the platform); catalog keys for both.
- Folded minors: M1 auto-skip/countdown only after this load reached playing/paused; M2 start item/markers/adjacent loads before the preroll lookup; M4 Quality.text format via L(); M5 isPlayable registry row notes `.other`.
Task 13: minor (deferred): restart doesn't stop the old title until the new session.play (session stops it then; desktop stops at unmount).
Task 13: fix round 1 implemented (ac121c8): focused green ×4, full 552, build-all ×3. → scoped re-review (sonnet).
Task 13: fix round 1/5 (all addressed, 0 open — Up Next threshold played commit, displaced window, platform display note, loadStarted gate, early details, L() format, registry; commits 8725e6e..ac121c8).
Task 13: minor (deferred): pickDisplayLimit not behind ownsSession (displaced window applies the global setting to the other title — harmless).
Task 13: minor (deferred): "this device" catalog key added by hand (macOS-only sync could mark it stale).
Task 13: complete (commits 3b1bd73..ac121c8, review clean after 1 fix round)
Task 14: dispatched (BASE ac121c8, implementer opus — player views, navigation, demo; captures on iPhone sim + macOS).
Task 14: implementer DONE_WITH_CONCERNS (9b3ec80, agent aeb014691d1fb5774): full 554, build-all ×3, L() guard green. Controller looked at ios-chrome-visible.png (video playing, bottom bar: title, Ends at, timeline with clocks, volume, ±10 s / pause, menu gear) and macos-chrome-visible.png (in-app capture, chrome correct, Metal video not captured — expected).
- Open for later tasks: tvOS remote/focus model not run on a simulator (T21 tvOS check); AirPlay/PiP/fullscreen slots (T16–18); iPhone landscape (T16); macOS traffic lights stay when chrome hides; catalog sync from macOS drops iOS-only keys (keep re-adding "this device").
→ review (sonnet).
Task 14 review: spec ✅, quality Approved, 0 Critical/Important, 9 Minor. ⚠️ device-only: tvOS focus/remote flow, hover while pointer hidden, Metal compositing under chrome on macOS → T21 checks.
Task 14: minor (deferred) → carry T15: macOS overlay doesn't disable/hide the shell beneath (Tab/VoiceOver reach the sidebar; Space there calls router.go, closing the player) — `.disabled` + `.accessibilityHidden` on shell content while the player is open.
Task 14: minor (deferred) → carry T16: SpringFollower clamps dt to 0.1 s instead of snapping after a long gap; VolumeControl onKeyPress doesn't set keys = true; tooltip clamp 64 pt vs width up to 256 pt; TimelineView(.animation) redraws while paused; no unit tests for SpringFollower / volume draft / ms(at:).
Task 14: minor (deferred) → carry T15: Back from the Episodes panel should refocus the Episodes button (PlayerView.tsx:812-815).
Task 14: minor (deferred): server badge from model.intent.item may be stale after switchTo (same server, cosmetic); VoiceOver can't reach hidden chrome (desktop parity).
Task 14: complete (commits ac121c8..9b3ec80, review clean)
Task 15: dispatched (BASE 9b3ec80, implementer opus — player menu + playback info; carries T12 subtitle entry point, T11 bitrate label, T14 M1 shell isolation).
Task 15: implementer stopped by usage limit; resumed via SendMessage after reset.
Task 15: implementer DONE_WITH_CONCERNS (b3fd12e, agent a8def5729634454ce): full 560, build-all ×3, L() guard green. Controller viewed ios-details.png (glass card, Direct Play pill + text, Picture/Sound/Decoding/Player facts, Measured now with video in/out and audio in, Fewer Details).
- Ruling R-T15-1: the desktop boost hint "Louder than 100 %, without clipping." is false in this build (no limiter, R-T1-1) → drop ", without clipping" ("Louder than 100 %.") until a limiter exists — honesty rule wins over word-for-word — to apply in the next fix round.
- Audio/video picked by engine id (no server-stream entry for them); subtitles via selectSubtitle(streamIndex:). New public `PlayerSession.source`; DEBUG `-FlickDemoPlayerMenu`.
→ review (sonnet).
Task 15 review: spec ✅, quality Approved, 0 Critical/Important, 7 Minor. Small fix round sent: R-T15-1 hint + M1 cameFrom recorded on open, M2 focus bounded to the menu (.focusSection), M3 MenuRow accessibility label, M4 reset page on open not close, M5 CappedScroll seeded height.
Task 15: minor (deferred): "Presenter" row repeats "Player" (desktop Presenter = render path); Frames collapses to a single "—" when all nil.
Task 15: fix round 1 implemented (122483e): focused 26/26, full 560, build-all ×3. → scoped re-review (sonnet).
- Ruling R-T16-1 (Step 3 capture): no Seoflix playback from the app in T16 — it would need the test credentials typed into the app (never displayed/handled outside .env.local) and would send real Start/Progress/Stop reports changing the server's resume state. Use the DEBUG demo instead, extended with a synthetic series (2 episodes, a credits marker) so Up Next and the Episodes panel render; live-server playback check goes to T21 with the author — cost: real-server look of Up Next unverified until T21.
Task 15: fix round 1/5 (6 addressed, 0 open — boost hint R-T15-1, cameFrom in open, focus section macOS/tvOS + tvOS bar disabled while menu open, row a11y labels, reset on open, seeded scroll height; commits b3fd12e..122483e).
Task 15: minor (deferred): cameFrom not cleared when the menu reopens at the root (only matters if the view survives close/reopen); tvOS bar dimmed while the menu is open — author's visual call.
Task 15: complete (commits 9b3ec80..122483e, review clean after 1 fix round)
Task 16: dispatched (BASE 122483e, implementer opus — episodes panel, Up Next, Skip, fullscreen; R-T16-1 demo series; T14 deferred chrome minors folded).
Task 16: implementer DONE_WITH_CONCERNS (0de2dc5, agent a1802589e6cdd14f6): 30/30 focused, full 568, build-all ×3. Controller viewed ios-upnext-countdown.png (landscape, glass Up Next card "UP NEXT / S1 E3 · Harbour", Next Episode filling, View Credits).
- Engine finding (Important, from the implementer): mpv reads the layer size only at video load and doesn't follow later resizes (macOS window resize, fullscreen toggle mid-playback, iPad rotation likely wrong) → to fix in the T16 fix round (systematic debugging; engine/surface), before T17.
- Judgment calls for review: "S1 E2 · Title" (desktop) over the brief's "S1:E2"; "Now playing" on the current episode; Back leaves fullscreen first on macOS.
→ review (sonnet).
Task 16 review: spec ✅, Approved with fixes — 2 Important (macOS Fullscreen-on-play loads during the window animation → wrong mpv size; iPhone start depends on one callback with no unconditional fallback), 6 Minor.
- Ruling R-T16-2: fix the root cause in the engine/surface — mpv must follow layer resizes (systematic debugging; likely tell mpv on bounds/drawableSize change, e.g. update drawableSize + force a vo reconfig/redraw, or the MoltenVK swapchain out-of-date path) — then the iPhone landscape gate and any macOS gate become unnecessary or a safety net only. I2: start unconditionally after the fallback timeout regardless of the scene probe.
- Folded minors: M2 orientations read from the bundle's Info.plist; M3 restore() waits for an in-flight transition; M4 Skip disabled when the error screen shows; M5 VolumeControl.change task stored/cancelled.
Task 16: minor (deferred): Back needs two presses with Fullscreen on play on macOS (QuickTime-style, registry adapted) — author's call.
Task 16: fix round 1 implementer (agent from previous session) stopped by the weekly usage limit mid-debugging (uncommitted RED repro test `theVideoOutputFollowsALayerResize` in MPVEngineTests.swift: osd-dimensions stays 640x360 after a layer resize to 1000x1600; FLICK_RESIZE_TRY experiments did not change it). Session resumed 2026-11-19; old agent unreachable → fresh implementer (opus) for round 1 with the report file + the uncommitted repro.
- Ruling C2-R3: keep building in the previous session's scratchpad (/private/tmp/claude-501/-Users-seoloon-Documents-FlickSwift/f82c6ef0-64ee-46af-bc84-0a30d7428184/scratchpad: dd 3.5G, spm 2.0G, swiftpm 3.1G) instead of the new one — only 15 GiB free, re-cloning MPVKit and rebuilding would cost ~9 GB and an hour — cost if wrong: none (still scratch, cleaned at chantier end).
Task 16: fix round 1 dispatched (FIX_BASE 0de2dc5, fresh implementer opus, agent a16951275e3910514 — I1 mpv resize root cause, I2 unconditional start, M2-M5).
Task 16: fix round 1 implemented (6b76423): full 580 (FLICK_MPV_TESTS=1), resize test RED without hook / GREEN with, build-all ×3, licence clean. Mechanism = forced VO reconfigure (MPVResizeSync nudges video-aspect-override 1 px and back; redraw when paused) — moltenvk context VO_NOTIMPL, android-surface-size compiled out. iPhone landscape gate removed. → scoped re-review (sonnet, agent a7a77d646c510d806).
- Author on-device checks (T21): macOS live resize stutter (2 reconfigures per resize), fullscreen transition, iPad rotation, tvOS.
Task 16: fix round 1/5 (6 addressed, 0 open — mpv follows layer resizes via forced VO reconfigure, iPhone gate removed, Info.plist orientations, restore waits for transition, Skip under error, volume task cancelled; commits 0de2dc5..6b76423).
Task 16: minor (deferred): MPVResizeSync stays in `nudging` if the nudge never yields a changed video-out-params (stalled/odd stream) → later resizes ignored until next load/stop; add a watchdog timeout.
Task 16: complete (commits 122483e..6b76423, review clean after 1 fix round)
Task 17: dispatched (BASE 6b76423, implementer opus — system PiP + macOS mini player; P2/P6 carries; mpv PiP false everywhere → switchPurpose path).
Task 17: implementer agent a137cd9527fbb1f3c.
Task 17: implementer DONE_WITH_CONCERNS (ba6bcf8): full 585, RED/GREEN for the 4 named tests, build-all ×3, licence clean. Scratch caches had been pruned by /private/tmp cleanup → rebuilt.
- System PiP not startable on the iPhone simulator (isPictureInPictureSupported false) → author device check (start, restore, auto-PiP on Home, tvOS PiP). mpv→AVPlayer relaunch at same position proven on sim + tests.
- Ruling R-T17-1: auto-PiP on background only when AVPlayer is already the engine (a suspended app cannot relaunch from mpv); keep D4 "mpv by default" — spec's engine rule wins; changing the default for PiP is a product call for the author — cost if wrong: Home from an mpv playback doesn't enter PiP (author to decide; noted for T21 / handoff).
- After PiP the title stays on AVPlayer (no second interruption); macOS system PiP from mini overlay on mpv leaves the mini window black while the system panel has the picture; shell min size released while the player is open; PlayerModel.swift 704→785 lines; T16 LandscapeLock geometry handler off-main crash fixed in this commit.
→ review (opus).
Task 17 review: spec ❌ (mini window restore with two screens), quality Needs fixes — 3 Important (I1 displaced window keeps its PiP controller bound to the shared session (D8); I2 second start while one is in flight relaunches twice → stale toast, timeout fires on cancel; I3 restore recentres on the mini window's current screen instead of the saved place), 8 Minor.
- Ruling R-T17-2 (Extra: PiP button hidden when the device has no PiP at all): accepted — D15 covers a file the device can't PiP, not a device without PiP (simulator, old hardware); a disabled button there would promise nothing reachable — cost if wrong: one hidden button on unsupported devices.
- Folded minors: M1 Shell `.clipped()` only while the player is open; M2 AVKit `.failed` after start → toast via the model; M3 distinct wording when the relaunch ended on mpv / fell back; M4 leave() during fullscreen exit comment vs behaviour; M7 comment on the nil check (isSupported is the real gate).
Task 17: minor (deferred): pictureInPictureRoute re-runs DecisionEngine.decide on each read (bar reads 2-3× per body) — cache by decision + engine identity.
Task 17: minor (deferred): readyWithin uses real Task.sleep (timeout path untestable); no tests for next episode under system PiP, leave/close during PiP, start failure.
Task 17: minor (deferred): PlayerModel.swift 785 lines — move the PiP section to an extension file.
Task 17: fix round 1 → resume implementer a137cd9527fbb1f3c (FIX_BASE ba6bcf8).
Task 17: fix round 1 implemented (06cff18): full 586, RED/GREEN for fix tests, build-all ×3, licence clean. → scoped re-review (sonnet).
Task 17: fix round 1/5 (8 addressed, 0 open — displaced player closes PiP + ownership gate, single start + cancel-safe timeout, restore to saved screen, clip only with player, late .failed toast, accurate wording, re-enter fullscreen after mid-exit leave, nil-check comment; commits ba6bcf8..06cff18).
Task 17: minor (deferred): Shell clipShape with ±100000 inset always applied as a mask layer (small rendering cost).
Task 17: complete (commits 6b76423..06cff18, review clean after 1 fix round)
Task 18: dispatched (BASE 06cff18, implementer opus — AirPlay coordinator + route picker; T5 deferred AirPlay minors folded).
Task 18: implementer agent ac756c7011305da10.
Task 18: implementer stopped by the 5-hour usage limit after RED; resumed via SendMessage after reset.
Task 18: implementer DONE_WITH_CONCERNS (f239bc2): full 594, RED/GREEN for 4 named + 4 extra, build-all ×3, licence clean, L() guard green; iPhone sim captures show picker + simulated overlay.
- Ruling R-T18-1: overlay says the desktop's "Casting to %@" (macOS: "Casting to an AirPlay device", no public receiver name) instead of the brief's "Playing on <device>" — desktop labels win (global constraint) — cost if wrong: one string.
- Judgment calls for review: macOS shared AirPlayHost.player for every system-player engine (route survives relaunch); HomePod/audio-only route returns local after 8 s (chosen number); new public session API (PurposeSwitch, switchPurpose(_:resumingFor:), play(…, resumingFor:), purpose); PlayerModel.swift 824 lines.
- Author device checks: real AirPlay handoff iPhone/iPad; macOS picker while mpv plays reaching isExternalPlaybackActive on the empty host player; HomePod.
Task 18: minor (deferred, from implementer): Playback Info on AirPlay still names this device's screen/speakers (needs a `receiverDetermined` plan case).
→ review (opus).
Task 18 review: spec ❌ (receiver failure leaves "Playback stopped" over the resumed title; macOS route detection), quality Needs fixes — 1 Critical (PlayerModel latches the AirPlay endFileError, never cleared), 2 Important (I1 macOS route read from the shared player the relaunch empties → bounces back to local, mpv trigger likely never fires — partly plan-mandated; I2 ownership gate open during coordinator init, D8), 10 Minor.
- Ruling R-T18-2 (I1, plan-mandated part): keep `isExternalPlaybackActive` on the host player as the macOS signal (plan), but route loss is ignored while a relaunch is in flight and until the new item is ready (item replacement on the shared player ≠ route leaving). Whether an item-less host player reports active while mpv plays is an author device check (T21); if it does not, the follow-up is a speculative native relaunch when the picker presents — not built now — cost if wrong: macOS AirPlay from mpv titles doesn't trigger until that follow-up.
- Ruling R-T18-3 (8 s audio-only confirmation, beyond desktop): keep it — the desktop has no AirPlay, and without it a HomePod choice would leave the title on AVPlayer with the picture nowhere; the 8 s is a controller-accepted value, documented in parity as adapted — cost if wrong: one constant.
- Folded minors: shared macOS player resets isMuted/defaultRate per engine; coordinator returns to the model's local purpose (keeps PiP); start fallback only for Unplayable/decision errors; dead state removed (`again`, `isSwitching`, unused `purpose` if unused); session purpose API moved to PlayerSession+Purpose.swift (no duplicated switchPurpose); route name logged .private; leaving AirPlay while paused resumes paused.
Task 18: minor (deferred): PlayerModel.swift 824 lines — split PiP/AirPlay wiring into extensions.
Task 18: minor (deferred): AirPlayCoordinatorTests `settle()` uses 50 Task.yield()s — prefer an explicit hook.
Task 18: minor (deferred): untested — PlayerModel.run while already routed, preroll left alone, start-failure toast via PlayerModel (the Critical's test covers part).
Task 18: fix round 1 → resume implementer ac756c7011305da10 (FIX_BASE f239bc2).
Task 18: fix round 1 implemented (51a5141): full 599, 13 RED→GREEN ×3, build-all ×3, licence clean. Note: paused state now preserved across every relaunch (quality, subtitle, mpv fallback), wider than AirPlay. → scoped re-review (sonnet).
Task 18: fix round 1/5 (11 addressed, 0 open — AirPlay failure never shows Playback stopped, macOS route grace while loading, owner-only coordinator (no follow in init), shared player reset, local purpose keeps PiP, fallback only on decision errors, dead state, PlayerSession+Purpose, private route name, paused resume, 8 s documented; commits f239bc2..51a5141).
- Ruling R-T18-4: paused-restart now applies to every relaunch, but the desktop always starts a title playing on reload (session.rs:481-485, player_reload) → limit `startPaused` to purpose switches (AirPlay / PiP, which the desktop doesn't have); quality/subtitle reloads and the mpv fallback play, as on the desktop — desktop wins — cost if wrong: one condition. Carried into the T19 dispatch (T19 touches live settings application / reloads).
Task 18: minor (deferred): no test for a route that stays nil after the relaunch finishes (should leave AirPlay on the first playing state).
Task 18: complete (commits 06cff18..51a5141, review clean after 1 fix round)
Task 19: dispatched (BASE 51a5141, implementer opus — playback/audio/video/subtitle settings, licences, fonts; carries R-T1-1, R-T15-1, R-T18-4, P7, T11 bitrate label).
Task 19: implementer agent ac27d94eeffbfcd8e.
Task 19: implementer DONE_WITH_CONCERNS (ba997d9 R-T18-4, 8999739 settings): full 616, RED/GREEN for 4 named + R-T18-4 + 3 extras, build-all ×3, licence clean, captures mac/iPhone/TV in $SCRATCH/task19.
- Concerns: iOS/tvOS passthrough rows inert (note says so); licence texts from Homebrew copies, FTL/libdovi/uavs3d listed by URL; MPVInfo spins a throwaway mpv core for mpv-version (sandbox untested); applySettings updates Current.requestedSettings; AppModel applies on every settings change (PlayerModel's calls removed); Playback buffer row silent about AVPlayer.
→ review (opus).
Task 19 review: spec ✅, quality Approved, 0 Critical/Important, 12 Minor (all deferred to the final review's fix wave):
Task 19: minor (deferred): PlayerSession.swift:315 `current?.requestedSettings = settings` untested (switchPurpose after a decision-affecting change).
Task 19: minor (deferred) → final review should fix (fail-closed rule): AppModel applyNetwork revert path skips session.applySettings → refused change's bufferMib can stay in mpv.
Task 19: minor (deferred): MPVInfo may start duplicate/repeated throwaway cores (no in-flight Task, nil never cached); kitVersion string duplicates the Package.swift pin.
Task 19: minor (deferred): SubtitleFonts.installedFamilies recomputed every body pass (desktop memoises); fonts registered at launch on main (register on first preview).
Task 19: minor (deferred): Audio/Video rows keep their own capability report copy → stale after "Check displays and audio again".
Task 19: minor (deferred): DRY — `percent` ×2, Binding.double vs NetworkRows.whole, Binding.double in PlaybackRows.swift.
Task 19: minor (deferred): uavs3d licence lacks SPDX id (fill before release); Homebrew licence texts vs MPVKit versions — author/release check.
Task 19: minor (deferred) → author's call: iOS/tvOS passthrough rows inert (hide switches, keep note?); Playback buffer row could hint "Not used by the system player."; SubtitlePreview line spacing approximate vs line-height 1.15.
Task 19: complete (commits 51a5141..8999739, review clean)
- Ruling R-T20-1 (Step 3 live capture): same as R-T16-1 — no Seoflix playback from the app (credentials would have to be typed into the app; real Start/Progress/Stop reports would change the server's resume state). Use the DEBUG demo with a synthetic in-progress movie; the live Resume check moves to T21 — cost: real-server resume point unverified until T21.
Task 20: dispatched (BASE 8999739, implementer sonnet→opus? chosen opus — multi-file UI wiring with D11, P4, R-T13-1).
Task 20: implementer agent a2aeb680219de1b76 (opus).
Task 20: implementer DONE_WITH_CONCERNS (4be8445): full 613 (--skip LiveTests), RED/GREEN 4 named + 2, build-all ×3, licence clean; demo captures iPhone: detail "Resume · 6 min left" + Start Over, player at 4:00, back → "Resume · 5 min left".
- Judgment calls: detail reloads after its own flag toggles (homeGeneration); item menu always offers Resume + Start over for a started title regardless of D11 (D11 = page/carousel buttons); "Always start over" carousel shows Play from 0.
→ review (sonnet).
Task 20 review: spec ✅, quality Approved, 0 Critical/Important, 5 Minor. Judgment calls 1-3 accepted (reload after own toggles; item menu always Resume + Start over; carousel Play from 0 under Always start over). 613 = 616 + 6 − 9 skipped live tests.
Task 20: minor (deferred): `Reload` task id test only checks inequality; Featured wiring untested; press helper builds PlayerModel by hand.
Task 20: minor (deferred) → author follow-up: no Play for a series/season (next-up episode from the series page) — out of brief.
Task 20: complete (commits 8999739..4be8445, review clean)
- Ruling R-T21-1: Step 3's ad hoc-signed sandbox re-run is NOT done autonomously — D19 authorised ad hoc signing for Task 1 Step 6 only; signing is a security-sensitive action → ask the author at the end of chantier 2 — cost: sandbox regression unverified until the author answers.
- Ruling R-T21-2: Step 4's in-app Seoflix playback (MKV+PGS/ASS, episode Up Next/Skip, quality change, server resume moved) is NOT done from the app — credentials would have to be typed into the app and real reports would move resume points (R-T16-1/R-T20-1). The live suites (JellyfinLiveTests, one FLICK_LIVE_WRITE=1 run that restores the resume point, D18) DO run, once, stop on login failure. In-app live checks go on the author's list — cost: live in-app playback unverified until the author tries it.
Task 21: dispatched (BASE 4be8445, implementer sonnet — end-of-chantier verification + parity ledger).
Task 21: implementer agent a91495d983f38bf1f (sonnet).
Task 21: implementer DONE_WITH_CONCERNS (325a893): all package tests pass incl. live Jellyfin (one FLICK_LIVE_WRITE round trip, 0 credential matches in logs, 2 logins = 1 per run), build-all ×3 0 warnings, no GPL/smbclient, 0 JIT entitlements; demo captures iPhone 17 / macOS (SDR only; HDR clip ended before snapshot) / tvOS (HDR bt.2020/pq overlay). Brief's Step 5 grep can't match (regex) → awk found 13 todo rows, 12 resolved (7 ported, 5 adapted).
- Gap: PlayerView.tsx hardware media keys + lock-screen / Control Center (no MPRemoteCommandCenter / MPNowPlayingInfoCenter; PlayerKey.seek(ms:) has no emitter) — left todo.
→ review (sonnet) of 4be8445..325a893.
- Ruling R-T21-3: the media keys / lock screen / Control Center gap is real chantier-2 work (parity row chantier 2, desktop input.ts MediaPlayPause / ±10 s) and the App Store player needs Now Playing for background playback → add Task 21a (brief task-21a-brief.md, written by the controller) before the final review — cost if wrong: one small task.
- Ruling R-T21-4: the brief's Step 5 grep can't match `todo` rows (regex) — the awk check on the status column stands in; the final review re-checks the column.
Task 21a: dispatched (BASE 325a893, implementer opus). Task 21 review (sonnet) runs in parallel on the fixed range 4be8445..325a893 (docs only, read-only).
Task 21 review: spec ✅, quality Approved, 0 Critical/Important, 2 Minor (path backticks inconsistent; HDR10 row cites a test directory).
Task 21: complete (commits 4be8445..325a893, review clean)
Task 21a: implementer DONE (da33d57): 6 NowPlayingTests ×8 green, full 619, build-all ×3, licence clean. PlayerKey.seek removed (dead). Concerns: tvOS Play/Pause may double-toggle (onPlayPauseCommand + MPRemoteCommand); Mac F9 = next episode (adapted); real Now Playing used in tests without a fake; 2 s republish tolerance chosen. → review (sonnet).
Task 21a review: spec ✅ (⚠️ device), quality Needs fixes — 2 Important (I1 tvOS Siri Remote Play/Pause may reach both onPlayPauseCommand and togglePlayPauseCommand → double toggle, unguarded; I2 Mac F7/F9 = previous/next track: do nothing for a movie/last episode (may go to Music), ledger overstates ±10 s), 7 Minor.
- Ruling R-T21a-1 (I1): keep both paths (remote press in-app; Control Center/other remotes via the command center) and ignore a togglePlayPause/play/pause command arriving within 300 ms of an in-app PlayerKey.playPause — cost if wrong: a deliberate second press within 300 ms is ignored.
- Ruling R-T21a-2 (I2): next/previous track play the adjacent episode when there is one, otherwise fall back to ±10 s (desktop's MediaFastForward/Rewind step) so the keys always act on the player; ledger row says exactly that (adapted) — cost if wrong: F7/F9 semantics on movies.
- Folded minors: M1 PlayerModel uses no real system Now Playing unless the app supplies one (tests never hijack the dev machine's media keys); M3 enabled commands follow the phase (no skip/scrub while loading).
Task 21a: minor (deferred): SystemNowPlaying adapter (request mapping) untested; ledger lists unchanged PlayerScreen.swift; NowPlaying dealloc without close() leaves the handler until next claim (not reachable today); 2 s tolerance accepted.
Task 21a: fix round 1 → resume implementer ab98c6f2d4d9ea240 (FIX_BASE da33d57).
Task 21a: fix round 1 implemented (f313278): 36 focused ×6, full 623, build-all ×3, licence clean; dedupe applied both orders. → scoped re-review (sonnet).
Task 21a: fix round 1/5 (4 addressed, 0 open — 300 ms same-press dedupe both orders, track keys adjacent episode else ±10 s, opt-in real center, commands by phase; commits da33d57..f313278).
Task 21a: complete (commits 325a893..f313278, review clean after 1 fix round)
All tasks complete. Final whole-branch review: 7d2d92a..f313278 (38 commits) → opus.
Final review (opus): With fixes — 0 Critical, 3 Important (I1 D8 ownership keyed by item: same title in two windows → both own the session; I2 R-T13-1 stale overrides never cleared + commit before Stop answered; I3 mpv tls-verify off by default while sending auth headers), 6 Minor. Triage: MUST-FIX T19 network revert skips session.applySettings; MUST-FIX R-T13-1 (= I2); CARRY the rest (MPVResizeSync watchdog, flaky-yield tests, licence SPDX → release gate, PiP route caching).
- Ruling R-F-1 (I3): verify TLS in mpv (`tls-verify=yes`) unless `network.allowInvalidCertificates`; give it a CA source where the TLS backend can't read system anchors (bundled Mozilla CA file, MPL-2.0, only if needed and verified); if verified HTTPS can't be made to work on a platform in this build, keep it off there and record it as an explicit adapted limitation in parity + author check — never break valid HTTPS playback — cost if wrong: token exposure on unverified HTTPS (status quo, desktop parity) on that platform.
- Ruling R-F-2 (Minor 1, 2): mpv re-sending auth headers on a cross-origin redirect and mpv ignoring network.proxy / timeoutSecs are recorded as adapted (desktop parity) in parity.md; `network-timeout` from timeoutSecs and `http-proxy` for http:// proxies applied if trivial — cost if wrong: documented deviation.
- Folded into the fix wave: Minor 3 (Stop report on app quit / termination), Minor 4 (mpv engine created in background starts with vid=no), Minor 5 (NowPlaying main.sync → assumeIsolated + precondition or documented invariant), Minor 6 (cache pictureInPictureRoute).
Final fix wave: dispatched (FIX_BASE f313278, one fixer, opus).
Final fix wave implemented (59b59a9, d6a8944): full 637 (FLICK_MPV_TESTS=1, 1 skipped keychain), build-all ×3, licence clean. I3: GnuTLS 3.8.11 — macOS system trust, iOS/tvOS bundled Mozilla cacert.pem (MPL-2.0) via tls-ca-file; valid HTTPS plays / bad certs refused on all three (real mpv). I2 deviates: playback override yields to server data with lastPlayed >= playback start (not dropped on report). network-timeout not applied (would cut slow transcodes); http-proxy applied for http:// proxies. Private CAs via profile on iOS/tvOS need "Allow invalid certificates" (adapted). Stray DerivedData ~/Library/Developer/Xcode/DerivedData/FlickKit-alugg… (2 GB) created by xcodebuild -list — left for the author.
→ scoped re-review (opus).
Final fix wave re-review (opus): all findings addressed (I1, I2 deviation accepted, I3, T19, Minor 1-5), no new Critical/Important. Residual Minors parked:
Final: parked — I2 rule `lastPlayed >= since` lets a copy read between this playback's Start and its Stop answer count as fresh (Home flashes pre-Stop state until the second read; a long-lived screen loaded mid-playback can keep it) — Ruling: real, deferred to chantier 3 (stamp reads after `reported`); no data loss, the next re-read corrects it.
Final: parked — parity row for the session cycle doesn't state the I2 rule's limits (lastPlayed missing/nulled e.g. Jellyfin mark-unplayed elsewhere, clock skew, Plex whole-second stamp) — Ruling: add with the chantier 3 fix above.
Final: parked — SettingsTests.swift:268-281 doc comment misplaced; reportWaiters keeps a cancelled waiter until next wake — Ruling: cosmetic / tiny, carry.
Final: author check before release — mpv HTTPS on macOS inside the signed sandboxed app (GnuTLS system store); if refused, all mpv HTTPS on macOS breaks.
Finish: HANDOFF updated (9f0dda7); workspace kept until the author merges (HANDOFF points at the ledger) — Ruling R-F-3: keep the SDD workspace past the final review, because the handoff and the author's checklist reference it and the merge waits on the author — cost if wrong: a few hundred KB of ignored files.

## After the merge (2026-11-20)
Author: "garde mpv par défaut" (R-T17-1 confirmed); "merge toutes les branches sur main" → chantier-2-lecteur fast-forwarded into main at 9f0dda7, branch deleted. Author: Xcode Run "build failed" → cause: no signing identity on this Mac (0 identities, Automatic signing, team G7UL7XV2ZF); unsigned device builds (iOS, tvOS) succeed. Added scripts/run.sh (unsigned build + launch on Mac / simulators; Xcode 27 window app = DeviceHub) on branch chantier-2-suite (096384a). Signing doc for the author and their friend: https://claude.ai/artifact/WG34NpqY79TQfCXmZp8YZR. Author: stop before chantier 3.
- Ruling R-T21b-1: Apple TV + AV receiver = multichannel LPCM (no bitstream API on tvOS; mpv ao_audiounit sets preferred channels itself); add Task 21b (brief task-21b-brief.md): declare multichannel content, PCM channels = min(source, route) on iOS/tvOS so the receiver can upmix stereo, iOS hides the inert passthrough group, tvOS shows a receiver note — cost if wrong: one small task; device check on a real receiver.
Task 21b: dispatched (BASE 096384a, branch chantier-2-suite, implementer sonnet).
Task 21b: implementer DONE_WITH_CONCERNS (f2fc307): full suite green (MPV, skip Live), build-all ×3, licence clean. Concerns: xcstrings edited by JSON round-trip; real receiver unverified (author check); report uncommitted (.superpowers is ignored — fine). → review (sonnet).
Task 21b review (sonnet): spec ✅ (⚠️ device), quality Approved, 0 Critical/Important, 3 Minor (empty note VStack gap on tvOS; AudioRows doc comment reflow; ReceiverNote.status single case).
Task 21b: minor (deferred): the three Minors above.
Task 21b: complete (commits 096384a..f2fc307, review clean)
Merged: chantier-2-suite fast-forwarded into main at f2fc307 (author: merge all branches); full suite on main green. Stop before chantier 3 (author).
