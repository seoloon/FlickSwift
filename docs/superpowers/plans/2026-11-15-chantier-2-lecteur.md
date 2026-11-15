# Chantier 2 — Lecteur : plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Sur iOS, iPadOS, tvOS et macOS, Play / Resume lance un vrai lecteur Flick. Il lit en Direct Play tout ce que le desktop lisait. Le moteur de décision porté choisit l'engin (mpv via MPVKit, ou AVPlayer) et explique chaque choix. L'interface du lecteur est celle du desktop : barre du bas, menu unique, épisodes, Up Next, Skip Intro, prerolls, infos techniques. S'y ajoutent le PiP système, le mini-lecteur fenêtré sur macOS, AirPlay natif, et les réglages Playback / Audio / Video & HDR / Subtitles.

**Architecture:** Trois nouveaux modules dans `Packages/FlickKit` :
- `FlickPlayback` : moteur de décision pur, port de `crates/playback`, avec en plus l'étape de choix d'engin.
- `FlickCapabilities` : sondes Apple, port de `crates/capabilities`.
- `FlickPlayer` : session, protocole `PlayerEngine`, `MPVEngine` (MPVKit), `AVPlayerEngine`, réconciliation, rapports, PiP, AirPlay. C'est le port de `crates/player` et `crates/mpv`.

`FlickCore` reçoit les types de `core/src/{playback,capabilities}.rs` et le protocole `PlaybackProvider`. `FlickUI` reçoit `Features/Player` et les sections de réglages. Dépendances : Core ← Playback ← Capabilities ← Player ← UI. Providers ← Catalog ← UI ne bouge pas. MPVKit est une dépendance de la seule cible `FlickPlayer`.

**Tech Stack:** Swift 6 (concurrence stricte), SwiftUI, Swift Testing, MPVKit `1.1.0-n9.0.2` (produit `MPVKit`, LGPL ; module C `Libmpv`), AVFoundation / AVKit (AVPlayer, AVPictureInPictureController, AVRoutePickerView, AVDisplayCriteria), VideoToolbox, CoreAudio / AVAudioSession, Xcode 27.1.

**Spec:** `docs/superpowers/specs/2026-11-14-flick-swift-design.md`. Lire §4.2, §4.3, §5, §6 et §7 avant toute tâche.

**Source desktop** (abrégée `DESK/`) : `/Users/seoloon/Documents/GitHub/Projets perso/flick_desktop`. « Porter `DESK/x.rs` » a le même sens qu'au chantier 1 : même comportement, mêmes cas limites, mêmes messages anglais mot pour mot, et les `#[test]` portés avec les mêmes assertions.

**MPVKit (vérifié le 2026-11-15 sur `github.com/mpvkit/MPVKit`, `Package.swift` de `main`) :**
- Produits : `MPVKit` (cible `_MPVKit`) et `MPVKit-GPL`.
- `_MPVKit` dépend de `Libmpv`, `_FFmpeg`, `Libuchardet`, `Libbluray` et `Libluajit` (**macOS seulement**).
- `_FFmpeg` dépend de : Libavcodec, Libavdevice, Libavfilter, Libavformat, Libavutil, Libswresample, Libswscale, Libssl, Libcrypto, Libass, Libfreetype, Libfribidi, Libharfbuzz, MoltenVK, Libshaderc_combined, lcms2, Libplacebo, Libdovi, Libunibreak, gmp, nettle, hogweed, gnutls, Libdav1d, Libuavs3d.
- `Libsmbclient` n'apparaît que dans `_FFmpeg-GPL`.
- Dernier tag : `1.1.0-n9.0.2` (mpv 0.41, FFmpeg n9.0.2).
- La démo rend dans un `CAMetalLayer` passé en `wid`, avec `vo=gpu-next`, `gpu-api=vulkan`, `gpu-context=moltenvk` et `hwdec=videotoolbox`. Pour l'EDR, elle passe `wantsExtendedDynamicRangeContent` sur le fil principal et `target-colorspace-hint`, ce dernier non modifiable à chaud d'après son commentaire.
- Le README prévient : « suitable for learning, not maintained often ». Le dépôt a pourtant des commits d'octobre 2026. Voir la décision D20.

## Global Constraints

- Cibles minimales iOS / iPadOS / tvOS / macOS **26**. Bundle ID `com.seoloon.flick`, équipe `G7UL7XV2ZF`. **Le compte Apple est prêté** : ne rien toucher dessus, ni certificat, ni identifiant, ni appareil. **Ne jamais signer pour un appareil ni en enregistrer un.** Toutes les compilations se font avec `CODE_SIGNING_ALLOWED=NO`. Seule exception : la signature ad hoc locale (`CODE_SIGN_IDENTITY=-`) de la tâche 1, Step 6, passée en ligne de commande et jamais commitée (D19). Les essais sur l'Apple TV et l'iPhone, c'est l'auteur qui les fait.
- Licence **MPL-2.0**. **MPVKit en variante LGPL uniquement** : produit `MPVKit`, jamais `MPVKit-GPL`, jamais un binaire `-GPL`, pas de Samba (`Libsmbclient`). Le produit compilé est vérifié à chaque tâche qui touche au paquet : aucun fichier `*GPL*` ni `*smbclient*` dans `Flick.app`.
- **Aucun entitlement JIT** (`com.apple.security.cs.allow-jit`, `allow-unsigned-executable-memory`), ni maintenant ni plus tard. Si mpv en a besoin, c'est un échec du spike, pas un réglage à ajouter.
- **Le desktop est la spécification fonctionnelle.** Ses nombres priment sur toute valeur devinée : 3,5 s pour masquer, ±10 s, fenêtre Up Next de 30 s, bouton Skip affiché 12 s, 3 s pour trouver les prerolls, plancher de 5 s entre rapports, 250 ms d'étranglement de la position, au plus 1 s d'avance de l'horloge interpolée, boost 110–300 %, `PIP_SUBTITLE_SCALE = 2.2`, ressort de la barre 380/42, du volume 520/44, de la barre du bas 300/34.
- **Disque presque plein** sur le Mac de dev (2,0 Gio libres mesurés le 2026-11-15). Avant de compiler, exporter `SCRATCH=<scratchpad de la session>`. Toutes les compilations Xcode passent par `-derivedDataPath "$SCRATCH/dd" -clonedSourcePackagesDirPath "$SCRATCH/spm"`, et `swift test` par `--scratch-path "$SCRATCH/swiftpm"`. Ne jamais supprimer quoi que ce soit hors du scratchpad sans l'accord de l'auteur.
- Interface en **anglais**, libellés du desktop mot pour mot, dans le String Catalog. Monochrome, verre natif (`.flickGlass`), pas de `List` / `Form` système visibles.
- Swift 6, `SWIFT_STRICT_CONCURRENCY = complete`. Types du modèle `Sendable`, `Codable`, `Hashable`. JSON avec les discriminants du desktop (`type`, `mode`, `state`). Noms en camelCase (`source_id` → `sourceID`, `mpv_id` → `engineID`). Les index de flux sont des `Int`, comme au chantier 1.
- Les jetons ne vont jamais dans les logs, les messages ni l'overlay « Technical Details ». Les en-têtes d'auth y sont affichés `<redacted>`, et toute URL loggée passe par `Redact.tokens`.
- Les identifiants du serveur de test restent dans `.env.local`. Tests live ignorés sans `FLICK_JELLYFIN_URL`. Tests qui écrivent sur le serveur (rapports de progression) ignorés sans `FLICK_LIVE_WRITE=1`.
- Tests : `scripts/test.sh --scratch-path "$SCRATCH/swiftpm"`. Compilation : `DERIVED_DATA="$SCRATCH/dd" SPM_DIR="$SCRATCH/spm" scripts/build-all.sh`.
- Chaque tâche met à jour `docs/parity.md` : statut et chemin Swift des lignes qu'elle couvre.

## Review Focus

1. **Les métadonnées HDR / Dolby Vision mentent.** Cas mesuré : Jellyfin 12.1 annonce SDR pour un HEVC Main10 PQ. Autres cas : DV profil 7 FEL, DV dans un MKV. La réconciliation corrige le plan dès que l'engin voit le vrai flux : `gamma` de mpv, fonction de transfert de la piste AVPlayer. → Tâche 9 : 4 tests portés de `reconcile.rs`. Tâche 11 : `avPlayerObservedPQCorrectsAnSDRPlan`. Tâche 12 : `metadataMismatchReloadsWhenTheColourspaceHintCannotChangeLive`.
2. **Un codec qu'AVPlayer ne lit pas est confié à mpv**, et un échec d'AVPlayer à l'exécution repasse par mpv. Exemples : DTS dans un MP4, VC-1, PGS ou ASS choisis, DV en MKV. → Tâche 5 : `avPlayerIneligibleFilesStayOnMPVAndSayWhy`. Tâche 12 : `nativeFailureFallsBackToMPVOnceAtTheSamePosition`.
3. **Le passthrough audio est refusé à l'exécution** : récepteur éteint, EDID, route iOS sans multicanal. Retour en PCM avec la raison `bitstream-runtime-failure`, une seule fois. → Tâche 9 : test porté `hwdecAndBitstreamFallbacksAreReported`. Tâche 12 : `refusedBitstreamFallsBackToPCMOnceAndSaysSo`.
4. **Sous-titres externes, PGS, ASS.** Un sous-titre externe est ajouté après `file-loaded` et retrouvé par son URL. Un PGS est rendu localement en Direct Play et incrusté seulement en transcodage. `overrideASS` est respecté. Choisir un PGS ou un ASS sur AVPlayer relance sur mpv à la même position. → Tâche 4 : `pgsIsRenderedLocallyInDirectPlayButBurnedWhenTranscoding`. Tâche 9 : `mapsContainerIndexesAndExternalURLs`. Tâche 12 : `externalSubtitlesAreAddedAfterLoadAndSelectedByURL` et `pickingABitmapSubtitleOnTheNativePlayerRelaunchesOnMPV`.
5. **Coupure réseau en pleine lecture.** La phase passe à Buffering, puis à l'écran « Playback stopped » si le flux meurt. Un rapport qui échoue n'interrompt jamais la lecture. Le rapport Stop porte la dernière position connue, et la reprise suivante repart de ce point. → Tâche 12 : `failedReportsNeverInterruptPlayback` et `aStreamErrorKeepsTheLastPositionForTheStopReport`.

## Décisions du plan

Ce sont des points que la spec ne tranche pas pour ce chantier, ou qu'elle tranche de façon ambiguë.

