# SDD ledger — plan: docs/superpowers/plans/2026-11-20-chantier-3-profils.md

Spec: docs/superpowers/specs/2026-11-14-flick-swift-design.md (§7 chantier 3). Branch chantier-3-profils from main f2fc307; plan commit 5918141. Author: autonomous mode across chantiers (HANDOFF §2), "continue" 2026-11-20; merge all branches to main when everything is done.
SCRATCH=/private/tmp/claude-501/-Users-seoloon-Documents-FlickSwift/f82c6ef0-64ee-46af-bc84-0a30d7428184/scratchpad (warm caches, ruling C2-R3 carried).

## Pre-flight scan
| Pair / task | Produces → consumes | Finding |
|---|---|---|
| T1 / T7 | AppModel overrides (answeredAt) → resetForProfile clears overrides | consistent |
| T2 → T3, T4, T5 | ProfilesConfig, ProfileMode, Profile, ProfileCard | consistent |
| T3 → T5 | PIN, PinGuard, checkPIN, authorizeConfigChangeGuarded | consistent |
| T4 → T5, T6 | Profiles.resolve/card/loadable/lockedOwners/bestMatch, Store.load/saveProfiles | consistent |
| T5 / T6 | same files ProfileService.swift, ServerRegistry.swift | sequential, consistent |
| T5, T6 → T7 | effectiveSettings, updatePrefs, resumeLastProfile, switchTo/SwitchOutcome, setLoadable | T7 start() must set the loadable filter before the first restore (D2) — stated in D2 |
| T7 → T8, T9, T10 | switchProfile, switchPhase, finishSwitch | consistent |
| T8 → T9, T10 | ProfileHelpers, PinPad, ProfileAvatar, ProfileTile, AccountPills | consistent |
| T9 / T10 | T9's "add profile" button opens the editor that T10 creates | CONFLICT (order) → R-C3-1 |
| T10 / T11 | PhoneTabBar & sidebar (avatar) vs NavItems (Favourites entry) | different files, consistent |
| T11 / T14 | Navigation.swift routes (.favorites, .person) | sequential, consistent |
| T12 → T13 → T14, T15 | TMDB, mergeDetails → PeopleService → PersonView / MetadataRows | consistent |
| T1 / T15 | SettingsTests.swift | sequential, consistent |
| T1–T16 each | tests named vs code specified; files created vs later touched | self-consistent; no test that asserts nothing mandated |
- Ruling R-C3-1: T9 ships the picker's "+" (modes A/C) calling ProfileService.create and showing the new tile; T10 wires the same button to open the editor — why: the editor does not exist at T9 — cost if wrong: one wiring line moves between tasks.
Task 1: dispatched (BASE 5918141, implementer sonnet).
Task 1 implementer agent: a516bce34a2a470c8
Task 1: implementer DONE (a91dd5c): ~642 tests green, build-all ×3, licence clean. MediaItem.readAt added (Codable, part of Hashable); PlaybackPatch.answeredAt. → review (sonnet).
Task 1 review (sonnet): spec ✅ (⚠️ suite/screens rest on report), quality Approved, 0 Critical/Important; readAt equality risk checked clean.
Task 1: minor (deferred): readAt stamped at response time (narrow race, not in parity limits); AudioRows passthrough group duplicated across two SettingsGroup branches + second @Bindable; waiter test polls with Task.yield loops.
Task 1: complete (commits 5918141..a91dd5c, review clean)
Task 2: dispatched (BASE a91dd5c, implementer sonnet).
Task 2: implementer DONE_WITH_CONCERNS (b51d4b4): ProfileTests 5/5, full suite green. Concerns: no RED recorded (tests+impl together) — process deviation, model-only task, accepted as minor; nil optionals omitted on encode (decode accepts null). → review (sonnet).
Task 2 review (sonnet): spec ✅ (⚠️ no RED recorded), quality Approved, 0 Critical/Important; desktop JSON compat checked.
Task 2: minor (deferred): no explicit-null decode test; origin test compares sorted keys; nil omitted on encode (serde-compatible).
Task 2: complete (commits a91dd5c..b51d4b4, review clean)
Task 3: dispatched (BASE b51d4b4, implementer sonnet).
Task 3: implementer DONE (647d183): PinTests 15 (12 ported +3), full suite green, build-all ×3, licence clean. swift-sodium exact 0.11.0, tvOS slices present; pwHash.str implicit Argon2id v19 m=19456,t=2,p=1. Commit trailer says Sonnet 5.5 (accurate for the subagent; accepted). Concern: libsodium copyright year unconfirmed. → review (sonnet).
Task 3 review (sonnet): spec ✅, quality Approved, 0 Critical/Important; 12 tests assertion-for-assertion, API nonisolated (Task 5 must hash off main actor, copy guard in/out), ISC texts + catalog additive.
Task 3 ⚠️ checked by controller: Clibsodium slices ios/ios-sim/tvos/tvos-sim/macos present; swift-sodium LICENSE header "2014-2026, Frank Denis" matches.
Task 3: minor (deferred): hashForTesting seam unmarked; libsodium copyright start year unverified offline; D1's `alg:` param absent in 0.11.0 (crypto_pwhash_str is Argon2id).
Task 3: complete (commits b51d4b4..647d183, review clean)
Task 4: dispatched (BASE 647d183, implementer sonnet).
Task 4: implementer DONE (ff1e75f): 17 ported + store roundtrip (folder + UserDefaults) green, full suite exit 0. → review (sonnet). context.md trailer line fixed (own model).
Task 4 review (sonnet): spec ✅, quality Approved, 0 Critical/Important; every rule matched line by line, 17 tests same assertions.
Task 4: minor (deferred): no known-value test pinning colorFor; colors count not asserted.
Task 4: complete (commits 647d183..ff1e75f, review clean)
Task 5: dispatched (BASE ff1e75f, implementer opus — core orchestration).
Task 5 implementer agent: aff829f4faa4f1e92
Task 5: implementer DONE_WITH_CONCERNS (2640294): 16 ProfileServiceTests + 1 registry test, full suite 0 failures 0 warnings, build-all ×3, licence clean; mutation checks done.
- Interface notes for Tasks 6/7 (accepted): activate is `async throws(FlickError) -> [String]`, resumeLastProfile `async -> Bool` (await registry.restore()); saveSettings(_:) does the split, `settings` closure returns SHARED settings; ProfileService.init installs registry hooks (setLoadable, setMembers, onAttach, onRemove, onChange) → create it before the first restore; service doesn't push settings — Task 7 re-reads effectiveSettings after activation; clock param stored for Task 6.
→ review (opus).
- Automated security review (Task 5, ServerRegistry.remove/setEnabled lack a locked-owner PIN check): Ruling R-C3-2: no code change — desktop parity (remove_server / set_server_enabled have no PIN gate; DESK pin.rs: "a local lock, not protection against someone with access to the session's files"); isolation comes from the Servers screen listing only the active profile's members (servers_list / registry members filter). Carry to Tasks 7 & 10: no UI may offer removing/disabling a connection outside the active profile's members without that owner's PIN — cost if wrong: a profile could remove a locked profile's server from the UI.
Task 5 review (opus): spec ✅, quality Approved, 0 Critical/Important. ⚠️ later-task wiring: (a) Task 7 re-applies effectiveSettings after configure/activate/delete; (b) settings closure = SHARED settings; (c) UI callers of registry.entries must move to entries(all:false) (AppModel navItems, HomeView, ServersView, Shell); (d) switch path registers with attach:false (addPlexServers defaults true); (e) verifiedPlex must be filled when a protected member's PIN is typed (check desktop add flow); (f) config changes use a separate config guard (desktop parity).
- Ruling R-C3-3 (f): keep the desktop's separate config guard — parity with pin.rs/profiles.rs — cost if wrong: 5 extra guesses per lockout window via mode changes.
- Folded into Task 6 (same file): Minor 1 capture configure's before/wasEnabled/oldMode inside oneAtATime; Minor 3 cache loadable/member sets (invalidate on change) instead of resolve-per-descriptor with disk saves; Minor 5 use the injected clock for lockout time.
Task 5: minor (deferred): overlapping registry.restore() (generation counter) — Task 6 to consider with the switch; updatePrefs logs instead of throwing; hooks are public vars; no ownerPin-guard test.
Task 5: complete (commits ff1e75f..2640294, review clean)
Task 6: dispatched (BASE 2640294, implementer opus).
Task 6 implementer agent: a824056f0a9d51140
Task 6: implementer DONE_WITH_CONCERNS (ffe9756): 8 switch tests (×9 stable), FlickCatalog 60, full suite 0 failures, build-all ×3, licence clean; Task-5 leftovers 1-4 folded (restore serialized). Desktop add flow never asks a member's PIN → nothing to port. Concerns: StubNoAnswer + 3rd ManualClock copy in test support; discover() logs save failure; restore-overlap test can't force the race. → review (opus).
Task 6 review (opus): spec ✅, quality Approved, 0 Critical/Important; switch/discovery fidelity, cache invalidation, restore chain all pass. ⚠️ switchUser error URL with pin= → controller checked: HTTPClient.map wraps messages in Redact.tokens (HTTPClient.swift:113,127) and Redact masks pin= → OK.
- Folded into Task 7: Minor 1 cancelled discover() must not mark every server offline (return early if Task.isCancelled before writing); Minor 6 describe(_:) logs non-FlickError via Redact.tokens.
Task 6: minor (deferred): restore-overlap test not discriminating; register/setEnabled/remove not serialized with restore turns; switch coverage gaps (unprotected unconnected member, Plex timeout, missing switchID, Jellyfin register failure); 3rd ManualClock copy → FlickTestSupport later; weak wall-time boundary check.
Task 6: complete (commits 2640294..ffe9756, review clean)
Task 7: dispatched (BASE ffe9756, implementer opus).
Task 7 implementer agent: a3008e9ed82f01bdf
Task 7: implementer hit the 5-hour limit mid-task (tests for cancelled discovery pending); resumed via SendMessage after reset.
Task 7: implementer DONE_WITH_CONCERNS (a1a4453): 5 flow tests + cancelled-discovery test (RED both), full suite 715/0 failures/0 warnings, build-all ×3, licence clean, Mac startup screenshot task7-mac-startup.png.
- Interface notes for Tasks 8-10 (accepted): fade on RouteStack only (desktop fades <main>), opacity only; `AppModel.anyPickable` static (Task 8 may move to ProfileHelpers); picker flag `showsPicker` only (Task 9 draws); profile changes outside a switch go through `AppModel.changeProfiles { (p) async throws(FlickError) in … }`.
→ review (opus).
Task 7 review (opus): spec ❌ partial (player not closed by switchProfile itself), quality Needs fixes — 1 Important: a playback/toggle commit after resetForProfile lands in the new profile (switch without the picker, e.g. macOS second window; toggle commit after await has no epoch check). 5 Minor.
Task 7: minor (deferred): settings edit during a switch window may save old personal values into the new profile (desktop same race; skip saving while switchPhase != idle?); fade `low` can snap 10 pt if .entering precedes leave completion; late-answer test wall-clock based; gate "once" check trivially true.
- Carry to Task 10: changeProfiles sends every window Home after a Settings › Profiles change (desktop stays on Settings) — decide there.
Task 7: fix round 1 → resume implementer a3008e9ed82f01bdf (FIX_BASE a1a4453).
Task 7: fix round 1 implemented (564ddd0): session stopped at .leaving, every RootView closes its player, commit/commitPlayback drop stale-epoch writes; 2 new tests RED→GREEN; 717 tests, build-all ×3, licence clean. Concern: refused switch already stopped playback (desktop never has player open during switch). → scoped re-review (opus).
Task 7: fix round 1/5 (2 addressed, 0 open — player closed at .leaving in every window + session stopped (Stop report via old provider), stale-epoch writes dropped in commit/commitPlayback/toggle; commits a1a4453..564ddd0).
- Carry to Tasks 9/10: picker/switcher call ProfileService.checkPIN before switchProfile so a wrong Flick PIN never stops playback; a profBusy second call must not reset switchPhase of the switch in flight; changeProfiles should stop the session before resetForProfile (Stop before swap).
Task 7: complete (commits ffe9756..564ddd0, review clean after 1 fix round)
Task 8: dispatched (BASE 564ddd0, implementer sonnet).
Task 8 implementer agent: a76fa990387b4dbfb
Task 8: implementer DONE_WITH_CONCERNS (b70908c): ProfileHelpersTests 7/7 (says 6 ported — brief says 9: reviewer to check), full suite, build-all ×3, licence clean, 6 screenshots. Concerns: ProfileAvatar reads env profileAvatars (card→Data?), not wired to real avatars (carry to Task 9); PinPad runtime behaviours untested; anyPickable moved to ProfileHelpers. Demo flags -FlickDemoProfiles, -FlickDemoPin. → review (sonnet).
Task 8 review (sonnet): spec ❌ (ProfileAvatar not wired to real avatars — env source nil by default), quality Needs fixes — 1 Important: PinPad keys `.disabled(blocked)` drop tvOS focus on every check/lockout; no initial focus on "5" (desktop autoFocus). Test count OK (6 helper tests + 3 switch tests mapped to Task 7).
- ⚠️ controller-checked: 3 String Catalog entries deleted by the Mac-hosted sync are LIVE (iOS/tvOS branches: PlaybackRows.swift:68, VideoRows.swift:113, Quality.swift:92) → real gap, added to fix round 1.
Task 8: minor (deferred): pad stays busy after .ok (Task 9 must .id(stage)); key hover uses FlickInteractive (white+1.1 on macOS hover; desktop hover bg-white/15 only); lock badge inset; ring offset (-8); shadow spread; context-menu "Edit" adaptation; PillFlow infinite width; dashed stroke approx; initials font; no PinPad model tests.
Task 8: fix round 1 → resume implementer a76fa990387b4dbfb (FIX_BASE b70908c).
Task 8: fix round 1 implemented (b4f4d89): PinPad keys focusable + initial focus 5, real avatars via ProfileService.avatarURL → ImageLoader.avatar (no credentials, avatarCacheKey), 3 strings restored; covering tests + build-all ×3 (full suite not re-run). → scoped re-review (sonnet).
Task 8: fix round 1/5 (3 addressed, 0 open — PinPad focusable + focus 5, real avatars wired, 3 strings restored; commits b70908c..b4f4d89). Controller ran the new ImageLoader avatar test: pass.
Task 8: minor (deferred): ImageLoader.avatar duplicates data(_:size:) structure; profileAvatars rebuilt per body; focus id = localized label.
Task 8: complete (commits 564ddd0..b4f4d89, review clean after 1 fix round)
Task 9: dispatched (BASE b4f4d89, implementer opus).
Task 9 implementer agent: a7a617ee2a3b60a30

