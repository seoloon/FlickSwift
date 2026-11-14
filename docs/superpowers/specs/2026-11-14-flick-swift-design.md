# Flick pour iOS, iPadOS, tvOS et macOS — Conception

> Date : 2026-11-14 · Statut : en relecture par l'auteur
> Source de vérité fonctionnelle : le dépôt desktop
> `/Users/seoloon/Documents/GitHub/Projets perso/flick_desktop` (version 0.5.1, commit `5ca563d`).

## 0. Intention

Flick desktop (Tauri + Rust + React, ~50 000 lignes) est un client Jellyfin / Plex
multiserveur dont la promesse est une expérience de visionnage hors norme :
Direct Play d'abord, une interface somptueuse et monochrome où la couleur vient
des œuvres, un mode TV (Flick Frame), et un écosystème autour de Flick Server
(Watch Together, téléchargements).

On le réécrit **en Swift / SwiftUI natif** pour iOS, iPadOS, tvOS et macOS.
D'abord pour l'usage de l'auteur, puis **publié sur l'App Store**, donc pour
n'importe qui. L'exigence est la **parité totale** : aucune fonctionnalité perdue,
y compris tout ce qui touche à Flick Server, et un rendu cloné au millimètre.

## 1. Objectifs, non-objectifs, anti-objectifs

**Objectifs**
- Chaque fonctionnalité du desktop existe dans l'app Swift, ou bien son
  absence est justifiée par une impossibilité de plateforme, écrite dans le
  registre de parité (§6) avec ce qui la remplace.
- Même design system (tokens, rayons concentriques, verre, focus spectaculaire,
  ressorts, fond ambiant) ; mêmes écrans, mêmes libellés (anglais).
- Même philosophie de lecture : Direct Play d'abord, le serveur n'est jamais
  forcé à transcoder à cause du client, chaque décision s'explique.
- App Store sur les quatre plateformes.