- **D1. Le résultat du spike vit dans le code, pas seulement dans le registre.** `MPVAbilities.current(_ os: OSKind)` (`FlickPlayback`) porte trois booléens par plateforme : `hdrOutput`, `pictureInPicture` et `colorspaceHintAtRuntime`. Le moteur de décision les reçoit en entrée et les teste dans les deux sens. Un résultat qui change ensuite (l'auteur confirme le HDR sur son Apple TV) ne demande donc qu'un commit d'une ligne et une ligne au registre. *Pourquoi :* le plan doit tenir quelle que soit l'issue du spike, et une partie de ce résultat dépend d'appareils que seul l'auteur peut utiliser.
- **D2. Valeurs prudentes tant que l'auteur n'a pas confirmé.** Sur iOS et tvOS, `hdrOutput = false` et `pictureInPicture = false` tant que l'auteur ne les a pas vus sur ses appareils. Sur macOS, valeurs mesurées par Claude si l'écran du Mac de dev est EDR, sinon `false`. *Pourquoi :* la règle d'honnêteté de `capabilities.rs` (« never promise a capability that was not positively detected ») s'applique aussi à l'engin.
- **D3. Éligibilité stricte à AVPlayer.** AVPlayer ne prend que ce qu'il ouvre tel quel :
  - conteneur `mp4` / `m4v` / `mov`, ou flux HLS fourni par le serveur ;
  - vidéo H.264 ou HEVC ;
  - audio AAC, AC3 ou E-AC3 ;
  - sous-titre choisi absent, ou texte intégré au MP4.

  On ne demande jamais au serveur un remux pour rendre un MKV « éligible ». *Pourquoi :* spec §4.2 (« quand le fichier s'y prête ») et §4.3 (« le seul cas où le client fait travailler le serveur, c'est AirPlay »), et l'anti-objectif « transcoder ce que le desktop lisait en Direct Play ».
- **D4. Choix d'engin en *Automatic*.** mpv par défaut. AVPlayer seulement s'il est éligible **et** qu'il apporte au moins une des choses suivantes :
  - Dolby Vision sur un écran HDR (`engine-native-dv`) ;
  - HDR10 / HLG sur un écran HDR quand `mpv.hdrOutput == false` (`engine-native-hdr`) ;
  - E-AC3 JOC (Atmos) vers une route multicanal iOS / tvOS (`engine-native-atmos`) ;
  - une demande de PiP quand `mpv.pictureInPicture == false` (`engine-native-pip`) ;
  - une route AirPlay vidéo (`engine-native-airplay`).

  *Always mpv* garde mpv dans tous les cas, sauf la route AirPlay vidéo, qui exige AVPlayer. La raison le dit : `engine-native-airplay`, « AirPlay needs the system player ». Un MP4 H.264 en SDR reste sur mpv (`engine-mpv`).
- **D5. Le rapport de capacités reste la vérité.** Le desktop rétrograde l'EDR macOS (« stop-gap » de `macos/mod.rs`) parce que son calque OpenGL ne sait pas afficher le PQ. Ici, l'écran est rapporté tel qu'il est, et la limite de mpv passe par `MPVAbilities.hdrOutput` : le moteur tone-mappe avec la raison « mpv cannot output HDR on this device ». *Pourquoi :* AVPlayer, lui, sait sortir le HDR sur le même écran.
- **D6. Authentification des flux.** mpv garde les en-têtes HTTP (`http-header-fields`, liste de nœuds, comme le desktop). AVPlayer et les récepteurs AirPlay ne savent pas envoyer d'en-têtes avec une API publique. Pour eux, `StreamTarget.tokenizedURL` ajoute `api_key=` (Jellyfin) ou `X-Plex-Token=` (Plex), deux clés que `Redact.tokens` masque déjà.
- **D7. Le flux AirPlay demandé au serveur.**
  - Si seul le conteneur pose problème : `remux` HLS, vidéo et audio copiés.
  - Si la vidéo n'est pas H.264 / HEVC : transcodage en H.264.
  - Si l'audio n'est pas AAC / AC3 / E-AC3 : transcodage en AAC.
  - Un sous-titre choisi est incrusté (`burnSubtitle`), texte compris.

  La raison est `airplay-server-hls`, de gravité *Degraded*. *Pourquoi :* le récepteur n'affiche que ce qu'on lui envoie. L'incrustation marche partout ; une piste WebVTT dans le HLS dépend du serveur.
- **D8. Une seule `PlayerSession` par app**, détenue par `AppModel`. Sur macOS, lancer une lecture dans une autre fenêtre arrête la première. *Pourquoi :* le desktop n'a qu'un `Player`, et deux cœurs mpv plus deux sessions de rapport sur le même compte n'ont pas de sens.
- **D9. Le lecteur est une surcouche du `Router`** (`router.player: PlayIntent?`), pas une `Route` de la pile. Retour ferme d'abord le dialogue, puis le lecteur, puis remonte la pile. Sur iPhone, c'est un `fullScreenCover` en paysage. La ligne `/play` du registre passe à `ported`.
- **D10. Verre du lecteur.** Le desktop utilise une carte noire à 75 % parce que sa WebView ne voit pas la vidéo. Ici, le menu, le panneau épisodes et Up Next utilisent `.flickGlass` teinté sombre (spec §4.5, « bonus »). Avec *Frosted glass* off, on revient au noir 75 % du desktop.
- **D11. Réglage *Resume*.** Le desktop le stocke mais ne s'en sert nulle part (`grep` : seul `Settings.tsx` le lit). Ici :
  - *Ask* = les deux boutons Resume et Start Over, ce que montre le desktop aujourd'hui ;
  - *Always resume* = le seul bouton Resume ;
  - *Always start over* = Play depuis 0, Resume restant dans le menu de l'élément.

  À confirmer par l'auteur, noté au registre.
- **D12. *Display resolution* et *Frame synchronisation*.** La spec §5 dit qu'ils sont remplacés sur Apple TV. Or *Display resolution* du desktop est la **limite d'image côté client** (`vf scale`, `lib/quality.ts`), pas un mode d'affichage. Ce réglage reste donc sur toutes les plateformes et dans le menu du lecteur. *Frame synchronisation* et *Motion smoothing* restent sur macOS, iPadOS et iOS, où mpv les applique. Sur tvOS, ils sont remplacés par *Match frame rate and dynamic range* (`video.matchDisplay`, désactivé par défaut). `AVDisplayCriteria` s'applique alors aux **deux** engins (API de fenêtre), avec une `CMVideoFormatDescription` bâtie depuis le flux décidé pour mpv.
- **D13. *Fullscreen on play*** : macOS seulement. Sur iPhone, iPad et tvOS, le lecteur est toujours plein écran ; sur iPhone, il force le paysage.
- **D14. Amplification sur AVPlayer** : indisponible. Les lignes *Volume Boost* / *Boost* du menu sont désactivées avec l'indice « Not available with the system player. », comme pour le bitstream. Le choix d'engin n'évite pas AVPlayer pour autant.
- **D15. PiP impossible.** Sur iOS et tvOS, quand mpv ne fait pas de PiP et que le fichier n'est pas éligible à AVPlayer, le bouton PiP est désactivé avec le libellé « Picture in Picture is not available for this file ». Jamais de transcodage pour l'obtenir. Sur macOS, le mini-lecteur fenêtré marche toujours, quel que soit l'engin.
- **D16. AirPlay sur tvOS** : pas de sélecteur. L'Apple TV est un récepteur, et `AVRoutePickerView` n'existe pas sur tvOS. Noté `adapted`.
- **D17. Polices de sous-titres.** On embarque les quatre polices `BUNDLED` du desktop (Inter, Roboto, Montserrat, Poppins), passées à mpv par `sub-fonts-dir`, avec leurs licences dans l'écran Licences. Liste proposée :
  - macOS : familles installées parmi les `CANDIDATES` de `lib/fonts.ts`, plus les embarquées ;
  - iOS / tvOS : embarquées, plus « Helvetica Neue ».
- **D18. Tests live.** Lecture seule par défaut. Le tour complet des rapports (`FLICK_LIVE_WRITE=1`) remet ensuite la position de reprise d'origine.
- **D19. Signature ad hoc pour la vérification du bac à sable macOS** (`CODE_SIGN_IDENTITY=-`, `DEVELOPMENT_TEAM=`, `ENABLE_HARDENED_RUNTIME=YES`). Seule façon de reproduire localement les plantages JIT de la spec §2 sans toucher au compte prêté. Jamais commitée.
- **D20. MPVKit épinglé `exact: "1.1.0-n9.0.2"`** : un tag de type pré-version, où `from:` est ambigu. Si le spike bute sur un blocage (pas de rendu, JIT exigé, sous-titres absents), on s'arrête et on en parle avec l'auteur avant d'aller plus loin, comme le veut la spec §7. Les autres moteurs (AetherEngine, VLCKit) ne sont pas à essayer de notre propre chef.
- **D21. Le « debug overlay *Advanced* »** est la page *Playback Info › Technical Details* du desktop : décision, étapes, mesures de l'engin, options appliquées. `advanced.showDebugOverlay` n'a pas d'interface dans le desktop et n'en reçoit pas ici.
- **D22. Pistes AVPlayer.** Un flux du serveur est associé à une `AVMediaSelectionOption` par son rang parmi les pistes du même type, puis par la langue en cas de doute. `Track.engineID` est l'index de l'option.

---

### Task 1 : Spike MPVKit (rendu, HDR, PiP, bac à sable)

**Files:**
- Modify: `Packages/FlickKit/Package.swift` (cibles `FlickPlayer` / `FlickPlayerTests`, dépendance MPVKit)
- Modify: `scripts/build-all.sh` (`DERIVED_DATA`, `SPM_DIR`)
- Create: `Packages/FlickKit/Sources/FlickPlayer/Spike/MPVSpikeView.swift` (`#if DEBUG`), `Sources/FlickPlayer/MPV/MPVMetalLayer.swift`
- Create: `scripts/make-sample-media.swift`
- Modify: `FlickSwift/FlickApp.swift` (argument de lancement `-FlickSpike <path>` en DEBUG)
- Modify: `docs/parity.md` (nouvelle section « Spike MPVKit »)

**Interfaces:**
- Produces : la cible `FlickPlayer`, qui dépend de `FlickCore` et de `.product(name: "MPVKit", package: "MPVKit")`. Le paquet est déclaré `.package(url: "https://github.com/mpvkit/MPVKit", exact: "1.1.0-n9.0.2")`. Le code importe `Libmpv`. Si le nom du module diffère dans cette version, le vérifier sur la démo du tag et le noter ici.
- Produces : `final class MPVMetalLayer: CAMetalLayer` (correctifs `drawableSize` > 1×1 et `wantsExtendedDynamicRangeContent` sur le fil principal, repris de la démo). La tâche 10 le réutilise.
- Produces : `scripts/make-sample-media.swift <outdir>`, qui écrit avec `AVAssetWriter` :
  - `sdr-h264.mp4` : 10 s, 1080p, AAC stéréo, un chapitre ;
  - `hdr10-hevc.mp4` : 10 s, HEVC Main10, `kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange`, BT.2020 / PQ dans `AVVideoColorPropertiesKey`.
- Produces : la section « Spike MPVKit » du registre, avec le tableau des résultats par plateforme (macOS, simulateur iOS, simulateur tvOS, et « appareil de l'auteur : à confirmer ») et la matrice de décision qui en découle (D1, D2).

- [ ] **Step 0 : Place disque.** Lancer `df -h /System/Volumes/Data` et `du -sh ~/Library/Developer/Xcode/DerivedData ~/Library/Caches/org.swift.swiftpm 2>/dev/null`. Il faut **au moins 15 Gio libres** : MPVKit pèse environ 430 Mio compressés pour les variantes LGPL et GPL réunies, et se décompresse deux fois, dans le cache SPM puis dans `SourcePackages`. En dessous, **s'arrêter** et montrer les chiffres à l'auteur. Ne rien supprimer soi-même.
- [ ] **Step 1 : Script de compilation.** `build-all.sh` ajoute `-derivedDataPath "$DERIVED_DATA"` et `-clonedSourcePackagesDirPath "$SPM_DIR"` quand ces variables sont définies. Sinon, comportement inchangé.
- [ ] **Step 2 : Dépendance.** Ajouter MPVKit et la cible `FlickPlayer` avec un `SmokeTests.moduleLinks` qui appelle `mpv_client_api_version()`. Lancer `scripts/test.sh --scratch-path "$SCRATCH/swiftpm" --filter FlickPlayerTests`. Attendu : PASS sur l'hôte macOS.
- [ ] **Step 3 : Média de test.** Lancer `swift scripts/make-sample-media.swift "$SCRATCH/media"`. Attendu : deux fichiers. `ffprobe` n'est pas requis : vérifier avec `AVURLAsset` dans le script même, qui affiche la fonction de transfert de chaque piste.
- [ ] **Step 4 : Rendu.** `MPVSpikeView` (`UIViewRepresentable` / `NSViewRepresentable`) place un `MPVMetalLayer`, crée mpv avec les options d'initialisation du desktop (`engine.rs` : `idle`, `keep-open`, `osc=no`, `config=no`, `ytdl=no`, `input-default-bindings=no`…), plus `vo=gpu-next`, `gpu-api=vulkan`, `gpu-context=moltenvk`, `hwdec=auto-safe` et **`load-scripts=no`**, puis lit le fichier passé par `-FlickSpike`. Compiler et lancer :
  - macOS : `xcodebuild … -destination 'platform=macOS' -derivedDataPath "$SCRATCH/dd" CODE_SIGNING_ALLOWED=NO`, puis lancer `Flick.app/Contents/MacOS/Flick -FlickSpike "$SCRATCH/media/sdr-h264.mp4"` ;
  - simulateur iPhone 17 Pro : copier le fichier dans le conteneur de données de l'app (`xcrun simctl get_app_container booted com.seoloon.flick data`), puis `xcrun simctl launch booted com.seoloon.flick -FlickSpike <chemin>`.

  Attendu : une image qui bouge, visible sur une capture (`screencapture`, `xcrun simctl io booted screenshot`). Si MoltenVK échoue sur le simulateur, essayer `gpu-api=opengl` et noter le résultat. Faire de même sur le simulateur tvOS.
- [ ] **Step 5 : Sondes**, notées au registre :
  - `hwdec-current` ;
  - `video-params/gamma` sur `hdr10-hevc.mp4`. Il doit valoir `pq` : cela valide la réconciliation sur MPVKit.
  - **HDR / EDR (macOS)** : `NSScreen.main?.maximumPotentialExtendedDynamicRangeColorComponentValue`, puis `target-colorspace-hint=yes` posé **avant** `loadfile`, puis `video-target-params`. On note si `target-trc=pq` est effectif, et si changer `target-colorspace-hint` à chaud marche (`colorspaceHintAtRuntime`).
  - **PiP** : la liste des `vo` disponibles (`option-info/vo/choices`), pour savoir s'il existe un `vo` à base d'`AVSampleBufferDisplayLayer`. Puis la faisabilité de la voie `vo=libmpv` (API de rendu) → `CVPixelBuffer` → `AVSampleBufferDisplayLayer` → `AVPictureInPictureController(contentSource:)`. **Spike limité à une demi-journée** : on note « faisable », « faisable mais en logiciel / trop lent pour la 4K » ou « non ». On ne met pas en production.
  - Filtres LGPL présents : `af-list` et `lavfi` pour `acompressor`, `loudnorm`, `alimiter`, `volume`, `scale` et l'encodeur `lavcac3enc`.
  - `mpv-version`.
- [ ] **Step 6 : Bac à sable et JIT (macOS).** Signature ad hoc (D19) avec `Flick.entitlements` (bac à sable, `network.client`) et `ENABLE_HARDENED_RUNTIME=YES`, **sans** entitlement JIT. Lire les deux fichiers. Attendu : aucun plantage. Si `Libluajit` plante malgré `load-scripts=no`, essayer toutes les options `load-*=no` (`load-stats-overlay`, `load-console`, `load-auto-profiles`, `load-select`, `load-commands`, `load-positioning`, `load-context-menu`). Si ça plante encore, **s'arrêter et en parler à l'auteur** (D20).
- [ ] **Step 7 : Licence.** Lancer `find "$SCRATCH/dd/Build/Products" -path '*Flick.app*' \( -iname '*GPL*' -o -iname '*smbclient*' \)`. Attendu : aucune sortie. Lancer `grep -rn "MPVKit-GPL" Packages FlickSwift.xcodeproj`. Attendu : aucune sortie.
- [ ] **Step 8 : Consigner.**
  - Écrire la section « Spike MPVKit » du registre : résultats, valeurs de `MPVAbilities` retenues par plateforme, et ce que l'auteur doit essayer sur l'Apple TV et l'iPhone (lancement `-FlickSpike` depuis Xcode avec **sa** signature, hors de ce dépôt), avec la matrice ci-dessous.
  - Les lignes `DESK/crates/mpv/src/render.rs (1 test)` passent à `adapted` (rendu par `wid` sur `CAMetalLayer`) ou restent pour la tâche 17 si la voie PiP « render API » est retenue.

  | Résultat du spike | HDR10 / HLG, écran HDR | Dolby Vision | PiP (iOS / tvOS) |
  |---|---|---|---|
  | mpv sort le HDR | mpv (EDR + `target-colorspace-hint`) | AVPlayer si éligible, sinon mpv (reshape) | — |
  | mpv ne sort pas le HDR | AVPlayer si éligible, sinon tone mapping mpv | idem | — |
  | mpv fait le PiP | — | — | mpv |
  | mpv ne fait pas le PiP | — | — | AVPlayer à la même position si éligible, sinon indisponible (D15) |

- [ ] **Step 9 : Vérifier.** Lancer `DERIVED_DATA="$SCRATCH/dd" SPM_DIR="$SCRATCH/spm" scripts/build-all.sh`. Attendu : `** BUILD SUCCEEDED **` ×3.
- [ ] **Step 10 : Commit.** `spike(player): MPVKit renders on macOS and simulators; HDR, PiP and sandbox findings`.

### Task 2 : Registre de parité, part du chantier 2

**Files:**
- Modify: `docs/parity.md`

- [ ] **Step 1 : Lire le desktop et compléter le registre** (spec §6.1). Ajouter une ligne pour :
  - chaque comportement de `ui/src/features/player/PlayerView.tsx` : masquage à 3,5 s, ±10 s, poster avant la première image, spinner, Skip Intro / Recap / Credits, Skip de preroll, Up Next et compte à rebours, épisode précédent / suivant, `EndsAt`, info-bulle de chapitre, repères sur la barre, écran d'erreur, double-clic plein écran, modèle télécommande ;
  - chaque page de `PlayerMenu.tsx` : Audio + Boost, Subtitles, Video, Display resolution, Network limit, Playback Info + Technical Details ;
  - `store.ts` (interpolation, recul périmé ignoré) ;
  - les quatre lignes du tableau §9.4 d'`ARCHITECTURE.md` ;
  - le tableau §5, ligne par ligne ;
  - la table de vérité §6.3 ;
  - les puces de `DESIGN_SYSTEM.md › Lecteur` ;
  - les fichiers sans tests : `crates/playback/src/{lib,profile,reasons,tracks}.rs`, `crates/player/src/{lib,engine,session,state}.rs`, `crates/mpv/src/{handle,event,sys,error}.rs`, `crates/core/src/{playback,capabilities}.rs`, `crates/capabilities/src/lib.rs`, `crates/providers/{jellyfin,plex}/src/playback.rs` ;
  - `crates/capabilities/src/windows/*` et `crates/player/src/presenter/windows.rs` en `dropped (Windows)`.

  Lignes nouvelles venues de la spec : *Playback › Player engine*, *Video & HDR › Match frame rate and dynamic range* (tvOS), « choix d'engin » (§4.2), « mini-lecteur fenêtré macOS ». Corriger les raisons `adapted` des lignes 299, 300, 274 et 275 selon D11, D12 et D13.
- [ ] **Step 2 : Vérifier.** Lancer `grep -c "| 2 |" docs/parity.md`, avant et après. Le nombre augmente, et chaque fichier de `ui/src/features/player/` et `crates/{playback,player,capabilities,mpv}/src/` apparaît au moins une fois (`grep -c`).
- [ ] **Step 3 : Commit.** `docs: parity ledger, chantier 2 inventory`.

### Task 3 : FlickCore, types de lecture et de capacités, `PlaybackProvider`

**Files:**
- Create: `Sources/FlickCore/{Playback,Capabilities,PlaybackProvider}.swift`
- Modify: `Sources/FlickCore/{ClientProfile,Codes}.swift`, `Sources/FlickTestSupport/FakeProvider.swift`
- Test: `Tests/FlickCoreTests/{PlaybackTests,CapabilitiesTests}.swift`

Porte `DESK/crates/core/src/{playback,capabilities}.rs`.

**Interfaces:**
- Produces (Playback.swift) :
  - `ServerPolicy { directPlayAllowed, directStreamAllowed, transcodeAllowed: Bool; serverReasons: [String] }` et `static let permissive` ;
  - `SourceOffer { source: MediaSource; policy: ServerPolicy }` ;
  - `PlaybackInfo { item: ItemRef; offers: [SourceOffer]; playSessionID: String? }` ;
  - `enum DeliveryRequest { case direct; case remux(container: String); case transcode(video: VideoCodec?, audio: AudioCodec?, maxBitrate: Int?, maxWidth: Int?, audioChannels: Int?, burnSubtitle: Int?) }`, en JSON `type` comme le desktop ;
  - `StreamRequest { item; sourceID; playSessionID; delivery; audioIndex: Int?; subtitleIndex: Int?; startMs: Int }` ;
  - `StreamTarget { url: URL; headers: [String: String]; tokenizedURL: URL; externalSubtitles: [ExternalSubtitle] }` (D6) ;
  - `ExternalSubtitle { streamIndex: Int; url: URL; title: String?; language: String? }` ;
  - `enum PlaybackState { playing, paused, buffering, stopped }`, `enum ReportKind { start, progress, stop }`, `enum DeliveryKind { directPlay, directStream, transcode }` ;
  - `PlaybackReport { kind, item, sourceID, playSessionID, state, positionMs, durationMs: Int?, delivery, audioIndex, subtitleIndex, volume: Int, muted }` ;
  - `enum StrategyLabel { directPlay, directStream, localDecode, serverTranscode }` ;
  - `enum VideoOutputPlan { case sdr; hdrPassthrough(format:); toneMapToSDR(reason:); dolbyVisionReshape(output:); serverDetermined }`, JSON `mode` = `sdr`, `hdrPassthrough`, `toneMapToSdr`… ;
  - `enum AudioOutputPlan { case bitstream(format: BitstreamFormat, device: String, reencoded: Bool); pcm(sourceChannels:outputChannels:downmix:spatialLost:); serverDetermined; none }` ;
  - `enum SubtitlePlan { case none; local(index: Int, external: Bool); burnIn(index: Int) }` ;
  - `enum ReasonSeverity { info, degraded, blocking }`, `DecisionReason { code: String; severity; message: String }` ;
  - `enum EngineKind: String { mpv, native }` ;
  - `PlaybackDecision { label, sourceID, delivery, videoStream: Int?, audioStream: Int?, video, audio, subtitles, hardwareDecode: Bool?, engine: EngineKind, reasons: [DecisionReason] }`.
- Produces (Capabilities.swift), avec les ajouts Apple marqués ✚ :
  - `CapabilityReport { system, displays, audio, video, probedAt: Date, notes }` avec `primaryDisplay`, `display(_ id:)` ;
  - `SystemCapabilities` ;
  - `enum OSKind { macOS, iOS, tvOS, other }` ✚ (avec `static var current`) ;
  - `GpuInfo`, `GpuVendor.fromPCIID(_:)` ;
  - `enum HDRState { unsupported; supportedButOff; active(maxLuminance:minLuminance:maxFullFrameLuminance:); unknown(reason:) }` avec `isActive` ;
  - `DisplayCapabilities` avec ✚ `dolbyVision: Bool?` et ✚ `switchesToHDR: Bool` (tvOS : la TV passe en HDR par `AVDisplayCriteria`), plus `Rect.contains` ;
  - `AudioCapabilities` avec `device(_:)` et `defaultOutput` ;
  - `enum AudioConnection` avec ✚ `airPlay` ;
  - `enum PassthroughProbe { probed(formats:); notSupportedByPlatform(reason:); notProbed(reason:) }` avec `supports(_:)` ;
  - `AudioDevice` avec `mpvName: String?` et ✚ `nativeMultichannel: Bool?` (AVAudioSession : la route accepte le multicanal) ;
  - `VideoCapabilities.hwDecoder(_:bitDepth:)`, `HardwareDecoder`.
- Produces (PlaybackProvider.swift) :

```swift
public protocol PlaybackProvider: MediaProvider {
    func playbackInfo(_ id: ItemRef, profile: ClientProfile) async throws -> PlaybackInfo
    func stream(_ request: StreamRequest) async throws -> StreamTarget
    func report(_ report: PlaybackReport) async throws
    func markers(_ id: ItemRef) async throws -> [Marker]
    func prerolls(_ id: ItemRef) async throws -> [ItemRef]              // défaut : []
    func subtitleFile(_ item: ItemRef, sourceID: String, index: Int) async -> URL?   // défaut : nil
}
```

- Produces : `FakeProvider: PlaybackProvider`, configurable (`playbackInfo`, `stream`, `markers`, `prerolls`, erreur, délai), qui enregistre les `PlaybackReport` reçus (`reports: [PlaybackReport]`).
- `Codes` : réutiliser `playNoVersion`, `playBlocked`, `plrMedia`… ; ajouter `plrNative` (`FLK-PLR-007`, « The system player could not open the stream. ») et `plrPiPUnavailable` (`FLK-PLR-008`).

- [ ] **Step 1 : Tests.**
  - `deliveryRequestJSONMatchesTheDesktop` : `{"type":"transcode","video":"hevc",…}` en aller-retour ;
  - `videoPlanJSONUsesTheModeTag` ;
  - `hdrStateIsActiveOnlyForActive` ;
  - `passthroughProbeSupportsOnlyProbedFormats` ;
  - `primaryDisplayFallsBackToTheFirst` ;
  - `rectContainsIsHalfOpen` ;
  - `gpuVendorFromPCIID` (tableau de `capabilities.rs`).
- [ ] **Step 2 : Vérifier l'échec.** Lancer `scripts/test.sh --scratch-path "$SCRATCH/swiftpm" --filter FlickCoreTests`. Attendu : FAIL (compilation).
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Attendu : PASS, tous les anciens tests compris.
- [ ] **Step 5 : Commit.** `feat(core): playback and capability model, PlaybackProvider`.

### Task 4 : FlickPlayback, le moteur de décision (port)

**Files:**
- Modify: `Package.swift` (cibles `FlickPlayback` et `FlickPlaybackTests`, dépendant de `FlickCore` seulement)
- Create: `Sources/FlickPlayback/{Decide,ReasonCode,TrackSelection,ClientProfiles,DecisionInput}.swift`
- Test: `Tests/FlickPlaybackTests/{DecideTests,Fixtures}.swift`

Porte `DESK/crates/playback/src/{lib,profile,reasons,tracks}.rs`.

**Interfaces:**
- Produces : `enum ReasonCode`, avec toutes les constantes de `reasons.rs` (`directPlay = "direct-play"`…) et celles de l'étape d'engin (tâche 5).
- Produces : `enum TrackRequest { case auto, off, index(Int) }` (JSON `{type, index}`) et `enum TrackSelection` avec :
  - `sameLanguage(_:_:)` ;
  - `selectAudio(_ source:request:languages:original:) -> AudioStream?` ;
  - `isPartial(_:)` ;
  - `selectSubtitle(_:request:prefs:audio:) -> SubtitleStream?`.
- Produces : `enum ClientProfiles` avec `static let containers` (la liste du desktop) et `static func make(caps:settings:) -> ClientProfile`. Le nom est `"Flick (MPVKit)"`, le reste comme le desktop (8 canaux, 7680×4320, `caps.video.softwareCodecs`).
- Produces :
  - `struct MPVAbilities: Hashable, Sendable { var hdrOutput, pictureInPicture, colorspaceHintAtRuntime: Bool; static func current(_ os: OSKind) -> MPVAbilities }`, avec les valeurs du spike ;
  - `enum PlaybackPurpose { local, pictureInPicture, airPlay }` ;
  - `struct EngineContext { choice: PlayerEngineChoice; mpv: MPVAbilities; purpose: PlaybackPurpose; static let desktopParity }`. Avec `desktopParity`, l'étape d'engin n'ajoute rien : engin `.mpv`, aucune raison.
- Produces : `struct DecisionInput { offer; caps; displayID: String?; settings; audio: TrackRequest; subtitle: TrackRequest; originalLanguage: String?; engine: EngineContext }`.
- Produces : `struct Unplayable: Error { reasons; var message }`. Message exact : `"This title cannot be played with the current settings: <blocking reasons joined by "; ">."`.
- Produces : `enum DecisionEngine { static func decide(_ input: DecisionInput) throws(Unplayable) -> PlaybackDecision }`. Mêmes étapes que `decide` : décodabilité, livraison, sorties vidéo / audio, sous-titres, étiquette. Ajout de D5 : sur l'engin mpv, quand `!engine.mpv.hdrOutput`, le passthrough HDR devient un tone mapping avec la raison `hdr-tonemap`, « mpv cannot output HDR on this device ». Ce cas ne se produit jamais avec `desktopParity`, qui suppose `hdrOutput = true`.

- [ ] **Step 1 : Tests.** Porter les **27** `#[test]` de `DESK/crates/playback/src/tests.rs`, avec les mêmes fixtures (`display`, `device`, `hw`, `caps`, `video`, `audio`, `subtitle`, `offer`, `run`, `has`, `passthroughOn`) et `engine: .desktopParity`. Ce sont :
  - `originalAudioFollowsTheLanguageTheTitleWasMadeIn` ;
  - `h264StereoIsPlainDirectPlayOnGPU` ;
  - `hdr10OnHDRDisplayIsPassthrough` ;
  - `hdr10WithOSHDROffIsTonemappedAndSaysWhy` ;
  - `forceSDRSettingWinsOverHDRDisplay` ;
  - `dolbyVisionIsNeverClaimedAsDolbyVisionOutput` ;
  - `dolbyVisionFELIsReportedAsIgnored` ;
  - `truehdAtmosBitstreamsWhenTheReceiverAcceptsIt` ;
  - `truehdAtmosOnSPDIFDecodesAndDeclaresAtmosLost` ;
  - `eac3IsNotForcedOntoSPDIF` ;
  - `dtsHDFallsBackToDTSCoreWhenOnlyDTSIsAccepted` ;
  - `ac3ReencodeCarriesSurroundOverSPDIFAndSaysItIsLossy` ;
  - `passthroughRespectsUserFormatSelection` ;
  - `surroundIsKeptOnSurroundDevicesAndDownmixedOnStereo` ;
  - `channelOverrideBeatsOSLayout` ;
  - `missingGPUDecoderIsCPUDecodeNotTranscodeByDefault` ;
  - `transcodePolicyForHeavyCPUDecodeIsOptIn` ;
  - `unknownCodecRequiresTranscode` ;
  - `unplayableWhenTranscodeDisabled` ;
  - `serverRefusingDirectPlayGetsRemuxThenTranscode` ;
  - `bitrateLimitTriggersCappedTranscode` ;
  - `pgsIsRenderedLocallyInDirectPlayButBurnedWhenTranscoding` ;
  - `audioLanguagePreferencePicksRichestTrack` ;
  - `smartSubtitlesShowForcedOnlyWhenAudioIsUnderstood` ;
  - `fullSubtitlesSkipTracksTitledForcedEvenWithoutTheFlag` ;
  - `unknownPlatformCapabilitiesStayConservative` ;
  - `clientProfileNeverLimitsToBrowserCodecs`.

  Ajouter `mpvWithoutHDROutputTonemapsAndSaysWhy` et `unplayableMessageListsOnlyBlockingReasons`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `scripts/test.sh --scratch-path "$SCRATCH/swiftpm" --filter FlickPlaybackTests`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.** Les messages des raisons sont ceux du desktop, mot pour mot. `mbps` est formaté avec une décimale. `maxWidthForBitrate` existe déjà dans `Settings.swift`.
- [ ] **Step 4 : Vérifier.** Attendu : PASS, 29 tests.
- [ ] **Step 5 : Commit.** `feat(playback): decision engine ported with its 27 scenarios`. Registre : `crates/playback/src/tests.rs (27 tests)` et les fichiers de `crates/playback` → `ported`.

### Task 5 : FlickPlayback, l'étape de choix d'engin et AirPlay

**Files:**
- Create: `Sources/FlickPlayback/{EngineChoice,NativeEligibility}.swift`
- Test: `Tests/FlickPlaybackTests/EngineChoiceTests.swift`

**Interfaces:**
- Produces : `enum NativeEligibility { static func check(source: MediaSource, decision: PlaybackDecision) -> Result<Void, NativeIneligible> }`, avec `struct NativeIneligible { message: String }` (par exemple « DTS audio is not supported by the system player »). Règles de D3.
- Produces : une étape 8 dans `decide`, après l'étiquette, sauf avec `desktopParity`. Elle fixe `decision.engine` et ajoute **une** raison :
  - `engine-mpv` (info) ;
  - `engine-always-mpv` ;
  - `engine-native-dv` ;
  - `engine-native-hdr` ;
  - `engine-native-atmos` ;
  - `engine-native-pip` ;
  - `engine-native-airplay` ;
  - `engine-native-ineligible`, quand AVPlayer aurait apporté quelque chose mais que le fichier n'est pas éligible : « Dolby Vision in MKV: played by mpv (reshaped, not sent as Dolby Vision) ».
- Sur l'engin `.native` :
  - DV → `.hdrPassthrough(format: "Dolby Vision")`, seulement quand `display.dolbyVision == true` et que l'écran est HDR actif, ou `switchesToHDR` avec `matchDisplay` (D12). Sinon tone mapping système, avec la raison ;
  - E-AC3 JOC → `.bitstream(format: .eac3, device: <route>, reencoded: false)` ;
  - le reste suit le plan déjà calculé.
- `purpose == .airPlay` :
  - éligible → `delivery` inchangé ;
  - sinon `delivery` devient `.remux(container: "hls")` ou `.transcode(video: .h264?, audio: .aac?, …, burnSubtitle: <sous-titre choisi>)`, selon D7, avec la raison `airplay-server-hls` (*Degraded*).

  C'est le **seul** chemin où l'étape d'engin modifie la livraison.

- [ ] **Step 1 : Tests.**
  - `alwaysMPVNeverPicksTheNativePlayerForLocalPlayback` ;
  - `plainH264MP4StaysOnMPVWhenNothingIsGained` ;
  - `dolbyVisionMP4OnADolbyVisionDisplayGoesNative` ;
  - `dolbyVisionMKVStaysOnMPVAndSaysWhy` ;
  - `hdr10MP4GoesNativeOnlyWhenMPVCannotOutputHDR`, paramétré sur `MPVAbilities` : les deux issues du spike ;
  - `eac3AtmosGoesNativeOnAMultichannelRoute` ;
  - `avPlayerIneligibleFilesStayOnMPVAndSayWhy`, paramétré : DTS dans un MP4, VC-1, PGS choisi, ASS choisi, SRT externe choisi ;
  - `pipRequestGoesNativeOnlyWhenMPVCannotPiP` ;
  - `pipRequestOnAnIneligibleFileKeepsMPVAndNeverTranscodes` ;
  - `airPlayRouteForcesNativeEvenWithAlwaysMPV` ;
  - `airPlayIneligibleFileAsksTheServerForHLSAndSaysSo` ;
  - `airPlayBurnsTheChosenSubtitle` ;
  - `engineStepNeverChangesTheDeliveryOutsideAirPlay` : sur tous les scénarios de la tâche 4 relancés avec `.automatic`, `delivery` égale celle obtenue avec `desktopParity` ;
  - `matchDisplayLetsTheNativePlayerSwitchTheTVToHDR`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `… --filter EngineChoiceTests`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** `… --filter FlickPlaybackTests` : PASS.
- [ ] **Step 5 : Commit.** `feat(playback): engine choice step and AirPlay delivery, each with its reason`.

### Task 6 : Provider Jellyfin, lecture

**Files:**
- Create: `Sources/FlickProviders/Jellyfin/JellyfinPlayback.swift`
- Modify: `JellyfinDTO.swift` (`PlaybackInfoRequest`, `PlaybackInfoResponse`, `PlaybackProgressInfo`), `JellyfinProvider.swift` (conformité `PlaybackProvider`)
- Create: `Tests/FlickProvidersTests/Fixtures/jellyfin/playback-info-*.json` (direct play, refus avec `TranscodeReasons`, `ErrorCode: NotAllowed`, réponse de transcodage avec `TranscodingUrl`)
- Test: `Tests/FlickProvidersTests/JellyfinPlaybackTests.swift`, `JellyfinLiveTests.swift`

Porte `DESK/crates/providers/jellyfin/src/playback.rs` et les méthodes `markers`, `prerolls`, `subtitle_file` et `report` de `provider.rs`. `markers` et `prerolls` existent déjà : ils passent dans la conformité au protocole.

**Interfaces:**
- Consumes : `JellyfinDeviceProfile.make(_:)`, `HTTPClient`, `JellyfinIdentity.header(token:)`.
- Produces : `extension JellyfinProvider: PlaybackProvider`, avec :
  - `playbackInfo` : `POST Items/{id}/PlaybackInfo?userId=`, corps du desktop. `ErrorCode NotAllowed` → `.forbidden(authPlaybackDenied)`, tout autre code → `.playback(playRefused)` ;
  - `stream` :
    - `direct` : `Videos/{id}/stream?static=true&mediaSourceId=…&PlaySessionId=…`, en-tête `Authorization`, `tokenizedURL` avec `api_key`. Les sous-titres externes ont pour URL `deliveryPath`, sinon `Videos/{id}/{source}/Subtitles/{index}/0/Stream.srt` ;
    - `remux` / `transcode` : renégociation avec `transcodeProfile`, l'équivalent Swift de `transcode_profile`, conteneur `ts`. Si `TranscodingUrl` manque → `playNoStream`, avec le message du desktop ;
  - `report` : `Sessions/Playing`, `…/Progress` ou `…/Stopped`, ticks = ms × 10 000, `EventName` `timeupdate` ou `pause`, `SubtitleStreamIndex` à -1 quand il n'y a pas de sous-titre ;
  - `subtitleFile`.

- [ ] **Step 1 : Tests** (StubURLProtocol) :
  - `playbackInfoPostsTheDeviceProfileAndMapsThePolicy` ;
  - `notAllowedIsPlaybackDenied` ;
  - `otherErrorCodesAreRefusedWithTheCode` ;
  - `directStreamIsStaticWithSourceAndSessionAndNoTokenInTheURL` ;
  - `tokenizedURLAddsApiKey` ;
  - `externalSubtitlesUseTheDeliveryPathOrStreamSrt` ;
  - `transcodeRenegotiatesWithoutDirectPlayAndUsesTranscodingUrl` (vérifie `AllowVideoStreamCopy`, `StartTimeTicks`, `SubtitleStreamIndex`) ;
  - `missingTranscodingUrlIsNoStream` ;
  - `reportsHitTheRightEndpointWithTicks` ;
  - `prerollsExcludeTheTitleItself`.

  Live (`JellyfinLiveTests`) :
  - `livePlaybackInfoAndDirectStream`, lecture seule : le premier film de la première bibliothèque donne au moins une offre, et un `GET` borné (`Range: bytes=0-1023`) sur l'URL renvoie 206 ;
  - `liveReportRoundTrip`, seulement avec `FLICK_LIVE_WRITE=1` : Start, Progress, Stop, puis Stop à la position d'origine (D18).
- [ ] **Step 2 : Vérifier l'échec.** Lancer `… --filter JellyfinPlayback`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Les tests unitaires passent. Puis lancer `scripts/test.sh --scratch-path "$SCRATCH/swiftpm" --filter JellyfinLiveTests`. Attendu : PASS contre Seoflix.
- [ ] **Step 5 : Commit.** `feat(providers): Jellyfin playback negotiation, streams and reports`. Registre : la ligne `jellyfin/tests/live.rs` reçoit la partie lecture.

### Task 7 : Provider Plex, lecture

**Files:**
- Create: `Sources/FlickProviders/Plex/PlexPlayback.swift`
- Modify: `PlexDTO.swift` (`PlexDecision`), `PlexProvider.swift` (conformité)
- Create: `Tests/FlickProvidersTests/Fixtures/plex/decision-*.json`
- Test: `Tests/FlickProvidersTests/PlexPlaybackTests.swift`

Porte `DESK/crates/providers/plex/src/playback.rs`.

**Interfaces:**
- Produces : `PlexPlayback.profileExtra(_ p: ClientProfile) -> String`.
- Produces : `extension PlexProvider: PlaybackProvider`, avec :
  - `playbackInfo` : une décision par média (`video/:/transcode/universal/decision`). Code 1000 = direct play. Codes `2000..<3000` ou `>= 4000` = bloqué. `unauthorized` / `forbidden` remontent. Toute autre erreur donne une politique permissive avec la raison `decision endpoint unavailable: …`. `playSessionID` est un UUID neuf ;
  - `stream` :
    - `direct` : `part.key`, avec les sous-titres externes par `key` (index `10_000 + id` quand l'index manque) ;
    - `remux` / `transcode` : `PUT library/parts/{id}` avec `audioStreamID` / `subtitleStreamID` (`0` = aucun), puis `start.m3u8` avec les paramètres du desktop (`videoResolution = w×(w*9/16)`, `maxVideoBitrate` en kb/s, `subtitles=burn|auto`). Version introuvable → `.notFound(playVersionGone)` ;
  - `report` : `GET :/timeline` avec `state` = `stopped`, `paused`, `buffering` ou `playing`, selon la table du desktop ;
  - `tokenizedURL` avec `X-Plex-Token`.

- [ ] **Step 1 : Tests.**
  - Porter `profile_extra_declares_hd_audio_and_channels` → `profileExtraDeclaresHDAudioAndChannels` ;
  - `decision1000IsDirectPlay` ;
  - `blockedDecisionCodesForbidStreamAndTranscode` ;
  - `decisionEndpointFailureIsPermissiveWithAReason` ;
  - `unauthorizedDecisionFails` ;
  - `directPlayUsesThePartKeyAndExternalSubtitleKeys` ;
  - `transcodePersistsStreamSelectionThenStartsHLS` ;
  - `versionGoneIsNotFound` ;
  - `timelineStateMapping` ;
  - `tokenizedURLAddsXPlexToken`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `… --filter PlexPlayback`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Attendu : PASS. Lancer `PlexLiveTests` s'il y a un `FLICK_PLEX_URL`.
- [ ] **Step 5 : Commit.** `feat(providers): Plex decision, universal transcoder and timeline`. Registre : `plex/src/playback.rs (1 test)` → `ported`.

### Task 8 : FlickCapabilities

**Files:**
- Modify: `Package.swift` (cibles `FlickCapabilities` et `FlickCapabilitiesTests`, dépendant de `FlickCore`)
- Create: `Sources/FlickCapabilities/{CapabilityManager,SystemProbe,VideoProbe,DisplayProbe,AudioProbe+macOS,AudioProbe+AVAudioSession}.swift`
- Test: `Tests/FlickCapabilitiesTests/*.swift`

Porte `DESK/crates/capabilities/src/{lib.rs,macos/*}`. La partie iOS / tvOS est nouvelle.

**Interfaces:**
- Produces : `actor CapabilityManager`, avec `init(probe: @Sendable () async -> CapabilityReport = Probes.all)`, `report() async -> CapabilityReport` (sonde au premier appel, puis cache) et `refresh() async -> CapabilityReport`. Il se rafraîchit seul sur `AVAudioSession.routeChangeNotification`, `NSApplication.didChangeScreenParametersNotification` et `UIScreen` connecté / déconnecté.
- Produces : `Probes.softwareVideoCodecs`, la liste `SOFTWARE_VIDEO_CODECS` du desktop, que la tâche 10 vérifie contre `decoder-list` de mpv.
- Produces : `VideoProbe.probe(notes:)` : `VTIsHardwareDecodeSupported` pour `avc1`, `hvc1`, `av01` et `vp09` ; HEVC Main10 ajouté sur Apple silicon et sur tous les appareils iOS / tvOS 26.
- Produces : `DisplayProbe` :
  - macOS : `NSScreen` (EDR → `hdrStateFromEDRHeadroom`, id = `CGDirectDisplayID` en chaîne), **sans** le stop-gap (D5) ;
  - iOS : `UIScreen.main.potentialEDRHeadroom` et `AVPlayer.eligibleForHDRPlayback` ;
  - tvOS : `eligibleForHDRPlayback` → `switchesToHDR`, l'état courant par l'en-tête EDR de l'écran ;
  - `dolbyVision` par l'API disponible dans le SDK 26 (`AVPlayer.availableHDRModes`, si elle n'est pas retirée). Sinon `nil`, avec une note.
- Produces : `AudioProbe` :
  - macOS : CoreAudio, porté ligne à ligne. `mpvName = "coreaudio/<uid>"`, et `formatsFromRates(_:)` ;
  - iOS / tvOS : `AVAudioSession.currentRoute.outputs` donne un `AudioDevice` par port, avec `connection` tirée de `portType` (HDMI, AirPlay, Bluetooth, intégré), `channels = maximumOutputNumberOfChannels`, `passthrough = .notSupportedByPlatform("mpv cannot bitstream on iOS and tvOS")` et `nativeMultichannel = supportsMultichannelContent`.
- Règle d'honnêteté du desktop : une sonde qui ne peut pas tourner donne `unknown` ou `notProbed` avec une raison.

- [ ] **Step 1 : Tests.** Porter les 10 tests de `macos/{audio,mod,video}.rs` :
  - `theDefaultOutputIsOneOfTheListedDevices` (macOS) ;
  - `noDigitalFormatMeansNoBitstream` ;
  - `aDigitalFormatGivesAC3AndDTS` ;
  - `a192kHzDigitalFormatAddsEAC3ButNeverHBRCodecs` ;
  - `transportTypesMapToConnections` ;
  - `headroomAboveOneMeansActiveEDR` ;
  - `headroomAtOneMeansSupportedButOff` ;
  - `screens_use_the_monitor_ids_tao_reports`, qui devient `screenIDsAreDisplayIDs` (ligne `adapted` : plus de `tao`) ;
  - `fourccIsBigEndianASCII` ;
  - `everyMacDecodesH264InHardware`.

  Ajouter :
  - `routePortTypesMapToConnections` ;
  - `iOSAudioNeverClaimsBitstreamThroughMPV` ;
  - `managerProbesOnceThenServesTheCache` ;
  - `refreshReplacesTheCache`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `… --filter FlickCapabilitiesTests`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.** Les sondes AppKit / UIKit tournent sur le `MainActor`. Le manager les appelle avec `await MainActor.run`, et non avec le `unsafe` du desktop.
- [ ] **Step 4 : Vérifier.** Tests : PASS. Puis `build-all.sh` : ×3 SUCCEEDED.
- [ ] **Step 5 : Commit.** `feat(capabilities): Apple probes for displays, decoders and audio routes`. Registre : commande `capabilities` et les 3 lignes de tests → `ported` / `adapted`.

### Task 9 : FlickPlayer, les parties pures (engin, pistes, réconciliation, options)

**Files:**
- Modify: `Package.swift` (`FlickPlayer` dépend aussi de `FlickPlayback` et `FlickCapabilities`)
- Create: `Sources/FlickPlayer/{PlayerEngine,EngineEvent,PlayerCommand,PlayerState,Track,Reconcile}.swift`, `Sources/FlickPlayer/MPV/{MPVNode,MPVTracks,MPVOptions}.swift`
- Test: `Tests/FlickPlayerTests/{MPVNodeTests,MPVTracksTests,ReconcileTests,MPVOptionsTests}.swift`

Porte `DESK/crates/player/src/{options,reconcile,tracks,state}.rs`, `crates/mpv/src/node.rs`, et les types de `lib.rs`.

**Interfaces:**
- Produces :

```swift
@MainActor public protocol PlayerEngine: AnyObject {
    var kind: EngineKind { get }
    var events: AsyncStream<EngineEvent> { get }
    var videoLayer: CALayer { get }                       // posée par PlayerSurface (tâche 14)
    var pictureInPicture: PictureInPictureSource? { get } // nil = pas de PiP par cet engin
    func load(_ load: EngineLoad) throws(FlickError)
    func send(_ command: PlayerCommand) throws(FlickError)
    func apply(settings: Settings, playing: AudioOutputPlan?, pip: Bool)
    func stats() -> LiveStats
    func liveTiming() -> LiveTiming?
    func stop()
    func shutdown()
}
public struct EngineLoad: Sendable { var target: StreamTarget; var startMs: Int; var decision: PlaybackDecision; var settings: Settings; var display: DisplayCapabilities?; var device: AudioDevice? }
@MainActor public protocol EngineFactory { func make(_ kind: EngineKind) throws(FlickError) -> any PlayerEngine }
```

- Produces :
  - `enum EngineEvent: Sendable`, avec les cas `position(ms:)`, `duration(ms:)`, `buffered(ms:)`, `paused(Bool)`, `buffering(Bool)`, `endReached`, `tracks([Track])`, `chapters([Chapter])`, `volume(Double)`, `muted(Bool)`, `fileLoaded`, `playbackRestart`, `videoReconfig(gamma: String)`, `hwdec(String)`, `audioOutputFailed(String)`, `endFileError(String?)`, `shutdown` ;
  - `enum PlayerCommand`, les cas de `lib.rs`, avec `selectTrack(TrackType, engineID: Int?)` ;
  - `enum Phase`, `struct Chapter`, `struct PlayerSnapshot` (dont `appliedOptions: [AppliedOption]`), `struct LiveTiming` ;
  - `struct LiveStats` neutre vis-à-vis de l'engin : `hwdec`, `videoIn/videoOut: VideoParams?` (`width`, `height`, `pixelFormat`, `primaries`, `gamma`), `audioIn/audioOut: AudioParams?` (`format`, `channels`, `sampleRate`), `currentAO`, `containerFPS`, `displayFPS`, `droppedFrames`, `decoderDroppedFrames`, `avsync`, `videoBitrate`, `audioBitrate` ;
  - `enum TrackType: String { video, audio, sub }`, avec `mpvProperty`. `struct Track`, avec les champs de `tracks.rs` et `engineID` à la place de `mpv_id` ;
  - `enum MPVNode: Hashable, Sendable { string, flag, int64, double, array, map, none }`, avec `path(_:)`, `asString`, `asInt`, `asDouble` et `asBool` ;
  - `enum MPVTracks` avec `parse(_ node: MPVNode) -> [Track]` et `engineID(in:kind:streamIndex:externalURL:) -> Int?` ;
  - `enum Reconcile`, avec `isHDRTransfer(_:)`, `video(decision:observedGamma:display:settings:)`, `hwdec(decision:current:)` et `bitstreamFailed(decision:)`. Messages et codes du desktop ;
  - `enum MPVOptions`, avec :
    - `typealias PropertyList = [(name: String, value: MPVNode)]` et `static let pipSubtitleScale = 2.2` ;
    - `initOptions(extra: [MPVOption], fontsDir: URL?) -> [(String, String)]` : les options de `engine.rs`, plus `vo=gpu-next`, `gpu-api=vulkan` (ou la valeur du spike), `gpu-context=moltenvk`, `load-scripts=no` et les `load-*=no` du spike, `audio-client-name=Flick` ;
    - `base(_ settings:)`, `live(_:playing:)`, `decision(_:settings:display:device:)`, `videoTarget(_:display:)` et `audioFilter(for:settings:)`.

    Police par défaut : « Helvetica Neue » sur toutes les plateformes Apple.

- [ ] **Step 1 : Tests.** Porter :
  - les 10 tests d'`options.rs` : `bitstreamSetsExactlyOneSPDIFFormatAndDevice` (nom d'appareil `coreaudio/x`), `pcmClearsSPDIFAndPinsLayout`, `hdrPassthroughSignalsPQWithDisplayPeak`, `tonemapNeverSignalsHDREvenOnHDRDisplay`, `subtitleBackgroundUsesAlphaPrefixedColour`, `displayLimitScalesDownOnlyBelowTheTopSetting`, `emptySubtitleFontUsesPlatformDefault`, `volumeBoostAddsGainAndLimiterOnlyWhenEnabled` (`"lavfi=[volume=6.02dB,alimiter=limit=0.97:level=0]"`), `liveSettingsKeepTheListenersVolumeAndTheBitstreamUnfiltered`, `untouchedBitstreamIsNeverFiltered` ;
  - les 4 de `reconcile.rs` : `sdrMetadataButPQStreamIsCorrectedToTonemap`, `sdrMetadataButPQStreamOnHDRDisplayBecomesPassthrough`, `consistentMetadataNeedsNoCorrection`, `hwdecAndBitstreamFallbacksAreReported` ;
  - celui de `tracks.rs` : `mapsContainerIndexesAndExternalURLs` ;
  - le `pathLookup` de `node.rs`. `roundtripThroughCRepresentation` arrive avec la tâche 10, qui convertit vers `mpv_node`.

  Ajouter `initOptionsNeverLoadScriptsOrUserConfig`, `extraMPVOptionsComeLastSoTheyWin` et `fontsDirComesBeforeTheUsersOptions`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `… --filter "MPVNodeTests|MPVTracksTests|ReconcileTests|MPVOptionsTests"`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Attendu : PASS.
- [ ] **Step 5 : Commit.** `feat(player): engine contract, tracks, reconciliation and mpv options`.

### Task 10 : `MPVEngine` (MPVKit)

**Files:**
- Create: `Sources/FlickPlayer/MPV/{MPVHandle,MPVNode+C,MPVEngine,MPVEventLoop}.swift`
- Delete: `Sources/FlickPlayer/Spike/`, et l'argument `-FlickSpike` de l'app
- Test: `Tests/FlickPlayerTests/{MPVNodeCTests,MPVEngineTests}.swift`

Porte `DESK/crates/mpv/src/{handle,event,node,sys}.rs`, `crates/player/src/engine.rs`, ainsi que `command`, `apply_settings`, `stats` et `live_timing` de `lib.rs`.

**Interfaces:**
- Produces : `final class MPVHandle: @unchecked Sendable`. L'API cliente de mpv est documentée comme sûre entre fils, et le pointeur est détruit une seule fois, dans `deinit`, après `quit`. Méthodes :
  - `create(options:)` et `initialize()` ;
  - `setProperty(_:_ value: MPVNode) throws(FlickError)` ;
  - `property(_:) -> MPVNode?` ;
  - `command(_ args: [String]) throws(FlickError)` ;
  - `observe(_:)` ;
  - `requestLogMessages(_:)`.
- Produces : `MPVEventLoop`. `mpv_set_wakeup_callback` sert une file série qui vide `mpv_wait_event(0)` et convertit vers `EngineEvent`. `time-pos` et `demuxer-cache-time` sont étranglés à 250 ms et remis à zéro par `playback-restart`. Le log `ao` « Failed to initialize audio driver » devient `.audioOutputFailed`. Les journaux passent par `os.Logger`, category `mpv`, avec les URL masquées.
- Produces : `@MainActor final class MPVEngine: PlayerEngine`, avec :
  - `videoLayer` = `MPVMetalLayer`, passé en `wid` ;
  - `load` : `MPVOptions.decision`, `http-header-fields` (tableau de nœuds), `pause=false`, puis `loadfile <url> replace -1 start=<s>`. Les sous-titres externes sont ajoutés **après** `fileLoaded` (`sub-add <url> auto <title> <lang>`). `appliedOptions` est exposé, en-têtes `<redacted>` ;
  - `send` : bornes du desktop, volume 0–150 et vitesse 0,25–4 ;
  - `apply` : `live` / `base` et `sub-scale × 2.2` en PiP ;
  - `stats` : les mêmes propriétés que `stats()` ;
  - `liveTiming` ;
  - un retour d'arrière-plan / premier plan comme la démo : `vid=no`, puis `vid=auto`.
- Au premier démarrage, `decoder-list` est comparé à `Probes.softwareVideoCodecs`. Un écart est noté et ajouté aux `notes` du rapport de capacités.

- [ ] **Step 1 : Tests.**
  - `roundtripThroughCRepresentation`, porté de `node.rs` ;
  - `mpvOpensTheSampleFileAndReportsDuration` : `@Test(.enabled(if: env["FLICK_MPV_TESTS"] != nil))`, hôte macOS, sur le `sdr-h264.mp4` de la tâche 1 généré dans un dossier temporaire du test, `vo=null`. On attend `.fileLoaded`, puis `.duration(ms:)` ≈ 10 000 ± 100, puis `.tracks`, avec une piste audio dont `streamIndex == 1` ;
  - `mpvReportsPQOnTheHDR10Sample` (même garde : `videoReconfig(gamma: "pq")`) ;
  - `eventLoopThrottlesPositionTo250ms`, sur une source d'événements simulée injectée dans `MPVEventLoop`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `FLICK_MPV_TESTS=1 scripts/test.sh --scratch-path "$SCRATCH/swiftpm" --filter "MPVNodeCTests|MPVEngineTests"`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Attendu : PASS. Puis `build-all.sh` : ×3. Puis la vérification de licence de la tâche 1, Step 7 : aucune sortie.
- [ ] **Step 5 : Commit.** `feat(player): mpv engine on MPVKit`. Registre : `mpv/src/node.rs (2 tests)` → `ported`, `render.rs` selon la tâche 1, `crates/player/src/engine.rs` → `ported`.

### Task 11 : `AVPlayerEngine`

**Files:**
- Create: `Sources/FlickPlayer/Native/{AVPlayerEngine,NativeTracks,NativeDisplayCriteria,NativeTextStyle}.swift`
- Test: `Tests/FlickPlayerTests/{NativeTracksTests,NativeDisplayCriteriaTests,AVPlayerEngineTests}.swift`

**Interfaces:**
- Produces : `@MainActor final class AVPlayerEngine: PlayerEngine`, avec :
  - `videoLayer` = `AVPlayerLayer` ;
  - `load` : `AVURLAsset(url: target.tokenizedURL)`, `AVPlayerItem`, `seek(to: startMs)` avant la lecture, `allowsExternalPlayback = true`. Les événements viennent de `timeControlStatus` (attente de données → `.buffering(true)`), `periodicTimeObserver` à 250 ms, `AVPlayerItem.status == .failed` (→ `.endFileError`), `didPlayToEndTime` (→ `.endReached`), `loadedTimeRanges` et `mediaSelection` ;
  - `.videoReconfig(gamma:)` lit la fonction de transfert de la piste vidéo : `kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ` → `pq`, `ITU_R_2100_HLG` → `hlg`, sinon `bt.1886` ;
  - `send` : `selectTrack` par `AVMediaSelectionGroup`. Le volume est plafonné à 1,0 (D14), et `setSubtitleDelay` / `setAudioDelay` lèvent `.unsupported` ;
  - `apply` : `AVTextStyleRule` (police, gras, taille, couleur, fond), au mieux, D15 ;
  - `stats` : `presentationSize`, fonction de transfert, `accessLog` (débit indiqué, images perdues), route audio ;
  - `pictureInPicture` = `AVPictureInPictureController.ContentSource(playerLayer:)`.
- Produces : `NativeTracks.match(streams: MediaSource, options: [AVMediaSelectionOption], kind:) -> [Track]` (D22).
- Produces : `NativeDisplayCriteria.make(video: VideoStream, frameRate: Double?) -> AVDisplayCriteria?`, pour tvOS, quand `matchDisplay` est vrai. On le pose sur `window.avDisplayManager.preferredDisplayCriteria` au chargement et on le retire à l'arrêt. La tâche 12 l'utilise pour **les deux** engins (D12).

- [ ] **Step 1 : Tests.**
  - `nativeTracksMatchByOrderThenLanguage` ;
  - `displayCriteriaCarryFrameRateAndPQTransfer` (`CMVideoFormatDescription` construite depuis un `VideoStream` HDR10 à 23,976) ;
  - `displayCriteriaAreNilWhenMatchDisplayIsOff` ;
  - `avPlayerObservedPQCorrectsAnSDRPlan` : l'engin lit `hdr10-hevc.mp4` (généré dans le test, hôte macOS) et émet `videoReconfig(gamma: "pq")` ; `Reconcile.video` corrige ensuite le plan SDR ;
  - `avPlayerReportsDurationAndEnd` (même fichier, lecture à vitesse 8×).
- [ ] **Step 2 : Vérifier l'échec.** Lancer `… --filter "NativeTracksTests|NativeDisplayCriteriaTests|AVPlayerEngineTests"`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Attendu : PASS. `build-all.sh` : ×3.
- [ ] **Step 5 : Commit.** `feat(player): AVPlayer engine with HDR, display criteria and text styles`.

### Task 12 : `PlayerSession`

**Files:**
- Create: `Sources/FlickPlayer/{PlayerSession,PlayRequest,ProgressReporter,OriginalLanguage}.swift`
- Modify: `Sources/FlickCatalog/Catalog.swift` (`playbackProvider(_:)`)
- Test: `Tests/FlickPlayerTests/{PlayerSessionTests,ProgressReporterTests}.swift`, `Tests/FlickPlayerTests/Support/FakeEngine.swift`

Porte `DESK/crates/player/src/session.rs` et `play`, `resume_request`, `set_pip`, `apply_settings`, `snapshot`, `stats`, `now_playing`, `live_timing` et `shutdown` de `lib.rs`. Porte aussi `app/src/commands/playback.rs` : `play`, `player_reload`, `player_command`, `player_snapshot` et `player_stats`.

**Interfaces:**
- Produces : `struct PlayRequest: Hashable, Sendable { item: ItemRef; sourceID: String?; startMs: Int?; audio: TrackRequest = .auto; subtitle: TrackRequest = .auto; silent: Bool = false }`.
- Produces : `@MainActor @Observable public final class PlayerSession`, construite avec `init(engines: any EngineFactory, capabilities: CapabilityManager, clock: any Clock<Duration> = ContinuousClock(), os: OSKind = .current)`. Elle expose :
  - `snapshot: PlayerSnapshot` et `engine: (any PlayerEngine)?` ;
  - `play(_:provider:settings:displayID:purpose:) async throws(FlickError) -> PlaybackDecision`. Ordre : `ClientProfiles.make` → `playbackInfo` → offre choisie (`sourceID`, sinon la première ; aucune → `playNoVersion`) → `originalLanguage` (celle de la série pour un épisode) → `decide` (`Unplayable` → `.playback(playBlocked)` avec son message) → `stream` → `EngineFactory.make(decision.engine)`, l'engin étant réutilisé s'il est du même type → `load`. `silent` coupe les rapports ;
  - `command(_:) throws(FlickError)`. `.stop` envoie le rapport Stop ;
  - `resumeRequest() -> PlayRequest?`, port de `current_tracks` : en Direct Play, les pistes choisies dans l'engin reviennent en numérotation du provider ;
  - `reload(settings:) async throws -> PlaybackDecision`, pour un changement de qualité ;
  - `switchPurpose(_ purpose: PlaybackPurpose) async throws(FlickError) -> PlaybackDecision`. On relance le titre à la même position et sur les mêmes pistes, avec un nouvel engin si la décision change. PiP et AirPlay passent par là ;
  - `applySettings(_:)`, `setPictureInPicture(_:)`, `stats()`, `liveTiming()` et `stop()`.
- Traitement des événements, celui de `handle` dans `session.rs` :
  - phase par `paused` / `buffering` ;
  - Start au premier `playbackRestart`, avec une remise en lecture forcée comme le desktop ;
  - Progress toutes les `max(reportIntervalSecs, 5)` s en lecture, et aussitôt sur un changement de pause ;
  - Stop à la fin (position = durée) et à l'arrêt ;
  - pistes appliquées une fois après `fileLoaded` ;
  - `videoReconfig` → `Reconcile.video`. Si l'engin ne peut pas changer `target-colorspace-hint` à chaud (`!colorspaceHintAtRuntime`), on recharge à la même position ;
  - `hwdec` → `Reconcile.hwdec` ;
  - `audioOutputFailed` → `Reconcile.bitstreamFailed` → `audio-spdif=` + `ao-reload`, une seule fois ;
  - `endFileError` → phase `error`, avec le message `plrMedia` du desktop. Sur l'engin `.native`, on refait **d'abord une seule fois** la décision avec `choice: .alwaysMPV` à la dernière position, avec la raison `native-failed` (code `plrNative`) ;
  - un sous-titre choisi sur `.native` que `NativeEligibility` refuse → relance sur mpv.
- Produces : `ProgressReporter`, qui envoie chaque rapport dans une `Task` détachée. Un échec est loggé et n'arrête jamais la session.
- Produces : `Catalog.playbackProvider(_ id: ServerID) throws -> any PlaybackProvider`, et `invalidateItem` après chaque lecture.
- Sur tvOS avec `matchDisplay`, les deux engins posent `NativeDisplayCriteria` au chargement.

- [ ] **Step 1 : Tests** (`FakeEngine` scriptable, `FakeProvider`, horloge de test) :
  - `playNegotiatesDecidesStreamsAndLoads` ;
  - `noOfferIsNoVersion` ;
  - `unplayableBecomesPlayBlockedWithTheMessage` ;
  - `progressReportsFollowTheIntervalWithAFiveSecondFloor` ;
  - `pauseSendsAnImmediateProgress` ;
  - `silentPlaybackNeverReports` ;
  - `reportProgressOffNeverReports` ;
  - `endOfFileReportsStopAtTheDuration` ;
  - `stopReportCarriesTheLastPosition` ;
  - `failedReportsNeverInterruptPlayback` ;
  - `aStreamErrorKeepsTheLastPositionForTheStopReport` ;
  - `externalSubtitlesAreAddedAfterLoadAndSelectedByURL` ;
  - `metadataMismatchCorrectsThePlanAndAddsTheReason` ;
  - `metadataMismatchReloadsWhenTheColourspaceHintCannotChangeLive` ;
  - `refusedBitstreamFallsBackToPCMOnceAndSaysSo` ;
  - `hwdecFallbackIsReportedOnce` ;
  - `nativeFailureFallsBackToMPVOnceAtTheSamePosition` ;
  - `pickingABitmapSubtitleOnTheNativePlayerRelaunchesOnMPV` ;
  - `resumeRequestKeepsVersionPositionAndPickedTracks` ;
  - `switchingToPiPKeepsPositionAndTracks` ;
  - `aTitleAlwaysStartsPlayingEvenAfterAPausedOne`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `… --filter "PlayerSessionTests|ProgressReporterTests"`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Attendu : PASS.
- [ ] **Step 5 : Commit.** `feat(player): playback session, reconciliation and progress reports`. Registre : `play`, `player_reload`, `player_command`, `player_snapshot`, `player_stats`, `crates/player/src/{session,lib,state}.rs` → `ported`.

### Task 13 : Le déroulé de la lecture (Up Next, marqueurs, prerolls)

**Files:**
- Create: `Sources/FlickPlayer/PlaybackFlow.swift`, `Sources/FlickUI/Features/Player/{PlayerModel,PlaybackClock,Explain,Quality}.swift`
- Test: `Tests/FlickPlayerTests/PlaybackFlowTests.swift`, `Tests/FlickUITests/{PlayerModelTests,PlaybackClockTests,ExplainTests,QualityTests}.swift`

Porte la logique de `PlayerView.tsx` (marqueurs, Up Next, compte à rebours, prerolls, `ended`), `store.ts`, `explain.ts`, `lib/quality.ts` et `route.ts`.

**Interfaces:**
- Produces : `enum PlaybackFlow`, avec :
  - `static let hideAfter = Duration.milliseconds(3500)`, `seekStepMs = 10_000`, `nextUpWindowMs = 30_000`, `skipShown = .seconds(12)` et `prerollLookup = .seconds(3)` ;
  - `activeMarker(_ markers:positionMs:hasNext:) -> Marker?` : intro, recap ou crédits sans épisode suivant, avec `pos < end - 1000` ;
  - `skipMode(for:settings:) -> SkipMode` ;
  - `showsNextUp(positionMs:durationMs:markers:hasNext:dismissed:settings:) -> Bool` ;
  - `skipLabel(_:)`, qui rend « Skip Intro », « Skip Recap » ou « Skip Credits ».
- Produces : `struct PlayIntent: Hashable { item: ItemRef; startMs: Int; lookForPrerolls: Bool; preroll: PrerollChain? }`, avec `PrerollChain { main: ItemRef; rest: [ItemRef] }`.
- Produces : `@MainActor @Observable final class PlayerModel`, construit avec `init(app: AppModel, intent: PlayIntent, clock:)`. Il porte :
  - l'état : `chrome`, `menuOpen`, `episodesOpen`, `scrubMs`, `countdown`, `nextDismissed`, `skipExpired`, `markers`, `adjacent`, `item`, `error` ;
  - les actions : `start()` (prerolls d'abord si `lookForPrerolls && startMs == 0`, avec un délai de 3 s), `poke()`, `seek(to:)`, `seek(by:)`, `playNext()`, `advancePreroll()`, `switchTo(_:startMs:)`, `leave()`, `handleEnded()` (preroll suivant, sinon épisode suivant si *autoplay*, sinon sortie), `pickQuality(_:)` (enregistre le réglage puis `reload`) et `pickDisplayLimit(_:)` (sans rechargement).
- Produces : `struct PlaybackClock`, port de `store.ts`, avec `basePos`, `baseAt`, `position(now:)` (au plus 1 s d'avance, bornée à la durée), `apply(state:)` (recul périmé de moins de 500 ms ignoré en lecture) et `seek(to:)`.
- Produces : `enum Explain`, avec `strategy(_:)`, `videoText(_:)`, `audioText(_:)` et `summary(_:)`, aux textes du desktop mot pour mot. S'y ajoute la ligne `engineText(_:)` : « mpv » ou « System player (AVPlayer) ».
- Produces : `enum Quality`, avec `tiers`, `tier(for:)`, `text(_:)`, `displayTop = 2160`, `displayTiers(sourceHeight:)`, `displaySelected(_:sourceHeight:)` et `displayNote`, mot pour mot.

- [ ] **Step 1 : Tests.**
  - `creditsSkipOnlyWithoutANextEpisode` ;
  - `markerEndsOneSecondEarly` ;
  - `nextUpShowsAtCreditsOrThirtySecondsBeforeTheEnd` ;
  - `nextUpRespectsTheNotificationSetting` ;
  - `chromeHidesAfter3500msOnlyWhilePlayingAndNoPanelIsOpen` ;
  - `countdownStartsOnceThenPlaysTheNextEpisode` ;
  - `endedAdvancesPrerollsThenTheTitle` ;
  - `prerollLookupGivesUpAfterThreeSeconds` ;
  - `aFailingPrerollNeverBlocksTheTitle` ;
  - `endedLeavesWhenNoNextOrAutoplayOff` ;
  - `autoSkipSeeksToTheMarkerEnd` ;
  - `clockNeverRunsMoreThanASecondAhead` ;
  - `staleBackstepIsIgnoredWhilePlaying` ;
  - `explainNeverClaimsMoreThanTheDecision` (DV reshape → « Dolby Vision processed locally, output as SDR ») ;
  - `displayTiersNeverOfferMoreThanTheFile` ;
  - `unknownStoredCapShowsAsIs`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `… --filter "PlaybackFlowTests|PlayerModelTests|PlaybackClockTests|ExplainTests|QualityTests"`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Attendu : PASS.
- [ ] **Step 5 : Commit.** `feat(ui): player model, clock, explanations and quality tiers`.

### Task 14 : Interface du lecteur (1) : surface, barre du bas, transport, barre de lecture

**Files:**
- Create: `Sources/FlickUI/Features/Player/{PlayerScreen,PlayerSurface,PlayerBottomBar,Timeline,VolumeControl,TransportButtons,PlayerDemo}.swift`
- Modify: `Shell/Navigation.swift` (`Router.player`, `play(_:)`, `back()`), `Shell/Shell.swift` (surcouche), `Shell/AppModel.swift` (`capabilities`, `player`)

Porte la partie chrome de `PlayerView.tsx` (`Timeline`, `VolumeControl`, `Clock`, `EndsAt`, poster, spinner, écran d'erreur, en-tête avec Retour) et `DESIGN_SYSTEM.md › Lecteur`.

**Interfaces:**
- Consumes : `PlayerModel`, `PlayerSession`, `Motion`, `FlickButton`, `.flickGlass`.
- Produces : `Router.player: PlayIntent?`, avec `play(_:)` et `closePlayer()`. `back()` ferme le dialogue, puis le lecteur, puis remonte la pile (D9).
- Produces : `AppModel.capabilities: CapabilityManager` et `AppModel.player: PlayerSession` (D8). `EngineFactory` est la vraie fabrique MPV / AVPlayer.
- Produces : `PlayerScreen(intent:)`.
  - Fond noir, `PlayerSurface` (la couche de l'engin), poster flouté à 40 % avant la première image (fondu de 0,6 s), spinner en chargement / mise en mémoire.
  - Voiles haut et bas, en-tête avec Retour.
  - `PlayerBottomBar` : titre, sous-titre et badge serveur, « Ends at », puis `Timeline` entre deux horloges (restant en `−`), puis une grille avec le volume à gauche, le transport au centre (épisode précédent, −10 s, lecture / pause, +10 s, Skip de preroll, épisode suivant) et les options à droite (AirPlay, Episodes, menu avec l'icône qui tourne de 90°, PiP, plein écran).
  - La barre entre et sort avec le ressort 300/34. Curseur masqué quand le chrome est masqué.
- Produces : `Timeline`. Ressort 380/42, tampon, repères de marqueurs, traits de chapitres, info-bulle de chapitre au survol (« Chapter n » par défaut), poignée visible au focus, glisser pour chercher. Sur tvOS : focus par défaut, gauche / droite ±10 s, sélection = pause, haut = menu, comme le modèle télécommande du desktop.
- Produces : `VolumeControl` 0–100. Ressort 520/44. La valeur en cours suit la main, puis est abandonnée 700 ms après la dernière modification. ±5 au clavier.
- Clavier / télécommande : `onPlayPauseCommand`, `onMoveCommand`, `onExitCommand`, et `onKeyPress` (espace, flèches, Échap) sur macOS / iPad. Le premier appui ne fait que montrer le chrome, comme sur le desktop.
- Produces (DEBUG) : `PlayerDemo`. L'argument `-FlickDemoPlayer <chemin>` lit un fichier local par un `DemoPlaybackProvider`, dont la `MediaSource` est sondée par `AVURLAsset`. Il sert aux captures et à la vérification finale.

- [ ] **Step 1 : Test.** `backClosesTheDialogThenThePlayerThenPops`, dans `NavigationTests`.
- [ ] **Step 2 : Vérifier l'échec**, puis **implémenter.**
- [ ] **Step 3 : Vérifier.** Tests : PASS. `build-all.sh` : ×3. Sur le simulateur iPhone, lancer `-FlickDemoPlayer` avec `sdr-h264.mp4`. Captures : chrome visible, puis masqué après 3,5 s. Faire de même sur macOS.
- [ ] **Step 4 : Commit.** `feat(ui): player screen, bottom bar, timeline and volume`.

### Task 15 : Interface du lecteur (2) : `PlayerMenu` et Playback Info

**Files:**
- Create: `Sources/FlickUI/Features/Player/{PlayerMenu,PlayerMenuPages,PlaybackInfoPage}.swift`

Porte `DESK/ui/src/features/player/PlayerMenu.tsx`.

**Interfaces:**
- Produces : `PlayerMenu`, une carte (D10) ancrée en bas à droite. Largeur `min(384, largeur - 64)`. Rayon 2xl, marge de 6 pt, lignes en xl : coins concentriques.
- Page racine : Audio (avec ` · <boost> %`), Subtitles (« Off »), Video (seulement s'il y a plusieurs pistes), Display resolution, Network limit, Playback Info (titre de la stratégie).
- Chaque page glisse de ±48 pt avec un flou de 4 pt (ressort `panel`), et la hauteur de la carte s'anime. Retour ou Gauche revient à la racine, sur la ligne d'origine.
- Pages :
  - **Audio** : les pistes (`trackLabel` : langue en toutes lettres par `Locale`, titre, codec, canaux, Forced, SDH), puis le séparateur et le bloc *Volume Boost* / *Boost* 110–300 pas 10. Désactivé avec l'indice du desktop en bitstream, et celui de D14 sur AVPlayer ;
  - **Subtitles** : Off, puis les pistes ;
  - **Video** ;
  - **Display resolution** : `Quality.displayTiers`, appliqué à chaud ;
  - **Network limit** : enregistre le réglage puis `PlayerSession.reload` ; une erreur s'affiche dans un toast ;
  - **Playback Info** : pastille de stratégie, texte, faits (Picture, Sound, Decoding, Player, Server), notes *Degraded*. Puis « Technical Details » / « Fewer Details » (D21) avec « Measured now » (`stats()` relu chaque seconde), « Decision steps » (code + message, couleur selon la gravité) et « Applied engine options ».

- [ ] **Step 1 : Test.** `menuRowsMatchTheDesktop`, sur une fonction pure `PlayerMenu.rows(tracks:decision:settings:)` : ordre, valeurs, Video seulement avec plusieurs pistes.
- [ ] **Step 2 : Vérifier l'échec**, puis **implémenter.**
- [ ] **Step 3 : Vérifier.** Test : PASS. Captures de la racine, de la page Audio et de Playback Info avec les Technical Details ouverts, sur macOS et sur iPhone.
- [ ] **Step 4 : Commit.** `feat(ui): player menu with audio, subtitles, video, quality and playback info`.

### Task 16 : Interface du lecteur (3) : épisodes, Up Next, Skip, plein écran

**Files:**
- Create: `Sources/FlickUI/Features/Player/{EpisodesPanel,NextUpCard,SkipButton,PlayerFullscreen}.swift`

Porte `EpisodesPanel.tsx` et les parties `NextUp`, Skip, `toggleFullscreen` et *Fullscreen on play* de `PlayerView.tsx`.

**Interfaces:**
- Produces : `EpisodesPanel(series:season:currentID:onPick:)` : pastilles de saisons, lignes d'épisodes (vignette, titre, durée, coche sur l'épisode courant, focus d'abord sur celui-ci), même carte que le menu.
- Produces : `NextUpCard`, large de 336 pt, qui entre en x+40 (ressort 260/30). « Up next », « S1:E2 · Title ». « Next Episode » se remplit pendant le compte à rebours. « View Credits » ferme la carte.
- Produces : `SkipButton`, primaire, en bas à droite. Visible 12 s, puis seulement avec le chrome. Même chose pour le « Skip » d'un preroll.
- Produces : `PlayerFullscreen`.
  - macOS : `NSWindow.toggleFullScreen` pour le temps de la lecture, et la fenêtre revient comme avant en sortant. Si l'utilisateur sort du plein écran par Échap ou le bouton vert, l'état suit. Double-clic sur la vidéo. *Fullscreen on play* (D13).
  - iPhone : paysage forcé (`requestGeometryUpdate`) tant que le lecteur est ouvert.
  - La transmission d'état entre deux épisodes (`handoff`) garde le plein écran et le PiP.

- [ ] **Step 1 : Test.** `switchingEpisodeKeepsFullscreenAndPiP`, dans `PlayerModelTests`.
- [ ] **Step 2 : Implémenter.**
- [ ] **Step 3 : Vérifier.** Test : PASS. Capture d'un épisode de Seoflix avec Up Next visible (chercher la fin à −25 s) et le panneau épisodes ouvert.
- [ ] **Step 4 : Commit.** `feat(ui): episodes panel, up next, skip buttons and fullscreen`.

### Task 17 : Image dans l'image

**Files:**
- Create: `Sources/FlickPlayer/PictureInPicture.swift`, `Sources/FlickUI/Features/Player/{PiPController,MiniPlayerWindow,PiPOverlay}.swift`
- Modify, selon la tâche 1 : `Sources/FlickPlayer/MPV/MPVEngine.swift` (source `AVSampleBufferDisplayLayer`, seulement si le spike l'a retenue)

Porte `window_pip` et `PipOverlay` du desktop.

**Interfaces:**
- Produces : `struct PictureInPictureSource`, qui enveloppe un `AVPictureInPictureController.ContentSource`, et `@MainActor final class PiPController` avec `isPossible: Bool`, `start()`, `stop()` et `onRestore`. Le PiP démarre seul quand l'app passe en arrière-plan, si `canStartPictureInPictureAutomaticallyFromInline`.
- Règles :
  - l'engin courant a une source → PiP système direct ;
  - sinon, `PlayerSession.switchPurpose(.pictureInPicture)` relance sur AVPlayer à la même position (D4), puis lance le PiP ;
  - sinon, bouton désactivé (D15).
- Produces (macOS) : `MiniPlayerWindow`.
  - La fenêtre entière rétrécit au quart de la largeur de l'écran, toujours au premier plan (`.floating`), dans un coin. Elle se déplace en la faisant glisser et se redimensionne par ses bords.
  - `PiPOverlay` au survol ou en pause : titre, « Back to the full player », Stop, transport, barre de lecture.
  - Double-clic ou Retour : retour au lecteur, la fenêtre reprend sa taille, sa place et son état, plein écran compris.
  - Sous-titres ×2,2 (`apply(pip: true)`).
  - Le bouton PiP du lecteur propose la mini-fenêtre ; le PiP système est accessible par son bouton dans la surcouche quand il est possible.

- [ ] **Step 1 : Tests.**
  - `pipUsesTheEngineSourceWhenThereIsOne` ;
  - `pipSwitchesToTheNativePlayerAtTheSamePosition` ;
  - `pipIsUnavailableForAnIneligibleFileWithoutTranscoding` ;
  - `miniWindowRestoresFrameAndFullscreen`, sur une fonction pure `MiniPlayerWindow.frame(for:screen:)`, puis la restauration.
- [ ] **Step 2 : Implémenter.**
- [ ] **Step 3 : Vérifier.** Tests : PASS. Simulateur iPhone : le PiP démarre sur `sdr-h264.mp4` lu par AVPlayer (capture). macOS : capture de la mini-fenêtre.
- [ ] **Step 4 : Commit.** `feat(player): system Picture in Picture and the macOS mini player`. Registre : `window_pip` → `adapted`, avec le chemin.

### Task 18 : AirPlay

**Files:**
- Create: `Sources/FlickPlayer/AirPlayCoordinator.swift`, `Sources/FlickUI/Features/Player/RoutePickerButton.swift`

**Interfaces:**
- Produces : `RoutePickerButton`, un `AVRoutePickerView` enveloppé (iOS, iPadOS, macOS), teinte blanche, `prioritizesVideoDevices = true`, à la place du bouton Cast du desktop. Absent sur tvOS (D16) et pendant un preroll.
- Produces : `@MainActor final class AirPlayCoordinator`.
  - Il observe la route : `AVAudioSession.routeChangeNotification` avec un port `.airPlay` sur iOS ; `isExternalPlaybackActive` d'un `AVPlayer` d'accueil lié au sélecteur (`routePickerView.player`) sur macOS.
  - Route vidéo AirPlay choisie → `PlayerSession.switchPurpose(.airPlay)` : AVPlayer à la même position et sur les mêmes pistes, URL `tokenizedURL`. Si le fichier n'est pas éligible, la décision demande le HLS au serveur (tâche 5, D7) et le dit.
  - Fin d'AirPlay → retour à `.local` à la même position.
  - Échec du récepteur → toast avec `castAirPlay` et reprise locale à la même position.
- La surcouche du lecteur montre « Playing on <device> » avec le transport quand la vidéo est sur le récepteur.

- [ ] **Step 1 : Tests.**
  - `airPlayRouteSwitchesToNativeAtTheSamePositionAndTracks` ;
  - `airPlayOfAnMKVRequestsServerHLSAndTheDecisionSaysSo` ;
  - `leavingAirPlayResumesLocallyWhereItWas` ;
  - `receiverFailureResumesLocally`.

  `FakeEngine` et une route simulée injectée.
- [ ] **Step 2 : Implémenter.**
- [ ] **Step 3 : Vérifier.** Tests : PASS. `build-all.sh` : ×3. Le sélecteur s'affiche sur le simulateur iPhone (capture). La bascule réelle vers un appareil AirPlay est à vérifier par l'auteur.
- [ ] **Step 4 : Commit.** `feat(player): native AirPlay with handoff and server HLS fallback`. Registre : `cast_*` et `CastPanel` → `adapted`, avec le chemin.

### Task 19 : Réglages Playback, Audio, Video & HDR, Subtitles ; licences et polices

**Files:**
- Modify: `Sources/FlickUI/Features/Settings/{SettingsView,SettingsSections}.swift`
- Create: `Sources/FlickUI/Features/Settings/{PlaybackRows,AudioRows,VideoRows,SubtitleRows,SubtitlePreview,SubtitleFonts}.swift`
- Create: `Sources/FlickUI/Resources/Fonts/` (les 4 polices `BUNDLED` copiées de `DESK`), `Resources/Licenses/` (MPVKit LGPL-3.0, mpv et FFmpeg LGPL-2.1+, libplacebo, libass ISC, libdovi, MoltenVK Apache-2.0, dav1d BSD, uchardet MPL, libbluray LGPL, gnutls / nettle / gmp LGPL, LuaJIT MIT, freetype FTL, harfbuzz, fribidi, lcms2, shaderc, OpenSSL Apache-2.0, polices OFL / Apache)
- Test: `Tests/FlickUITests/SettingsTests.swift`

Porte la partie `playback`, `audio`, `video` et `subtitles` de `DESK/ui/src/features/settings/Settings.tsx` (`LanguageDefaults`, `AudioSection`, `FontRow`, `SubtitlePreview`, `hdrText`), et `lib/fonts.ts`.

**Interfaces:**
- `SettingsSection` gagne `playback`, `audio`, `video` (« Video & HDR ») et `subtitles`, dans l'ordre du desktop. `moved` gagne `hdr → video`.
- **Playback**, mot pour mot :
  - Languages : Default audio (« Original » + 11 langues), Default subtitles (Off / Forced only / langue), Only when audio differs ;
  - Quality : Network limit, Allow Direct Stream, Allow server transcoding, Without a graphics decoder ;
  - Behaviour : Resume (D11), Fullscreen on play (macOS, D13), Play next episode automatically, Countdown 3–30, Intros and recaps, Credits ;
  - Engine (nouveau) : **Player engine** (« Automatic » / « Always mpv »), indice « Automatic uses the system player when it plays a file better: Dolby Vision, Atmos, Picture in Picture, AirPlay. ».
- **Audio** :
  - Output : Device et Exclusive mode (macOS seulement), Channels, Volume, Volume boost, Boost, Volume levelling ;
  - Passthrough : Enable passthrough, puis AC3 et E-AC3 (« Accepted by this device » selon la sonde), DTS et Re-encode surround to Dolby Digital (**macOS seulement** : mpv `coreaudio` ; sur iOS / tvOS, `adapted`, AVPlayer passe AC3 / E-AC3 sans réglage). La note du desktop est adaptée à la plateforme.
- **Video & HDR** :
  - Decoding : Hardware decoding, Deinterlacing, Display resolution (D12), Frame synchronisation et Motion smoothing (pas sur tvOS) ;
  - tvOS : **Match frame rate and dynamic range** (`video.matchDisplay`) ;
  - Displays : `hdrText` ;
  - HDR : HDR output, Tone mapping, Scene-by-scene brightness analysis, Check displays and audio again (`capabilities.refresh()`). Note réécrite sans la phrase « computers cannot send a Dolby Vision signal », fausse ici : « Dolby Vision is sent to the display only by the system player, on a display that supports it; otherwise it is processed locally and shown as HDR10 or SDR. ».
- **Subtitles** : `SubtitlePreview`, un faux cadre 21:9 en dégradés. Unités : `(100 × 9 / 21) × v / 720` de la largeur. Taille `40 × scale / 1.15`, contour, ombre 1,2, boîte quand l'opacité est > 0, position `100 - pos` + 22 unités. Le texte est celui du desktop. Puis Default subtitle language (lien vers Playback), Font (D17), Bold, Size 0,6–2, Colour (White / Yellow / Pale blue), Background, Outline 0–6, Position 50–100, Apply to styled subtitles.
- **Network & Cache › Playback buffer** (32–1024 MiB) : `demuxer-max-bytes` de mpv ; sur AVPlayer, rien (raison au registre).
- **Advanced › About** : « MPVKit » avec `mpv-version` (ligne libmpv `adapted`).
- Les changements s'appliquent à chaud au lecteur ouvert : `PlayerSession.applySettings`.

- [ ] **Step 1 : Tests.**
  - `subtitleLanguageMapsOntoTheEngineModes` (port de `LanguageDefaults` : off, forcedOnly, smart / always) ;
  - `playbackSettingsApplyToThePlayingSessionLive` ;
  - `tvOSShowsMatchDisplayInsteadOfFrameSync` (fonction pure `VideoRows.rows(for: OSKind)`) ;
  - `dtsPassthroughIsMacOnly`.
- [ ] **Step 2 : Vérifier l'échec**, puis **implémenter.**
- [ ] **Step 3 : Vérifier.** Tests : PASS. Captures des quatre sections sur macOS, iPhone et Apple TV. Changer *Size* : l'aperçu suit tout de suite.
- [ ] **Step 4 : Commit.** `feat(ui): playback, audio, video and subtitle settings; engine licences and fonts`. Registre : lignes 270–315 et 349 → `ported` / `adapted`.

### Task 20 : Brancher Play / Resume

**Files:**
- Modify: `Features/Detail/{DetailView,EpisodeList}.swift`, `Features/Home/Featured.swift`, `Components/ItemMenu.swift`

**Interfaces:**
- Consumes : `Router.play(_:)`.
- Fiche :
  - Play / « Resume · <restant> » → `PlayIntent(item, startMs: resuming ? positionMs : 0, lookForPrerolls: true)` ;
  - Start Over → 0 ;
  - selon *Resume* (D11).
- Carrousel de Home : Play / Resume lancent la lecture, au lieu d'ouvrir la fiche comme au chantier 1.
- Liste d'épisodes et `ItemMenu` : Play, Resume, Start over, comme `ItemMenu.tsx`.
- Retirer le toast « Playback arrives with the player ».
- À la fermeture du lecteur, `catalog.invalidateItem` puis rechargement de la fiche et de Home, qui montrent la nouvelle progression.

- [ ] **Step 1 : Tests.**
  - `resumeButtonStartsAtTheResumePoint` ;
  - `startOverStartsAtZero` ;
  - `resumeSettingStartOverShowsOnlyPlay` (fonction pure `DetailView.playButtons(item:resume:)`) ;
  - `closingThePlayerRefreshesProgress`.
- [ ] **Step 2 : Implémenter.**
- [ ] **Step 3 : Vérifier.** Tests : PASS. Sur le simulateur iPhone connecté à Seoflix, Resume d'un film en cours ouvre le lecteur au bon endroit. Capture.
- [ ] **Step 4 : Commit.** `feat(ui): play and resume from Home, detail and item menus`. Registre : route `/play`, `route.ts` → `ported`.

### Task 21 : Vérification de fin de chantier

**Files:**
- Modify: `docs/parity.md`

- [ ] **Step 1 : Tests du paquet.** Lancer `FLICK_MPV_TESTS=1 scripts/test.sh --scratch-path "$SCRATCH/swiftpm"` avec `.env.local` chargé par le script. Attendu : tout passe, tests live compris. Lancer `FLICK_LIVE_WRITE=1` une fois pour le tour des rapports Jellyfin.
- [ ] **Step 2 : Compilation.** Lancer `DERIVED_DATA="$SCRATCH/dd" SPM_DIR="$SCRATCH/spm" scripts/build-all.sh`. Attendu : `** BUILD SUCCEEDED **` ×3, sans avertissement de concurrence (`grep -c "warning:.*Sendable\|actor-isolated"` → 0).
- [ ] **Step 3 : Licence et JIT.** Lancer `find "$SCRATCH/dd/Build/Products" -path '*Flick.app*' \( -iname '*GPL*' -o -iname '*smbclient*' \)`. Attendu : vide. Lancer `grep -c "allow-jit\|unsigned-executable" FlickSwift/Flick.entitlements`. Attendu : 0. Refaire la lecture sous bac à sable signé en ad hoc de la tâche 1, Step 6. Attendu : aucun plantage.
- [ ] **Step 4 : Lecture réelle.**
  - Simulateur iPhone 17 Pro, `-FlickDemoPlayer` sur `sdr-h264.mp4` (mpv) puis `hdr10-hevc.mp4`. Overlay « Technical Details » : `hwdec`, `gamma=pq`, engin choisi, raisons.
  - Puis, connecté à Seoflix : un film MKV avec sous-titres PGS ou ASS (mpv, sous-titre affiché), un épisode (Up Next, Skip Intro si le serveur a des segments), un changement de qualité (relance à la même position).
  - Vérifier sur le serveur que la position de reprise a bougé.
  - Faire de même sur macOS, et sur le simulateur Apple TV pour le chrome et la télécommande.
  - Captures dans le scratchpad, montrées à l'auteur avec la liste de ce qu'il doit juger sur ses appareils : HDR / EDR et DV sur l'Apple TV et l'iPhone, PiP, AirPlay, passthrough vers son ampli, matrice du spike.
- [ ] **Step 5 : Registre.** Lancer `grep -E "\| 2 \|.*\| todo" docs/parity.md`. Attendu : aucune sortie. Chaque ligne `adapted` ou `dropped` a sa raison. La section « Spike MPVKit » liste ce qui attend la confirmation de l'auteur, et les valeurs de `MPVAbilities` effectivement livrées.
- [ ] **Step 6 : Commit.** `docs: parity ledger after chantier 2`.

---

### Critical Files for Implementation
- /Users/seoloon/Documents/FlickSwift/Packages/FlickKit/Package.swift (nouvelles cibles `FlickPlayback`, `FlickCapabilities`, `FlickPlayer` ; MPVKit `exact: "1.1.0-n9.0.2"`, produit `MPVKit`)
- /Users/seoloon/Documents/FlickSwift/Packages/FlickKit/Sources/FlickCore/Settings.swift et /Users/seoloon/Documents/FlickSwift/Packages/FlickKit/Sources/FlickCore/Provider.swift (contrat que `PlaybackProvider` étend ; `playerEngine`, `matchDisplay` déjà présents)
- /Users/seoloon/Documents/GitHub/Projets perso/flick_desktop/crates/playback/src/lib.rs et /Users/seoloon/Documents/GitHub/Projets perso/flick_desktop/crates/playback/src/tests.rs (moteur et ses 27 scénarios)
- /Users/seoloon/Documents/GitHub/Projets perso/flick_desktop/crates/player/src/session.rs (+ `options.rs`, `reconcile.rs`, `tracks.rs`)
- /Users/seoloon/Documents/GitHub/Projets perso/flick_desktop/ui/src/features/player/PlayerView.tsx (+ `PlayerMenu.tsx`)

**Notes pour l'appelant**
- Disque : `df` donnait **2,0 Gio libres** le 2026-11-15. La tâche 1 commence par une vérification qui bloque en dessous de 15 Gio et ne supprime rien sans l'accord de l'auteur.
- J'ai lu en ligne le `Package.swift` de MPVKit (`main`) : produits `MPVKit` et `MPVKit-GPL` ; `Libsmbclient` n'apparaît que dans `_FFmpeg-GPL` ; `Libluajit` est lié sur macOS seulement ; dernier tag `1.1.0-n9.0.2`. La démo importe `Libmpv` et rend dans un `CAMetalLayer` passé en `wid`, via MoltenVK. Le README conseille AetherEngine en production : D20 renvoie ce sujet à l'auteur s'il bloque.
- Écarts avec le desktop ou la spec, à faire confirmer par l'auteur :
  - D11 : le réglage *Resume* est stocké mais jamais lu par le desktop ;
  - D12 : la spec §5 traite *Display resolution* comme un mode d'affichage, alors que c'est la limite d'image côté client du desktop.
