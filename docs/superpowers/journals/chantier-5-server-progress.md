# SDD ledger — plan: docs/superpowers/plans/2026-11-28-chantier-5-server.md

Spec: docs/superpowers/specs/2026-11-14-flick-swift-design.md (§4.4, §5, §7 chantier 5, §10). Branch chantier-5-server from chantier-4-frame da32621+journal a7a21d5; plan commit c8a0df9 (unsigned). Author 2026-11-28: autonomous, chain to the end while asleep; GPG fallback: unsigned commits on chantier branches, listed for re-signing. PC: nothing compiles. Plan drafted by a subagent, self-reviewed by controller (structure, D-C5-1..13, 136-row mapping table present).
Unsigned commits so far on chantier branches: da32621, a7a21d5, c8a0df9 (+ any later marked N in `git log --format='%h %G? %s'`).

## Pre-flight scan
| Pair / task | Produces → consumes | Finding |
|---|---|---|
| T1 → T5, T6 | Invitation, SigningKey, Token, ServerLink | consistent (names in T5 Consumes) |
| T2, T3, T4 → T6 | SyncProtocol/ServerMessage/ClientMessage, SyncEngine/ClockSync, RoomState/REST/ws_path | consistent ("tâches 2 à 4") |
| T4 → T5 | HTTPClient.exchange (FlickNet change in T4) | order fine (T4 before T5) |
| T5, T6 → T7 | FlickServerService, FlickSyncClient → WatchHub | consistent |
| T8 → T9 → T10 → T11 | FlickDD model/API → DownloadManager → transport/conditions → DownloadsService/LocalLibrary | sequential, consistent |
| T7, T11, T12, T13 → T14..T16 | services → screens | consistent |
| T17 | ledger/handoff/App Store prep | last |
| each task | tests named with desktop assertions | spot-checked T1, T2: consistent |
- Ruling R-C5-0: implementers read the briefs of the tasks they consume (task-N-brief.md in this workspace) for exact names; the controller adds the actual names produced (from reports) to each dispatch — why: a brief alone can't see earlier tasks' real code — cost if wrong: renames at the Mac build.
- Ruling R-C5-1: models: opus for service/protocol tasks (T1–T11, T7), sonnet for screen tasks (T12–T16) unless a task proves hard; reviewers sonnet, final review opus.
- UNSIGNED: 14ca3e2
- Task 1: implementer DONE (committed 14ca3e2, unsigned). Concerns: tuple/optional patterns, #expect(throws:) syntax, IPv4Address short forms, base64 trailing bits, try! JSONEncoder. → review (sonnet).
- Task 1 review (sonnet): spec ✅, 1 Important (strict IPv4 shape before IPv4Address) + minor base64 canonical → fix round 1 (resume). Minor (deferred): unused ManualClock copy; baseURL fallback unreachable.
- UNSIGNED: cebebaa (amended c95037b)
- Task 1: fix round 1/5 (2 addressed — strict IPv4 shape, canonical base64url; tests extended). Controller read the fix diff in full: ADDRESSED.
- Task 1: complete (commits c8a0df9..HEAD, review clean)
- Task 2: dispatched (opus)
- UNSIGNED: baf88ee
- Task 2: implementer DONE_WITH_CONCERNS (BASE cebebaa). Concerns: generic local func with typed throws, case `protocol`, optional chain assignment; explicit null → default (serde refuses); snapshot/participant/room/chat decode-only. → review (sonnet).
- Task 2 review (sonnet): spec ✅, Approved, 0 Critical/Important.
- Task 2: minor (deferred): explicit JSON null → default (serde drops the frame; connection kept either way) undocumented; UserMessage texts not pinned by test; no selectMedia key-name encoding test; DecodingError interpolated in .protocol debug string (no secrets).
- Task 2: complete (commits cebebaa..baf88ee, review clean)
- Task 3: dispatched (opus)
- UNSIGNED: c330129
- Task 3: implementer DONE_WITH_CONCERNS (BASE baf88ee). 22 sync.rs tests ported with plain ms now; clock.rs Clock trait not ported. Concerns: switch expressions, labelled tuple array, optional == enum comparisons. → review (sonnet).
- Task 3 review (sonnet): spec ✅, Approved, 0 Critical/Important.
- Task 3: minor (deferred): feedback tests could cover remoteSync seek/play/rate; applySnapshot/applyCorrection lack @discardableResult (builds must be warning-free: T6/T7 callers must use or discard explicitly).
- Task 3: complete (commits baf88ee..c330129, review clean)
- Task 4: dispatched (opus)
- UNSIGNED: 1c59ba9
- Task 4: implementer DONE_WITH_CONCERNS (BASE c330129). No FlickNet redirect change needed (policy already strips cross-origin auth; test added). jitter() not ported (T6 passes random). Concerns: Duration/Duration, tuple switch with range, typed-throws tests; health() 5 s = idle timeout not total cap; wsURL double-encodes %xx. → review (sonnet).
- Task 4 review (sonnet): ❌ 1 Important (bare do/catch uses error.code: needs do throws(URLError)); ws_path safe, exchange fine, back-off matches. → fix round 1 (resume) + sweep T1-T4 for the same pattern. Minor (deferred): health() 5 s idle not total cap.
- UNSIGNED: eccf7f5
- Task 4: fix round 1/5 (addressed — do throws(URLError) in SyncREST.send; exchange is throws(URLError), checked; fragment nil; test comment). Controller read the fix diff: ADDRESSED.
- Task 4: complete (commits c330129..eccf7f5, review clean)
- Task 5: dispatched (opus)
- UNSIGNED: 9a9df1c
- Task 5: implementer DONE_WITH_CONCERNS (BASE eccf7f5). 14 tests. Deviations: 8 s idle timeout; Keychain save failure → saved:false (not throw); identity skips every blank name; token() works with WT off (downloads need it); Date header standard format only (shortcut comment). → review (sonnet).
- Task 5 review (sonnet): spec ✅, 1 Important (Keychain save failure silent: saved:false w/o reason) → fix round 1 (resume, add saveFailure + test).
- Task 5: minor (deferred): identity skips every blank name (accepted); token() ignores `enabled` — T6/T7 WT client must check `enabled` itself; describeTransport: ATS/notConnected codes fall to generic sentence; 8 s idle timeout.
- T14 carry: Connection UI shows `saveFailure` when the store refuses the link.
- UNSIGNED: 196e3d7
- Task 5: fix round 1/5 (addressed — InvitationAdded.saveFailure: FlickError?, test with a refusing backend; also missing `import FlickCore` fixed). Controller swept FlickServer sources/tests for missing module imports: none left. Re-review: controller read the 2-file fix (diff via review package) — ADDRESSED.
- Task 5: complete (commits eccf7f5..HEAD, review clean)
- Task 6: dispatched (opus)
- UNSIGNED: 9142ba1
- Task 6: implementer DONE_WITH_CONCERNS (BASE 196e3d7). 15 tests (4 session.rs + 9 edge cases + 2). Concerns: enabled only via token closure (T7 must throw .notConfigured when WT off); close codes may read as 1006 if receive fails first (MAC CHECK device); WebSocket on URLSession.shared (no proxy/cert policy, desktop same); stale room_state restores playback; inRoom true during 2 s goodbye; compile: next(isolation:) inout iterator, @Observable with private nested class type, URLSessionWebSocketTask Sendable. ConnectionState now String Codable. → review (sonnet).
- T7 carry: token closure throws .notConfigured when Watch Together is disabled.
- Task 6 review (opus): ❌ reconnect state not set on drop (#10) and reconnect tests don't advance the 500 ms back-off (3 fail, 2 vacuous; eventually never fails); close code 1006 race (seat ping-pong risk). Minors: ensureIdle race, retain-cycle comment, 4003 closedReason test. → fix round 1 (resume, all).
- UNSIGNED: d49e57e
- UNSIGNED: 2ef874e
- Task 6: fix round 1/5 (5 addressed, 1 new Important: wrong token count in reconnect test; commits 9142ba1..d49e57e). Re-review (sonnet).
- Task 6: fix round 2/5 (1 addressed — tokens.count == 2 after first back-off; controller read the 2-line diff). 
- Task 6: minor (deferred): duplicate #expect after eventually; receive() waits up to 1 s on every failed receive.
- Task 6: complete (commits 196e3d7..HEAD, review clean)
- Task 7: dispatched (opus)
- UNSIGNED: b3d801c
- Task 7: implementer DONE_WITH_CONCERNS (BASE 2ef874e). Fake socket/server moved to FlickTestSupport (now depends on FlickServer). Deviations: guest pending load answered at routePlay; WatchHub public (AppModel init makeWatch); room notices via WatchHub.onEvent — T15 must set it; no prerolls in a room. AppModel↔WatchHub retain cycle. → review (opus).
- T15 carry: set WatchHub.onEvent (WatchEvents) so room notices reach the screen.
- Task 7 review (opus): ❌ NowPlaying play/pause bypasses intercept (rooms drift); MediaResolver non-isolated async with MainActor closure (likely compile error). Minors: failed joiner play reported loaded + stuck reopen; retain cycle (tests leak AppModels). → fix round 1 (resume, incl. minors 3-4).
- T16 carry: add `!app.watch.inRoom` to Up Next autoplay/countdown (PlayerModel ~309 and ~893), tests noAutoplayInARoom / aGuestCannotPickTheNextEpisode.
- UNSIGNED: 6bb1332
- Task 7: fix round 1/5 (3 addressed, 1 open — unowned app crash path after await; commits b3d801c..6bb1332). → fix round 2 (weak app). Minor (deferred): takeGate stale starting untested; system command answers .success when room refuses.
- UNSIGNED: 92ffe31
- Task 7: fix round 2/5 (addressed — weak app everywhere; controller checked every remaining `app.` use is under `guard let app`; FlickError message in roomPlayDone).
- Task 7: complete (commits 2ef874e..HEAD, review clean)
- Task 8: dispatched (opus)
- UNSIGNED: 31bd960
- Task 8: implementer DONE_WITH_CONCERNS (BASE 92ffe31). 14 tests. Concerns: compile spots; segmentRequest URL carries ?token= → T9/T10 must Redact before logging; no segment timeout (T10 session config: 20 s stall, 3600 s cap); Downloads/ not yet #if !os(tvOS) (T10); DownloadItem.init sets tempName; DownloadFailure Equatable + desktop text, Key case dropped.
- T9/T10 carry: Redact.tokens on any logged segment URL; tvOS guard on Downloads/ (T10); 20 s stall + 3600 s cap in session config (T10).
- Task 8 review (sonnet): spec ✅, Approved, 0 Critical/Important.
- Task 8: minor (deferred): resolve doesn't reject %2e/%2f/backslash (same as desktop); URLQueryItem leaves `+` unencoded in ?token=.
- T9/T10 carry: join tempName/finalName from downloads.json via lastPathComponent/sanitize (tampered file can't escape); clamp offset to the .part size before truncate (truncate extends with zeros); manager-level status mapping §3.5/§5 (400 empty → failed, first-create 404 → "FlickDD not available on this server", 403 → hide downloads, 416, 429 variants, 5xx).
- Task 8: complete (commits 92ffe31..31bd960, review clean)
- Task 9: dispatched (opus)
- UNSIGNED: f7f20b8
- Task 9: implementer DONE_WITH_CONCERNS (BASE 31bd960). 21 tests (7/9 download.rs; 2 relay tests dropped per D-C5-5). Desktop's first-create-404 sentence kept (desktop wins over ledger wording). 403 → item failed; hiding downloads per account → T11. Tests poll real time up to 10 s. Record saved ≤1/s. → review (sonnet).
- T11 carry: 403 FORBIDDEN hides downloads for that account.
- Task 9 review (opus): ❌ record not saved at every segment end (only if ≥1 s since last save). Minors: empty 206 spin, rename-crash window, on-actor fsync, test name overclaims, disk message logged public. → fix round 1 (resume).
- T10 carry: sanitize DownloadItem.id (or require 32 hex) before using it in `.segments/<id>-<offset>` paths; optionally check the final name on resume (rename→done crash window).
- UNSIGNED: 48144b9
- Task 9: fix round 1/5 (addressed — persist at every segment end + test; empty 206 → cutShort; .disk logged private; test split; shortcut comments). Controller read the production diff in full: ADDRESSED.
- Task 9: complete (commits 31bd960..HEAD, review clean)
- Task 10: dispatched (opus)
- UNSIGNED: 48aef87
- Task 10: implementer DONE_WITH_CONCERNS (BASE 48144b9). 14 tests. URLSessionTransport (background iOS, default macOS, 20 s/3600 s, reattach, keep finished segments), DownloadConditions/ConditionMonitor, hold/connectivityRestored/setAppActive/segmentEnd, relaunch recovery incl. rename window; Settings.downloads.cellular; Paths.downloads; tvOS guard. Deviation: background-session completion handler stored in FlickAppDelegate; .backgroundTask wiring → T11. Concerns: cellular toggle applies next launch; background-only launch has no manager (results wait for next launch); leftover task keeps old grant (server expires it).
- T11 carry: create the transport with URLSessionTransport.shared(directory:cellular:); ConditionMonitor gets the same cellular value; .backgroundTask / background events wiring if the brief says so.
- Task 10 review (opus): spec ✅ (justified deviation), 1 Important (system-cancelled background task / non-HTTP response leaves fetch hanging). Minors: answered cleared before next task exists; orphaned pending results leak; fails not reset on hold(nil); rename check first name only (kept). → fix round 1 (resume).
- UNSIGNED: 4a83085
- Task 10: fix round 1/5 (4 addressed, 0 open; commits 48aef87..4a83085). Re-review (sonnet) clean. Minor (deferred): `answered` kept after a served pending result can delay ending a background wake up to 25 s; hold(nil) fails reset untested.
- Task 10: complete (commits 48144b9..4a83085, review clean)
- Task 11: dispatched (opus)
- UNSIGNED: af6df27
- Task 11: implementer DONE_WITH_CONCERNS (BASE 4a83085). 13 tests (parse_key dropped, D-C5-5). Concerns: brief signature changes (computed configured/forbidden, async pause/resume/remove/clear); downloads only built in launch() (no AppModel wiring test); AppModel.downloads/offline not observation-tracked; offline flip reloads Libraries/Home only. → review (opus).
- Task 11 review (opus): spec ✅; 1 Important (timer-found offline flip reloads libraries in a cancelled task → empty Libraries). Minors: list() snapshot overwrites events; dropFirst+bufferingNewest drops a change; forbidden not rebuilt after relaunch; active read early (accepted); open grid/search not reloaded on flip (T16 note); offline Favorites lists every download (desktop same). → fix round 1 (resume, incl. 2-4).
- UNSIGNED: bef0e9c
- Task 11: fix round 1/5 (4 addressed — reload in its own task + test; list snapshot merge; no dropFirst; forbidden rebuilt at launch, cleared by a done download). Controller read the OfflineWatcher diff: ADDRESSED. Minors 2/4 untested (start() builds real monitor).
- Task 11: complete (commits 4a83085..HEAD, review clean)
- Task 12: dispatched (sonnet — screens)
- UNSIGNED: 2c7b6bb
- Task 12: implementer DONE_WITH_CONCERNS (BASE bef0e9c). 15 tests. 401/403 → forbidden via adminCall helper; iPhone "Server Management" link at top of Advanced for now (T13 must move it next to Diagnostics); "Clean" 4 s arming not in Admin (find its owner: likely Downloads/Diagnostics — T13/T14); no demo mode; single-column grid. → review (sonnet).
- T13/T14 carry: move "Server Management" next to Diagnostics (iPhone); implement "Clean" armed 4 s where the desktop has it.
- Task 12 review (sonnet): spec ✅, Approved. "Clean armed 4 s" is not in Admin.tsx (correct).
- Task 12: minor (deferred): single-column panels vs desktop 2-column auto-fit; ManagementRows #if os(iOS) also shows on iPad; re-read continues after leaving; throwaway AdminModel per body eval.
- Task 12: complete (commits bef0e9c..2c7b6bb, review clean)
- Task 13: dispatched (sonnet)
- UNSIGNED: edc4c4d
- Task 13: implementer DONE_WITH_CONCERNS (BASE 2c7b6bb). Concerns: row order test only checks Log detail choices; Server Management moved into Diagnostics group (iPhone); no trace level in OSLog; OSLogPreferences Enable=Debug only; Info.plist test via #filePath; LogReader skips same-timestamp entries (shortcut); Encodable assumptions on PlaybackDecision/EngineKind/AppliedOption. → review (sonnet).
- Task 13 review (sonnet): spec ✅, Approved.
- Task 13: minor (deferred): json not cleared on tab change (brief flash); log poll runs on every tab; advancedEndsWithDiagnostics doesn't check order; flickserver/flickdd/downloads logs only under "All".
- Task 13: complete (commits 2c7b6bb..edc4c4d, review clean)
- Task 14: dispatched (sonnet). Carries: Connection UI shows InvitationAdded.saveFailure; "Delete all downloads" armed 4 s (Downloads.tsx:76-96).
- UNSIGNED: 102f726
- Task 14: implementer DONE_WITH_CONCERNS (BASE edc4c4d). 12 tests (6 format.test.ts ports). Non-desktop texts: Passed/Failed/Skipped (VoiceOver), cellular hint, 'Downloaded on this device' (adapted); forbidden notice extra; flickserver:// draft in Router (memory). 64 catalog entries (JSON validated). → review (sonnet).
- Task 14 review (sonnet): spec ✅, Approved.
- Task 14: minor (deferred): server.clear() swallows Keychain failure (desktop toasts); duplicate not-configured notices (desktop parity); empty non-positional catalog entries; invitation draft held in memory until Connection shows.
- Task 14: complete (commits edc4c4d..102f726, review clean)
- UNSIGNED: 7bbe21c
- Task 15: implementer DONE_WITH_CONCERNS (BASE 102f726). 10 tests. onEvent set in AppModel.listenToWatch (app lifetime). Added WatchHub.statusLoaded. Single toast slot (later wins). WT stays in iPhone tab bar (D-C5-13). -FlickDemoWatch. → review (sonnet).
- Task 15 review (sonnet): behaviour ✅; Important: ported RoomParts tests tautological (no seams). Minors: indentation, monospacedDigit, Create Room autofocus, LazyVGrid→ViewThatFits, explicit if let. → fix round 1 (resume, all). Note: 64/120 limits not in Watch.tsx (not required).
- UNSIGNED: 06466f2
- Task 15: fix round 1/5 (addressed — pure seams chatLine/chatContent/HostControls.visible used by views, real assertions; minors done). Controller spot-checked the new assertions: real. 
- Task 15: complete (commits 102f726..HEAD, review clean)
- Task 16: dispatched (sonnet). Carries: Up Next autoplay/countdown off in a room (PlayerModel ~309/~893; tests noAutoplayInARoom, aGuestCannotPickTheNextEpisode); offline flip: open grid/search reload (T11 note) if in brief.
- UNSIGNED: 7be8860
- Task 16: implementer DONE_WITH_CONCERNS (BASE 06466f2). Tests: 6 ChatBanner ports, noAutoplayInARoom, aGuestCannotPickTheNextEpisode, backClosesTheRoomPanelFirst, 2 detail. Concerns: tvOS chat tab no initial focus; status bar move+opacity vs height collapse; no 'done' highlight on Download; toast stacking unchecked. → review (sonnet).
- Task 16 review (sonnet): logic/keys/room rules ✅; Important: Frame status bars use desktop metrics (264 pt left); tvOS chat tab has no initial focus. Minors: offline banner split in two strings; untested summary/reaction; new done item doesn't reload libraries (desktop same); roomPanel stays .chat when chat off; no done highlight. → fix round 1 (resume).
- UNSIGNED: d47b910
- Task 16: fix round 1/5 (addressed — Frame metrics on the status bar overlay; composer takes remote focus; single offline string; StatusBarsTests). Controller read the diff: ADDRESSED.
- Task 16: complete (commits 06466f2..HEAD, review clean)
- Task 17: dispatched (sonnet): App Store prep, parity ledger, handoff + docs/MAC-CHECKLIST.md (author request).
- UNSIGNED: 2f5452a
- Task 17: complete (docs + Info.plist local-network string; parity chantier 5 todo = 0; privacy manifest unchanged — FileTimestamp C617.1 covers attributesOfItem). Final whole-branch review next (opus).
- Final review pass B (opus, FlickUI): C1 AdminRoute calls actor Catalog.provider synchronously (compile error) → admin closure async; I1 Watch chat stays "open" under the player (banner/unread lost). Minors M1 external pauses (PiP button, headphones unplug, interruption) undone by the room → AUTHOR DECISION + MAC CHECK; M2 Local titles in a room → hide watch buttons for local items; M3 rename private RoomView; M4 iPhone Server Management top-level route; M5 LocalBadge help text on iOS; M6 reload coalescing; M7 offline probing for everyone (desktop parity). Waiting for pass A before the fix wave.
- Final review pass A (opus, FlickServer): 0 Critical; I1 segmentEnd UInt64 overflow on hostile grant (crash loop). Minors: A2 leaked continuation (take overwrites waiter, fetch ignores cancellation); A3 If-Range mismatch downloads the whole file before SOURCE_CHANGED (×3); A4 secrets visible via Mirror/dump; A5 transport/WebSocket skip HTTPClient policy (self-signed LAN fails); A6 ambiguous Identity in test; A7 reload/send dropped during back-off; A8 two concurrent creates.
- Ruling: final fix wave (one fixer, opus) = B-C1, B-I1, A-I1, A2, A4, A6, A7, A8, B-M2 (no Watch Together on Local titles), B-M3 (rename private RoomView), B-M5 (LocalBadge text on iOS). Parked with ruling: B-M1 external pauses undone by the room → AUTHOR DECISION + MAC CHECK (desktop has no such path; fix would map external pause to userPause); A3 → MAC CHECK/doc (needs a background-task-friendly design: compare ETag on 206 instead of If-Range — cost: up to 3 full re-downloads on a changed file); A5 → doc in MAC-CHECKLIST (self-signed LAN servers: downloads/WebSocket fail; fix = session challenge delegate honouring the setting); B-M4, B-M6, B-M7 → can wait (cosmetic/perf/desktop parity).
- Final fix wave: dispatched (BASE 2f5452a)
- UNSIGNED: b8a4821
- Final fix wave re-review (sonnet): all 11 ADDRESSED, no new Critical/Important. Controller verified StubSession.requests exists. Minor (deferred): duplicate task on supersede race; failed replayed send drops remaining deferred; replayed reload uses pre-reconnect media; segmentEnd traps if offset >= size (all callers guard).
- CHANTIER 5 COMPLETE on branch chantier-5-server (a7a21d5..b8a4821 + docs), not merged, nothing compiled. docs/MAC-CHECKLIST.md written (author request).