**Non-objectifs**
- Chromecast (abandonné, décision de l'auteur).
- Mise à jour intégrée (GitHub / signature) : remplacée par l'App Store.
- Partage de données avec le desktop (profils, réglages, cache) : chaque
  appareil est indépendant.
- visionOS, watchOS.

**Anti-objectifs** (échec même si « ça marche »)
- Une app qui ressemble à un client Jellyfin générique ou à du SwiftUI par
  défaut (listes système, accent bleu, `NavigationSplitView` brut). Le verre
  est natif, mais la composition, la typographie, le focus et le mouvement
  restent ceux de Flick.
- Un lecteur qui transcode silencieusement ce que le desktop lisait en Direct Play.
- Une fonctionnalité qui disparaît sans être notée au registre de parité.
- Du code GPL dans l'app (incompatible App Store).

## 2. Contraintes

- **Licence** : le code Swift est sous **MPL-2.0** (open source et compatible
  avec l'App Store, comme Swiftfin). Aucune dépendance GPL : MPVKit en
  variante **LGPL** uniquement (jamais les binaires `-GPL`, pas de Samba).
  Écran « Licences » dans l'app avec les textes LGPL des bibliothèques liées.
- **App Store** : bac à sable, pas de processus externes (pas de ffmpeg en
  ligne de commande), pas d'entitlements JIT sur macOS (plantages constatés
  avec MPVKit sous le bac à sable du Mac App Store), *privacy manifest*,
  déclaration de chiffrement (HTTPS standard → exempté), compte de démonstration
  Jellyfin pour la relecture Apple.
- **Outils** : Xcode 27.1, Swift 6 (concurrence stricte), simulateurs iOS 27
  et tvOS 27 installés.
- **Cibles minimales (choix de Claude)** : iOS / iPadOS / tvOS / macOS **26**.
  Assez récent pour les API SwiftUI modernes (Observation, focus tvOS,
  `matchedGeometryEffect`, `MeshGradient`), assez large pour l'App Store.
- **Langue de l'interface** : anglais, comme le desktop, via un String Catalog
  (traduisible plus tard).

## 3. Les approches considérées

| Approche | Pour | Contre | Verdict |
|---|---|---|---|
| **A. Un projet Xcode + paquets Swift locaux calqués sur les crates** | testable module par module (`swift test`), correspondance directe avec le dépôt Rust → vérification de parité facile | mise en place initiale plus lourde | **Retenue** |
| B. Une seule cible d'app, dossiers | démarrage rapide | rien ne se teste sans l'app, compilation lente à cette taille | écartée |
| C. Garder le cœur Rust via UniFFI | logique identique | tvOS est *tier 3* pour Rust ; l'auteur veut du Swift | écartée |

**Moteurs de lecture** (décidé en discussion) :

| Option | Verdict |
|---|---|
| VLCKit seul | écarté : pas de sortie HDR (tone mapping seulement), pas de PiP en 3.x, 4.0 encore en alpha |
| Trio VLCKit + MPVKit + AVPlayer | écarté : VLCKit n'apporte rien que mpv n'ait pas, et ajoute une troisième intégration |
| **MPVKit (LGPL) + AVPlayer, choix automatique** | **retenu** |

## 4. Décisions

### 4.1 Interface par plateforme

| Plateforme | Mise en page |
|---|---|
| **macOS** | Clone du desktop : barre latérale flottante en verre, repliable ; barre de titre en *overlay*, feux tricolores dans l'en-tête de la barre latérale ; bouton Flick Frame (plein écran + intro). |
| **iPadOS** | Comme macOS (barre latérale + Flick Frame). En largeur compacte (Split View, Slide Over), bascule sur la mise en page iPhone (choix de Claude). |
| **iPhone** | Même design, navigation par **barre d'onglets en bas** (même style verre, même pilule glissante). Lecteur en paysage. |
| **tvOS** | **Flick Frame uniquement.** |

Flick Frame est une seule implémentation partagée par tvOS, macOS et iPadOS.

### 4.2 Lecteur : MPVKit + AVPlayer

- **MPVKit par défaut** : Direct Play de tout (MKV, DTS, PGS, ASS via libass…).
  On reprend du desktop les options mpv dérivées de la décision (ARCHITECTURE §9.5)
  et la **réconciliation** (§9.4) sur les propriétés mpv réelles
  (`hwdec-current`, `video-params`, `audio-out-params`).
- **AVPlayer** quand le fichier s'y prête (MP4/MOV/HLS, H.264/HEVC, audio
  AAC/AC3/E-AC3) **et** qu'il apporte quelque chose : HDR10 / HLG / Dolby Vision
  sur un écran capable, Atmos E-AC3 vers un ampli, PiP système, AirPlay.
- **Le moteur de décision choisit** l'engin. Cette sélection devient une étape
  de plus de l'algorithme (§9.2), avec sa propre `DecisionReason`
  (ex. « Dolby Vision → native player »). Réglage *Playback › Player engine* :
  Automatic / Always mpv. L'interface du lecteur est identique quel que soit
  l'engin, derrière un protocole `PlayerEngine`.
- **Spike au début du chantier 2**, sur l'Apple TV et l'iPhone de l'auteur :
  MPVKit sort-il du HDR (EDR / `gpu-next`) ? Le PiP est-il possible avec mpv
  (`AVSampleBufferDisplayLayer`) ? Si oui, mpv garde ces cas ; sinon c'est
  AVPlayer qui les prend quand le fichier s'y prête, et le registre de parité
  le note.
- **Image dans l'image** : PiP système sur iOS / iPadOS / tvOS ; sur macOS, en
  plus, le mini-lecteur fenêtré du desktop (fenêtre réduite, toujours au
  premier plan, surcouche compacte).
