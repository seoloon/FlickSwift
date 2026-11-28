# Task 21 report: end-of-chantier verification, chantier 2

Status: DONE_WITH_CONCERNS. Commit 325a893 "docs: parity ledger after chantier 2" (docs/parity.md only).
SCRATCH = .../f82c6ef0-.../scratchpad ; logs and captures in $SCRATCH/task21.

## Step 1 - package tests (live included)
`FLICK_MPV_TESTS=1 scripts/test.sh --scratch-path "$SCRATCH/swiftpm"` : exit 0, all pass.
Suites: 172 + 24 + 134 + 112 (mpv) + 52 + 23 + 59 + 31 + 15 tests, 625 "Test" lines passed, 0 failures.
JellyfinLiveTests ran and passed (one login). Skipped as expected: PlexLiveTests, keychainBackendRoundtrip, liveReportRoundTrip (needs FLICK_LIVE_WRITE).
`FLICK_LIVE_WRITE=1 scripts/test.sh ... --filter JellyfinLiveTests` (run once): liveReportRoundTrip passed, 5 tests in 1 suite passed (resume point restored by the test, D18).
Secret check: `grep -c -F -f <(values of .env.local)` on both logs = 0 matches.
Note: the first suite run and the write run each log in once (2 logins total, one per run). No auth failure.

## Step 2 - builds
`DERIVED_DATA=$SCRATCH/dd SPM_DIR=$SCRATCH/spm scripts/build-all.sh` : `** BUILD SUCCEEDED **` x3 (iOS Simulator, tvOS Simulator, macOS), CODE_SIGNING_ALLOWED=NO.
`grep -c "warning:.*Sendable\|actor-isolated"` = 0 ; `grep -c "warning:"` = 0. (Incremental build: warnings only if files recompiled.)

## Step 3 - licence and JIT
- `find $SCRATCH/dd/Build/Products -path '*Flick.app*' ( -iname '*GPL*' -o -iname '*smbclient*' )` : empty (0), across the three Flick.app.
- `grep -c "allow-jit\|unsigned-executable" FlickSwift/Flick.entitlements` = 0.
- Ad hoc sandbox re-run: NOT done (R-T21-1). Pending the author's authorisation.