## Release signing (author request 2026-11-21, outside the plan)
Author: install the 2 certs, Release manual signing (Apple Distribution + 3 App Store profiles), archive + upload to App Store Connect, TestFlight for devices; material in AppleDev/ (repo root) incl. .p8.
- AppleDev/ was untracked and NOT ignored → excluded locally via .git/info/exclude (+ *.p8 *.cer *.mobileprovision *.provisionprofile *.p12); release-prep adds them to .gitignore.
- Imported distribution.cer + mac_installer.cer into login keychain → 0 valid identities: their private key is not on this Mac (no CSR was ever made here). Generated a new RSA-2048 key in the login keychain ("Flick Distribution", key only) + CSR AppleDev/FlickDistribution.certSigningRequest (key files securely deleted; CSR verified against key). First attempt's import failed after the key file was deleted → that CSR discarded before anyone saw it.
- The friend must issue Apple Distribution + Mac Installer Distribution from this CSR AND regenerate the 3 App Store profiles with the new Apple Distribution cert.
- Release prep agent (sonnet) on worktree ../FlickSwift-release, branch release-prep from main f2fc307: icons, privacy manifest, Release manual signing, ExportOptions plists, .gitignore.
- Upload still needs auth: Key ID mismatch (file ApiKey_<key-id>.p8 vs <other-key-id>) + Issuer ID missing.
Task 9: implementer DONE_WITH_CONCERNS (8f9f202): 6 picker-model + 2 AppModel tests RED→GREEN, full suite 734/0, build-all ×3, licence clean, 6 screenshots. Concerns: avatar flight to sidebar/tab bar = groundwork until Task 10; '+' creates 'Profile N' until the editor (R-C3-1); AccountSignIn attach:true (desktop); showsPicker app-wide (every mac window); new ProfilePickerModel.swift. → review (opus).
- Author 2026-11-21: API key = individual key, Key ID <key-id> (no Issuer ID). Still waiting: new certs from the CSR + regenerated profiles.
Task 9 review (opus): spec ✅, quality Needs fixes — 1 Important: picker's onDisappear ambient.reset() can wipe the new Home's seeded ambience (shell stays mounted under the picker). 7 Minor.
Task 9: minor (deferred): pending sign-in attach:true may attach the re-signed connection to the previous profile in modes A/C (desktop same; author decision?); iPhone PIN stage overflows under the home indicator (carry to Task 10 — user-visible); model rebuilt per RootView body; window-wide animation on showsPicker; username bolding first match; no AccountSignIn/OtherUserDialog tests; tile sheet (Menu/right-click) pending Task 10 + parity note; Task 10: shell avatar sharing profileAvatarFlight id while picker shown (two isSource).
Task 9: fix round 1 → resume implementer a7a617ee2a3b60a30 (FIX_BASE 8f9f202).
- Release prep DONE on release-prep (f613955 icons, 91c6989 privacy manifest, df61b73 Release manual signing + ExportOptions + .gitignore). MPVKit frameworks (incl. OpenSSL) ship no privacy manifests → possible ITMS-91061 at upload.
- release-prep fast-forwarded into main (df61b73); worktree removed, branch deleted. Icons checked visually by controller (mac 256, top shelf).
- Correction (author): both certs were issued from the author's Keychain CSR (CN=Seoloon); the private key "Seoloon" IS in the login keychain (class 0x10 — my earlier grep for 0x11 was wrong). Missing piece was the Apple WWDR G3 intermediate → installed from apple.com (sha256 DC:F2:18:78…:60:1F). Now valid: "Apple Distribution: maxime CHEMIN (G7UL7XV2ZF)" and "3rd Party Mac Developer Installer: maxime CHEMIN (G7UL7XV2ZF)". My extra "Flick Distribution" key + CSR are unused (ask author before deleting the key). ExportOptions-macos must use installerSigningCertificate "3rd Party Mac Developer Installer".
Task 9: fix round 1 implemented (61083ec): picker puts out only its own colour light (AmbientState.putOut(color:)); 2 tests RED→GREEN; covering tests + build-all ×3. → scoped re-review (sonnet).
Task 9: fix round 1/5 (1 addressed, 0 open — picker puts out only its own light; commits 8f9f202..61083ec).
Task 9: minor (deferred): show(item) with no artwork keeps picker tint until putOut; lightChanged not guarded on landed; picker dismissed over populated Home without switch leaves Home with no ambience (no re-seed).
Task 9: complete (commits b4f4d89..61083ec, review clean after 1 fix round)
Task 10: dispatched (BASE 61083ec, implementer opus).
Task 10 implementer agent: a6f4a8ac7ab77ac97
- Release signing: certs valid, profiles installed; iOS archive FAILED at compile — Release config never built before (Swift 6 region isolation, MPVMetalLayer.swift:45). Release-compile fix agent on worktree ../FlickSwift-main (main b44bbc6), also adds CONFIGURATION to build-all. Chantier-3 branch will need the same fix when merged (or merge main into it).
- 5-hour limit hit (Task 10 implementer + Release-compile agent); both resumed via SendMessage after reset.
Task 10: implementer DONE_WITH_CONCERNS (740dd03): 4 tests RED→GREEN, 740 tests 0 failures, build-all ×3, licence clean, 13 screenshots. Concerns: Settings › Profiles change keeps that window on Settings (keepsPlace, desktop parity); tvOS quick switch = a profile tab (system tab bar can't draw avatar); 'Preferences' → Settings › Playback (desktop 'Your Preferences' view not ported?); new ProfileActions.swift; editor owner-PIN/merge/PIN-set paths untested in UI. → review (opus).
Task 10 review (opus): spec ❌ (Your Preferences view not ported while row says ported), quality Needs fixes — 3 Important: (1) deleting the active profile from the picker's editor loses the orphan question (startOver closes the dialog); (2) tvOS Manage Profiles / All Profiles from the profile tab can strand the user (close is a no-op); (3) ProfileEditor row mislabelled ported.
- Ruling R-C3-4 (Important 3): port "Your Preferences" (desktop Settings.tsx personal=1: Appearance, Playback, Subtitles only, title "Your Preferences", note "Saved for the current profile only. Some rows here are shared by everyone on this computer.") — parity is the spec's rule; cost if wrong: a small filtered Settings view.
Task 10: minor (deferred): unlock pad has no Cancel (desktop onCancel); RouteStack id changes one update after profileEpoch (one pass of old screens on changeProfiles paths); throwaway ProfileActions per body; tvOS switcher metrics small; swatch fill uses gradient stop; orphan notice "this computer" on iOS/tvOS (author: R-T13-2 precedent); untested picker-hosted editor / owner-PIN retry / locked merge / PIN mismatch.
Task 10: fix round 1 → resume implementer a6f4a8ac7ab77ac97 (FIX_BASE 740dd03).
Task 10: fix round 1 implemented (488f85b): picker-hosted dialog survives (AppModel.follow(profileChangeIn:), Router.startOver(keepingDialog:)), tvOS tab close, Your Preferences ported (Route.settings(section:personal:)); extra: macOS title 36 pt, FlowLayout clamps over-wide child; 743 tests 0 failures (one DetailModelTests timing flake under load, re-run green); build-all ×3. → scoped re-review (opus).
Task 10: fix round 1/5 (3 addressed, 0 open — picker dialog survives startOver, tvOS profile tab closes, Your Preferences ported; commits 740dd03..488f85b).
Task 10: minor (deferred): follow keeps any window's dialog while showsPicker (mac multi-window quick switcher may reappear); Your Preferences title 36 pt vs desktop 44 px not in parity row; second-window Escape goes to hidden shell dialog under picker (pre-existing).
Task 10: complete (commits 61083ec..488f85b, review clean after 1 fix round)
Task 11: dispatched (BASE 488f85b, implementer sonnet).
Task 11: implementer DONE (9ee32d6): 5 favourites tests + NavItems tests, full suite green, build-all ×3, licence clean, screenshots task11-*. → review (sonnet).
Task 11 review (sonnet): spec ✅, quality Approved, 0 Critical/Important.
Task 11: minor (deferred): empty favourites leave the previous ambience (desktop ambientFor(undefined) clears?); no test of homeKey reload / empty wording.
Task 11: complete (commits 488f85b..9ee32d6, review clean)
Task 12: dispatched (BASE 9ee32d6, implementer sonnet).
Task 12: implementer DONE (ea02e19): 14 ported + Codable roundtrip, full suite 0 failures; Redact already masks api_key. → review (sonnet).
Task 12 review (sonnet): spec ✅, quality Approved, 0 Critical/Important; 14 tests + fixtures match, key never leaks.
Task 12: minor (deferred): misplaced doc comment (TitleKind); try? drops best-effort failures + CancellationError without debug log; HTTPClient credentialQueryItems lacks api_key on cross-origin redirect (desktop same); castOf path interpolation of tmdbID unvalidated; TMDBPerson JSON camelCase (own cache format).
Task 12: complete (commits 9ee32d6..ea02e19, review clean)
Task 13: dispatched (BASE ea02e19, implementer sonnet).
Task 13: implementer DONE_WITH_CONCERNS (0a9e6fa): 6 PeopleService + 1 palette tests, full suite 0 failures, build-all ×3, licence clean. tmdbPalette on ImageLoader (FlickUI) + ImageLoader.tmdb(_:); Plex person stays unsupported (desktop has none); AppModel.people rebuilt on network change. → review (sonnet).
Task 13 review (sonnet): spec ✅, quality Needs fixes — 1 Important: ImageLoader.tmdb(_:) duplicates avatar(_:) verbatim (second copy) → extract fetchPublic(key:url:).
Task 13: minor (deferred): setKey stores a client built from the pre-await http (race with apply(http:)); tmdbPalette not memoised / on actor; 1-day TTL and language-in-key not asserted.
Task 13: fix round 1 → resume implementer a85cc396d1cdb1a1e (FIX_BASE 0a9e6fa).
Task 13: fix round 1 implemented (7f6eb37): fetchPublic(key:url:) shared; covering tests + build-all ×3. → scoped re-review (sonnet).
Task 13: fix round 1/5 (1 addressed, 0 open — fetchPublic shared; commits 0a9e6fa..7f6eb37).
Task 13: complete (commits ea02e19..7f6eb37, review clean after 1 fix round)
Task 14: dispatched (BASE 7f6eb37, implementer sonnet).
Task 14: implementer DONE_WITH_CONCERNS (09db5c9): PersonTests RED→GREEN, full suite green, build-all ×3, licence clean, screenshots top-of-page only. Concerns: language field is settings.general.language (D8 named appearance — plan typo, accepted); 'Open Settings' → .settings(section:"metadata") pending Task 15; ArtworkImage.decode + HomeDemo.png made internal. → review (sonnet).
- Archive: the first loop did run (rm glob error was non-fatal); a duplicate second loop was killed. The iOS archive is stuck in codesign (3 codesign processes since ~05:22) — almost certainly a keychain access prompt for the private key 'Seoloon' waiting on screen. Asked the author to click 'Toujours autoriser'.
Task 14 review (sonnet): spec ✅ (⚠️ metadata section via Task 15), quality Needs fixes — 1 Important: ForEach(known, id: \.tmdbID) duplicates when a movie and a series share a TMDB id (desktop keys kind:tmdbId).
Task 14: minor (deferred): stale parity Detail row ("cast not a link until chantier 3"); loader! force unwrap; PersonText.today() in body.
Task 14: fix round 1 → resume implementer af6c48294bef4c068 (FIX_BASE 09db5c9).
Task 14: fix round 1 implemented (d40552c): id: \.self, if let loader, parity Detail row; PersonTests 10 + build-all ×3. → scoped re-review (haiku).
Task 14: fix round 1/5 (1 addressed, 0 open — known-for ids by whole credit; commits 09db5c9..d40552c).
Task 14: minor (deferred): parity Detail row double space before ";".
Task 14: complete (commits 7f6eb37..d40552c, review clean after 1 fix round)
Task 15: dispatched (BASE d40552c, implementer sonnet).
- 5-hour limit hit (Task 15 implementer); resumed via SendMessage after reset.
Task 15: implementer DONE_WITH_CONCERNS (3586226): metadata test RED→GREEN, full suite green, build-all ×3, licence clean, 6 screenshots. Beyond brief (justified): SVGPath arc support (TMDB logo was invisible) + 2 tests; shared TMDBAttribution. → review (sonnet).
Task 15 review (sonnet): spec ✅ (⚠️ SecureField checked by controller: FlickTextField .password → SecureField), quality Approved, 0 Critical/Important.
Task 15: minor (deferred): demo flag doc comment name mismatch; no relative-arc test; makeModel per body; Remove Key alignment.
Task 15: complete (commits d40552c..3586226, review clean)
Merged main (icons, privacy manifest, Release signing, Release compile fix, ExportOptions) into chantier-3-profils (432b1b2, clean). CONFIGURATION=Release build-all ×3 green on the merged branch.
Task 16: dispatched (BASE 432b1b2, implementer sonnet).
- Signed archives: tvOS + macOS ARCHIVE SUCCEEDED (author allowed codesign key access); iOS failed (build.db disk I/O error from the killed duplicate loop) → re-archiving alone. Local App Store export (destination export, nothing uploaded): tvOS Flick.ipa + macOS Flick.pkg EXPORT SUCCEEDED.
- Disk hit ENOSPC (archives + Task 16 Release build). Author freed 15 GB and asked Claude to clean regenerable caches progressively. Deleted duplicate cache sets (session dd/swiftpm/spm, release spm/swiftpm/dd2/dd3, Xcode DerivedData FlickSwift-*) → 35 GB free. Rule added to context.md: one cache set only. Task 16: BLOCKED by disk mid-way (ledger 0 todo ✓, 783 tests ✓, Debug build-all ✓, live Jellyfin 4 tests ✓ once, HANDOFF rewritten + TMDBLogo nonisolated fix uncommitted; Release build-all, screenshots, commit, report pending) → resume.
- Author bug reports (2026-11-21, real use):
  (B1) tvOS: in Settings, focus cannot move from the settings sidebar to the content → cannot change settings or add a server; likely affects other screens (no focusSection on SettingsView columns; custom rows).
  (B2) iPhone: artwork is offset and mis-sized inside its card frame (screenshot /Users/seoloon/Desktop/Screenshot iPhone 17 21-11-2026 at 10.11.40.png: Next Up thumbs show a ~25% band above the image; posters shifted right with a strip on the left — placeholder/blurhash visible).
- Ruling R-C3-5: fix B1 and B2 now, before the final review (they block real use), as Task 17 (tvOS focus, with XCUITest/XCUIRemote reproduction) and Task 18 (artwork framing) — cost if wrong: two extra tasks; chantier 4 will still redo Flick Frame focus.
- Author: Top Shelf (Continue Watching / Next Up on the tvOS home preview) postponed "on y reviendra en temps et en heure" → recorded in HANDOFF §6 (ideas on hold) via the Task 16 agent: extension + App Group + friend's App IDs/profiles.
- B1 detail (author): in tvOS Settings some sections work (Appearance) but Servers does not at all → cannot add a server.
Task 16: implementer DONE (0063cce TMDBLogo nonisolated fix, bdf45ad docs): Release build-all ×3 green (single cache), licence clean, 783 tests, 0 todo, live Jellyfin 4/4, 20 final screenshots copied to .superpowers/screenshots/chantier-3/final, HANDOFF incl. disk rule + Top Shelf on hold. → review (sonnet).
Task 17 (tvOS navigation, brief task-17-brief.md): dispatched (BASE bdf45ad, implementer opus a1499a53f66a27b75). Task 16 review dispatched (sonnet) in parallel (read-only). Task 18 (artwork framing, brief task-18-brief.md) queued after 17. iOS archive / TestFlight upload deferred until chantier 3 + fixes are merged into main (a TestFlight build should carry them).
Task 16 review (sonnet): spec ❌ only on Step 3: final/iphone-person.png and final/iphone-favorites.png showed the author's own live iPhone-simulator session (Add a Jellyfin Server dialog with the author's real hostname) instead of the demo screens — the agent captured a simulator the author was using. Controller deleted both files (+ unexplained tv-t8/tv-t22 and the scratch copies). Ruling R-C3-6: retake the two iPhone captures inside Task 18 (it captures iPhone anyway); never capture or shut down a simulator the author may be using without checking it runs the demo app (use a dedicated cloned simulator for captures if needed) — cost if wrong: a stale capture.
Task 16: minor (deferred → final docs pass): HANDOFF §1 says captures are final-* (they are in final/); §6 "16 tâches" (Tasks 17-18 added since); stale §6 line about the copy read between Start and Stop (done in Task 1); tv-person shows only the no-key state.
Task 16: complete (commits 432b1b2..bdf45ad; screenshot gap carried to Task 18 by R-C3-6)
Task 17: implementer DONE_WITH_CONCERNS (790b1c3 UI-test target RED, 154579e fix): 5/5 tvOS UI tests RED→GREEN on 'Flick UITest TV', 783 package tests, build-all Debug+Release ×3, licence clean, 6 screenshots. Concerns: untested screens (grid, search keyboard, person, favourites, picker/editor, player menu); tvOS text-field focus highlight hides the label (pre-existing visual); library/person/genre pages open with focus on the tab bar; address/username field autofocus on every platform (raises iPhone keyboard, desktop parity). → review (opus). Task 18: dispatched (BASE 154579e, implementer sonnet).
Task 17 review (opus): spec ✅ (RED 5/5 + GREEN 5/5 confirmed in logs; app Release signing unchanged), quality Approved, 0 Critical/Important.
Task 17: minor (deferred → final review triage; 1, 3, 7 worth fixing in the fix wave): (1) no focusSection on LibraryGridView controls, EpisodeList season picker, DetailView actions (same class as Featured bug), Search lower priority; (2) Home test doesn't prove page opens on Play; (3) Play re-grabs focus after Mark as watched (ForEach keyed by role + takesRemoteFocusOnAppear); (4) unreported _UIReplicantView runtime warning in GREEN log; (5) coverage gaps (ServerRow switch/Remove, Profiles side-by-side, Plex choosing, Jellyfin failed, demo dialog); (6) library/person/genre pages open on the tab bar; (7) RemoteFocus hadFocus not reset after reclaim.
Task 17: complete (commits bdf45ad..154579e, review clean)
Task 18: implementer DONE_WITH_CONCERNS (04a0da4): cause = ZStack sized by the overflowing aspect-fill picture + square blurhash; fix = frame from base colour, blurhash+picture in a clipped overlay at an explicit rect. 4 ArtworkFramingTests (placement maths only, no RED), full suite, build-all ×3, licence clean; mac before/after + iPhone/iPad/tvOS after; R-C3-6 iPhone captures retaken on 'Flick Capture iPhone'. → review (sonnet).
Task 18 review (sonnet): spec ❌ / Needs fixes — 1 Important: KnownForCard TMDBImage keeps the buggy ZStack+fill layout; PersonView photo, ProfileAvatar, AmbientBackdrop fill images unaudited.
Task 18: minor (deferred): framing tests check maths only (no layout RED); .fit unused; Theme.card greedy (all callers give a size — checked); Hero/LoadedArtwork not audited; demo blurhash changes other demo shots.
Task 18: fix round 1 → resume implementer a404540dbe28ff827 (FIX_BASE 04a0da4).
Task 18: fix round 1 implemented (a55ae3a): TMDBImage, PersonPhotoView, ProfileAvatar via Positioned overlay; Hero/LoadedArtwork/TitleArt/BlurredArtwork audited fine; 26 covering tests + build-all ×3 (full suite not re-run — final review pass will). → scoped re-review (haiku).
Task 18: fix round 1/5 (1 addressed, 0 open — TMDBImage/PersonPhoto/ProfileAvatar share Positioned framing; commits 04a0da4..a55ae3a). (Re-reviewer's trailer remark is wrong: the implementer was Sonnet.)
Task 18: minor (deferred): overlay block indentation in ProfileAvatar/PersonView; PersonDemo reads -FlickDemoKnownFor inline.
Task 18: complete (commits 154579e..a55ae3a, review clean after 1 fix round)
All tasks complete (1–18). Final whole-branch review next.
Final whole-branch review: 47f5ff9..a55ae3a (29 commits) → opus, with deferred-minor triage.
- 5-hour limit hit (final reviewer); resumed via SendMessage after reset.
Final review (opus): With fixes — 0 Critical, 3 Important (I1 protected Plex member un-gated after removing the owner's connection — discovered users keyed by first connection id; I2 no verification run on HEAD; I3 tvOS focus gaps: Play re-grabs focus after Mark as watched, no focus sections on grid controls / season picker / detail actions), 5 Minor. Triage: fix-before-merge = T16 docs, T17(1)(3), T12 api_key redirect, T10 orphan string; rest leave (see report). Findings file final-findings.md.
- Ruling R-C3-7 (I1): fix it (not parity-only): make DiscoveredUser's link to its physical server robust (kind+remoteID, or re-point on removal) with a test — cost if wrong: a profiles.json format addition (backward-compatible decode).
- Disk before the fix wave: deleted 3 capture simulator clones (~15 GB), stray Xcode DerivedData, old task scratch folders, brew/SwiftPM/Xcode module caches → 16 GB free. Kept "Flick UITest TV" for the UI tests.
Final fix wave: dispatched (FIX_BASE a55ae3a, one fixer, opus).
Final fix wave implemented (a84eba4..e55990c, 7 commits): I1 discovered users re-pointed to a remaining same-server connection (desktop format kept), I3 focus (Play once, focus sections grid/season/hero, 3 UI tests RED→GREEN), api_key stripped on cross-origin redirects, this-device prompt, HANDOFF, setKey rebuild, indentation. Verification: 791 tests 0 failures, build-all Debug ×3 + Release ×3, licence clean, FlickTVUITests 8/8. Disk 14.97 GiB after. Concern: stale discovered entries in old files repaired at next discovery (HANDOFF). → scoped re-review (opus).
Final fix wave re-review (opus): all findings addressed (1, 3a, 3b, 4, 5, 6, 7, 8; item 2 evidence confirmed in logs: 791 tests, build Debug/Release ×3, licence, FlickTVUITests 8/8), no new Critical/Important.
Final: parked — Play loses focus memory when Resume → Play happens after playback (id: \.role + take-once) — Ruling: real, minor, deferred to chantier 4 (Flick Frame redoes tvOS focus); author checks on device (return from the player lands on Play?).
Final: parked — pre-existing discovered entries pointing at an already-removed connection are repaired only at the next discovery — Ruling: accepted limit, documented in HANDOFF §3.
- Ruling R-C3-8: keep this SDD workspace until the TestFlight build (as R-F-3 for chantier 2) — HANDOFF and the author checklist point at it — cost if wrong: a few MB of ignored files.
Merged: main fast-forwarded to e55990c (chantier 3 + fixes; tree verified by the fix wave: 791 tests, builds Debug/Release ×3, tvOS UI 8/8). Branch chantier-3-profils deleted; worktree FlickSwift-main removed.
- Signed archives from main e55990c: iOS, tvOS, macOS ARCHIVE + EXPORT SUCCEEDED (export only, nothing uploaded). Waiting for the author's go to upload with the individual API key.
- Author: 'Go, permission de mon ami validée' → upload. xcodebuild requires an issuer for keys; altool with the individual key works via --api-key-subject user (placeholder issuer ignored); iOS validate-app: VERIFY SUCCEEDED. Uploading iOS, tvOS, macOS (version 1.0 build 1).
- Upload: iOS UPLOAD SUCCEEDED (delivery f0ceae6e-25d9-410b-907b-96274146d0cb), tvOS UPLOAD SUCCEEDED (35f2f52e-1ab8-40e4-9c62-62839bd1e172); macOS refused (missing LSApplicationCategoryType) → added public.app-category.entertainment (7e68ef7 on main), re-archiving + uploading macOS.
- macOS UPLOAD SUCCEEDED (delivery 9fa2a6ed-2ce3-4a2f-bb73-264f2c98f311). All three platforms uploaded (1.0 build 1). HANDOFF updated (b024955). Memory: upload method recorded.
## Post-TestFlight (author tests, 2026-11-21)
- H1: playback crashes instantly on every device — Mac crash report: MPMediaItemArtwork handler created in @MainActor SystemNowPlaying, called by MediaPlayer on a worker queue → Swift 6 isolation trap. Hotfix branch hotfix-tests-device from main b024955; brief hotfix-brief.md; dispatched (opus).
- H2: sidebar layouts (mac/iPad): visible seam between the body's coloured background and the one behind the sidebar — next.
- H3: tvOS UI badly scaled (huge tab bar, tiny content, overscan crop) — the tvOS Flick Frame metrics are chantier 4's core; plan it first there (author informed).
- Author: tvOS scale/overscan (H3) goes to chantier 4 (Flick Frame), as its first task.
- H1 hotfix DONE_WITH_CONCERNS (4bdf240 artwork nonisolated factory, 4df5697 remote commands hop to main, 0f2b053 build 2): SystemNowPlayingTests exit tests RED (SIGTRAP) → GREEN, 795 tests 0 warnings; audit 37 sites, 2 fixed. build-all/demo runs skipped (disk 10 GB). Controller freed space (Xcode DerivedData, ModuleCache, result bundles, build-1 archives, scratch swiftpm 3.4 GB — tests done) → archives will compile iOS/tvOS/macOS Release as the build check. Review (sonnet) in parallel.
- H1 review (sonnet): Approved, 0 Critical/Important; UIKit branch to be compiled by the Release archives. Minor: 1 s sleep in exit test; answer widened to internal; off-main commands report .success.
- Build 2 (hotfix H1) merged into main (0f2b053) and uploaded: iOS 487e300e…, tvOS 269f663c…, macOS 2860c53e… UPLOAD SUCCEEDED. HANDOFF c947e56 + memory updated. End of day (author).