- **Correspondance d'affichage tvOS** : `AVDisplayCriteria` (fréquence et
  plage dynamique), **réglage optionnel désactivé par défaut** (décision de
  l'auteur), *Video › Match frame rate and dynamic range*. Il remplace
  *Display resolution* / *Frame synchronisation* sur Apple TV.

### 4.3 AirPlay natif (choix de Claude)

À la sélection d'un appareil AirPlay (`AVRoutePickerView`), la lecture passe à
AVPlayer, à la même position et sur les mêmes pistes. Si le fichier est
lisible tel quel par le récepteur, on l'envoie directement. Sinon, on demande
au serveur Jellyfin ou Plex un flux HLS transcodé. Ce flux remplace le
ffmpeg local du desktop, interdit sur iOS. C'est le seul cas où le client fait
transcoder le serveur, et la décision le dit. Tout l'ancien `crates/cast`
(HAP, appairage, relais, transcodage local) est remplacé par ce mécanisme ;
l'appairage est géré par le système.

### 4.4 Correspondance des modules

| Paquet Swift | Remplace | Contenu |
|---|---|---|
| `FlickCore` | `crates/core` | Modèle (`MediaItem`, `ItemRef`, `MediaSource`, streams, `Settings`, `PersonalSettings`…), codes d'erreur (`codes.rs`, `ERROR_IDENTIFIER.md`), contrat `MediaProvider`. Aucune E/S. |
| `FlickNet` | `crates/net` | Politique HTTP (timeouts, proxy, famille IP, certificats auto-signés, masquage des tokens dans les logs). |
| `FlickProviders` | `providers/*` | Jellyfin (y compris Quick Connect), Plex (connexion par PIN, Plex Home, Watchlist), TMDB. Fixtures JSON reprises des tests Rust. |
| `FlickCatalog` | `crates/catalog` | Multiserveur, fusion des doublons (`merge.rs`), cache avec TTL. |
| `FlickPlayback` | `crates/playback` | Moteur de décision pur + `ClientProfile`, plus l'étape de choix d'engin. |
| `FlickCapabilities` | `crates/capabilities` | Sondes Apple : EDR / `eligibleForHDRPlayback`, `VTIsHardwareDecodeSupported`, canaux et route audio. |
| `FlickPlayer` | `crates/player`, `crates/mpv` | Session, `PlayerEngine` (mpv / AVPlayer), réconciliation, rapports de progression, PiP, AirPlay. |
| `FlickStorage` | `crates/storage` | `servers.json`, `profiles.json`, réglages (JSON atomiques), Trousseau, cache métadonnées SQLite (GRDB), cache images, PIN Argon2id (swift-sodium). |
| `FlickServer` | `flickserver`, `flicksync`, `flickdd` | Invitations, JWT HS256 (CryptoKit), FlickSync (WebSocket `URLSessionWebSocketTask`, `SyncEngine` pur, `RoomState`), FlickDD (`URLSession` en arrière-plan sur iOS, reprise par Range). |
| `FlickUI` | `ui/src` | Design system (`components/tv`), cadres (barre latérale, onglets, Flick Frame), navigation par focus, écrans (`features/*`). |
| App (cible multiplateforme) | `app/` | Point d'entrée, scènes, fenêtres macOS ; aucune logique métier. |

### 4.5 Correspondances techniques

| Desktop | Swift |
|---|---|
| Norigin + `nav/input.ts` (clavier, manette, télécommande) | Système de focus SwiftUI (natif sur tvOS) + routeur d'actions maison (`move`, `activate`, `back`, `playPause`, `seek`, `menu`) alimenté par GameController et le clavier |
| Motion (ressorts `focusSpring`, `panelSpring`, `pillSpring`, `enter`, `ambientFade`) | `Animation.spring` aux mêmes paramètres, `matchedGeometryEffect` pour la pilule et l'avatar qui vole |
| Verre (`backdrop-filter` blur 36 px + saturation 1,6 + liseré) | **Verre natif SwiftUI** (`glassEffect`, `GlassEffectContainer`), décision de l'auteur : plus optimisé et plus natif. *Frosted glass* off → surfaces opaques. Bonus : contrairement à la WebView, le verre peut flouter la vidéo sous les commandes du lecteur. |
| `palette()` Rust + `AmbientBackdrop` | Même algorithme de palette porté en Swift, fond flouté et assombri, luminance plafonnée à 7,5 % |
| Intro Remotion (`features/intro`, `mark.ts`, `wordmark.ts`) | Même animation refaite en SwiftUI (`Canvas` / `Path`), non passable |
| Trousseau / keyring | Keychain (`kSecClassGenericPassword`) |
| Protocole `oneshot-img` + CSP | Chargeur d'images avec cache disque plafonné (*Artwork cache*) |
| Polices de sous-titres installées | macOS : polices installées ; iOS / tvOS : polices système + quelques polices embarquées |

## 5. Ce qui change par rapport au desktop (et pourquoi)

Ces entrées vont dans le registre de parité dès le départ :

| Élément desktop | Sur Apple | Raison |
|---|---|---|
| Chromecast | supprimé | décision de l'auteur |
| Mise à jour intégrée, *Settings › Updates*, invite de mise à jour | supprimés | App Store |
| Pile AirPlay maison (HAP, appairage, relais, ffmpeg) | AirPlay natif (§4.3) | pas de processus externes, AirPlay natif disponible |
| *libmpv path*, *Video presentation* | supprimés | MPVKit est embarqué ; présentation gérée par l'app |
| Choix du périphérique audio, mode exclusif | macOS seulement | iOS / tvOS : route audio système |
| Passthrough TrueHD / DTS-HD | impossible | même limite que le desktop macOS |
| Passthrough AC3 / E-AC3 / Atmos | via AVPlayer sur tvOS / iOS ; via mpv `coreaudio` sur macOS | API de plateforme |
| Barre de titre Windows | n/a ; style *overlay* macOS conservé | |
| Fenêtre PiP | PiP système (iOS / iPadOS / tvOS) ; fenêtre réduite + PiP système (macOS) | |
| *Keyboard & Remote* | Siri Remote sur tvOS ; clavier et manette ailleurs | |
| *Display resolution* / *Frame synchronisation* | `AVDisplayCriteria` sur tvOS, en option désactivée par défaut ; options mpv sur macOS | |

Tout le reste est porté à l'identique : serveurs (Jellyfin, Quick Connect,
Plex PIN, plusieurs comptes par serveur, activer / désactiver), Home (Continue
Watching, Next Up, rangées, recommandations), bibliothèques, Films / Séries,
fiche (versions, saisons, épisodes, *Also on*, heure de fin estimée), recherche
et genres, favoris et Watchlist Plex, pages personnes TMDB (clé au Trousseau),
profils (modes A / B / C, PIN Argon2id avec verrouillage croissant, sélecteur
animé, changement rapide), lecteur (menu unique Audio / Sous-titres / Vidéo /
Infos de lecture, qualité, amplification du volume, chapitres, Skip Intro /
Recap / Credits, Up Next avec compte à rebours, prerolls, panneau épisodes,
style des sous-titres avec aperçu, overlay de debug), Watch Together complet
(salon, participants, chat, hôte, dérive, reconnexion, tous les cas limites
de `FLICKSYNC_INTEGRATION.md`), téléchargements FlickDD et lecture hors ligne,
Admin (tâches, scan de bibliothèque), Debug / diagnostics, tous les réglages
de `settings.rs` qui ont un sens sur Apple.