## Step 4 - demo captures (no Seoflix playback, R-T21-2)
No "iPhone 17 Pro" simulator exists: used iPhone 17 (3686033C). Media from make-sample-media (10 s clips; series-60.mp4 for Mac). Flags: `-FlickDemoPlayer <file> -FlickDemoPlayerMenu details` (Playback Info with Technical Details open), macOS also `-FlickSnapshot`.
- ios-sdr-h264-details.png: video moves; Direct Play, Picture SDR, Decoding "Processor (software)" (simulator refuses VideoToolbox for H.264, as in the spike), Player mpv. (the oslog stream missed this run's lines; the overlay is the evidence.)
- ios-hdr10-hevc-details.png: Local Decode, "HDR converted to SDR (Built-in Display is not HDR capable)", Decoding "Graphics card (videotoolbox)". Log: `decision ... engine=mpv reasons=swdec,direct-play,hdr-tonemap,engine-mpv`. On this iPhone sim the overlay's Technical Details block ("Measured now") did not show in the capture (panel cut at 4 rows; only the tvOS/macOS captures show it).
- tv-hdr10-details.png (Apple TV 4K 3rd gen simulator): chrome (bar, transport, gear), Playback Info with Technical Details: Player mpv, videotoolbox; Video in 1920x1080 videotoolbox bt.2020 / pq; Video out 3840x2160 bgr10a2 bt.709 / gamma2.2 (tone-mapped: TV not HDR capable). Log: engine=mpv reasons=swdec,direct-play,hdr-tonemap,engine-mpv. Siri Remote focus not driven (no remote in simctl): author.
- mac-series-details.png (series-60.mp4, SDR): full chrome, Direct Play, mpv, Decoding videotoolbox, Video in 1280x720 bt.709 / bt.1886, Video out 2880x1620 bgr10a2, audio in/out. Video is black as expected (Metal not in in-app captures).
- mac-sdr-h264-details.png / mac-hdr10-hevc-details.png: show Home ("Connect a server"), NOT the player: the 10 s clip had ended before the 14 s snapshot. Not usable; the Mac HDR10 `gamma=pq` check is therefore not captured on macOS (shown on tvOS sim and in the spike matrix).
- "hwdec" and "gamma=pq" appear in the overlay as "videotoolbox" and "bt.2020 / pq".
All simulators shut down (`simctl shutdown all`).

## Step 5 - parity ledger
`grep -E "\| 2 \|.*\| todo" docs/parity.md` prints nothing, but that regex cannot match (it needs a second pipe before "todo"). Real check: awk on the status column found 13 chantier-2 `todo` rows. Resolved 12, left 1:
- 610 SDR, 611 HDR10 (tone map/passthrough), 614 DV FEL, 619 E-AC3 JOC, 620 TrueHD 7.1, 649 core/playback contracts, 672 subtitles: ported, with paths (Decide.swift, ReasonCode, EngineChoice, Explain, FlickCore/Playback.swift + ClientProfile.swift, SubtitlePreview/Fonts, NativeTextStyle, MPVOptions).
- 612 HLG, 615 HDR-off suggestion, 616 HDR10+, 641/642 presenters: adapted, each with a reason (HLG->PQ left to the engines; suggestion is the Playback Info / Settings reason line, no OS deep link; HDR10+ handled by the engines, label only; presenter = CAMetalLayer + mini-player + PiP, strategy = engine choice). HLG and HDR10+ marked "to judge on device".
- 560 media keys: LEFT `todo` with a note (see gaps).
- All `adapted`/`dropped` chantier-2 rows carry a parenthesised reason (checked).
Spike MPVKit section: added "Livré à la clôture du chantier 2 et en attente de l'auteur" with the shipped `MPVAbilities.current` values (macOS: hdr true, pip false, hint true, ac3Encoder false; iOS/iPadOS/tvOS: all false) and the list awaiting the author.

## Gaps found
1. `PlayerView.tsx` media keys (row 560): Space and the Siri Remote Play/Pause are handled, but there is no MPRemoteCommandCenter / MPNowPlayingInfoCenter (hardware media keys, lock screen, Control Center), and `PlayerKey.seek(ms:)` has no emitter. Real missing work, not implemented, row stays `todo`. Controller to decide: fix now or move to chantier 3/handoff.
2. The Step 5 grep in the brief never matches a `todo` row (regex flaw); use the awk column check instead.
3. Mac HDR10 demo capture missing (clip too short for the 14 s snapshot); a 60 s HDR10 clip would be needed.
4. Sandbox signed re-run and Seoflix in-app checks not done (rulings).

## Consolidated author checklist
Apple TV
- HDR10 / HLG on an HDR TV; Dolby Vision (engine-native-dv is dormant, DV signalled only if display.dolbyVision is known: R-T8-1); `matchDisplay` (Match frame rate and dynamic range) switching.
- Siri Remote focus flow, hover/focus, Play/Pause, Menu back, timeline seeks; tvOS PiP; chrome and volume.
- Metal video visible under chrome; refreshRate 0 when fps unknown.
- In-app Seoflix: MKV movie with PGS/ASS subtitles on mpv (subtitle displayed); episode with Up Next and Skip Intro; quality change relaunching at the same position; server resume point moving afterwards (R-T21-2).
iPhone / iPad
- HDR / EDR and Dolby Vision on an HDR iPhone (MPVAbilities hdrOutput stays false until confirmed; one-line change + one ledger line).
- System PiP (start, restore, auto-PiP on Home; R-T17-1: auto-PiP only if AVPlayer is already the engine, product call), PiP subtitles 2.2x on AVPlayer, subtitle position.
- Real AirPlay handoff (iPhone/iPad), HomePod; Playback Info on AirPlay still names this device.
- iPad rotation, iPhone landscape; HLS KVO trigger for the late video format (Jellyfin remux on AVPlayer).
- Same Seoflix checks as above.
Mac
- HDR10 through mpv/EDR judged by eye on an XDR/HDR display (hdrOutput true was set from the PQ target + EDR layer state only).
- Live resize stutter (2 reconfigures per resize), fullscreen transition and Back behaviour (two presses with Fullscreen on play), mini-player, traffic lights with chrome hidden, hover while pointer hidden.
- AirPlay picker while mpv plays (does the item-less host player report isExternalPlaybackActive: R-T18-2); Metal compositing under chrome.
- Sandbox re-run with ad hoc (or real team) signing on the final player, no JIT entitlement, no disable-library-validation: pending the author's authorisation to sign (R-T21-1). Spike result: crashed with only load-scripts=no, ran with all load-*=no.
- Seoflix in-app checks as above (MKV PGS/ASS, Up Next / Skip Intro, quality change, resume point).
Amplifier / receiver
- Passthrough (AC3, E-AC3, DTS, TrueHD) to the amplifier via HDMI/ARC; E-AC3 JOC Atmos on the native route (engine-native-atmos); bitstream refused at runtime falls back to PCM once (bitstream-runtime-failure); TrueHD 7.1 plays decoded with the "Atmos not reproduced" note.
Other author decisions: uavs3d licence SPDX id and licence texts vs MPVKit versions (release); iOS/tvOS passthrough rows inert; Playback buffer hint; no Play from a series/season page; D11 Resume setting and D12 Display resolution wording; macOS audio hot-plug refresh.