## 6. Garantir la parité : le registre

`docs/parity.md` liste **chaque** élément du desktop : commande Tauri, écran,
composant `components/tv`, ligne de réglage, cas limite documenté. Chaque
ligne a un statut : `todo`, `ported`, `adapted (raison)` ou `dropped (raison)`,
et pointe vers le code Swift correspondant. Chaque chantier :

1. remplit d'abord sa partie du registre **en lisant le code desktop**, pas
   les docs seules ;
2. porte les tests Rust correspondants en Swift Testing (353 tests au total,
   dont le moteur de décision, la fusion du catalogue, l'invitation, le PIN, la
   synchro FlickSync et les fixtures Jellyfin / Plex) ;
3. ne se clôt qu'avec zéro `todo` dans sa partie.

## 7. Découpage en chantiers

Chacun a son propre plan et donne une app qui compile et tourne sur les
quatre plateformes.

1. **Socle** : projet (cibles iOS / iPadOS / tvOS / macOS, visionOS retiré),
   paquets, `FlickCore`, `FlickNet`, providers Jellyfin et Plex, catalogue,
   stockage, design system, cadres bureau et iPhone, écrans Servers / Home /
   Libraries / grille / fiche / Search / Settings (sections hors lecture).
2. **Lecteur** : spike MPVKit (HDR, PiP), capacités, moteur de décision et
   choix d'engin, `PlayerEngine` mpv et AVPlayer, réconciliation, interface du
   lecteur complète, PiP, AirPlay, réglages de lecture / audio / vidéo /
   sous-titres.
3. **Profils, favoris, personnes** : profils A / B / C, PIN, sélecteur,
   favoris et Watchlist, pages personnes TMDB.
4. **Flick Frame** : barre d'onglets tvOS, intro, focus partout, cible tvOS
   complète, Flick Frame sur macOS et iPad, manettes.
5. **Flick Server** : invitations, Watch Together (FlickSync), téléchargements
   (FlickDD) et hors ligne, Admin, Debug, licences, préparation App Store.

Si un chantier soulève une question que ce document ne tranche pas, on en
discute avant son plan.

## 8. Vérification

- `swift test` sur chaque paquet ; tests de l'app par `xcodebuild test` sur
  les simulateurs iOS 27 et tvOS 27 et sur macOS.
- Claude compile et lance l'app dans les simulateurs et prend des captures ;
  **l'auteur juge le rendu** (animations, vidéo, HDR) sur ses appareils.
- Tests « live » contre de vrais serveurs, ignorés par défaut, comme dans le
  desktop : variables `FLICK_JELLYFIN_URL`, `FLICK_JELLYFIN_USER`,
  `FLICK_JELLYFIN_PASSWORD`, `FLICK_PLEX_URL`, lues depuis un fichier
  `.env.local` **ignoré par git**. Serveur Jellyfin de test fourni par
  l'auteur ; ses identifiants ne sont jamais écrits dans le dépôt.

## 9. Laissé au constructeur

- Les noms exacts des types Swift et la découpe interne des paquets.
- Le schéma GRDB du cache, tant qu'il respecte le TTL des réglages.
- Les variantes de verre natif (`regular`, `clear`, teinte) à employer pour
  chaque surface `glass` / `glass-strong` du desktop.

## 10. Identité de l'app

- Bundle ID **`com.seoloon.flick`**, le même sur les quatre plateformes
  (achat universel), équipe **G7UL7XV2ZF**.
- Ce compte Apple Developer appartient à un ami de l'auteur. On ne touche à
  rien d'autre que Flick. Les certificats et la distribution passent par cet
  ami. La vérification courante se fait dans les simulateurs, qui ne demandent
  aucune signature.
- Aucune *capability* à cocher sur le portail. Tout se règle dans Xcode :
  modes d'arrière-plan *Audio, AirPlay, and Picture in Picture* (iOS / tvOS),
  bac à sable avec connexions sortantes (macOS), `NSLocalNetworkUsageDescription`
  (serveurs Plex / Jellyfin sur le réseau local), `GCSupportedGameControllers`,
  schéma d'URL `flickserver://` pour les invitations.
