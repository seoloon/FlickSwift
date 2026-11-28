# Chantier 5 — Flick Server : plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** tout ce que le desktop fait avec Flick Server existe sur Apple :
- un lien d'invitation `flickserver://` (adresse + clé) gardé au Trousseau, testé pas à pas (« Test Connection ») ;
- Watch Together complet : salon, participants, hôte, chat, dérive corrigée, reconnexion, tous les cas limites de `FLICKSYNC_INTEGRATION.md` ;
- téléchargements FlickDD reprenables (session `URLSession` d'arrière-plan sur iOS / iPadOS) et lecture hors ligne par le lecteur existant ;
- Admin (tâches, scan de bibliothèque), Diagnostics (journaux, appareil, dernière lecture, salon) ;
- la section *Flick Server* des réglages (onglets Connection / Watch Together / Downloads), les lignes *Advanced › Diagnostics*, les entrées de navigation Watch Together et Admin, les boutons Watch room / Chat du lecteur ;
- les points de préparation App Store qui sont du code.

**Architecture:**
- Nouveau paquet Swift **`FlickServer`** (spec §4.4), sans interface, dépendant de `FlickCore`, `FlickNet`, `FlickStorage` seulement. Trois dossiers, un par crate remplacé :
  - `Link/` ← `crates/flickserver` (invitation, clé, JWT HS256 par CryptoKit) + `flicksync/src/diagnose.rs` ;
  - `Sync/` ← `crates/flicksync` (protocole, `SyncEngine` pur, `RoomState`, `FlickSyncClient` sur `URLSessionWebSocketTask`) ;
  - `Downloads/` ← `crates/flickdd` (modèle, API, `DownloadManager`, transport `URLSession`) + `LocalLibrary` (port de `app/src/offline.rs`).
- La colle de l'app (`app/src/{flicksync,downloads,offline}.rs`) devient des services `@MainActor @Observable` dans `FlickUI` (`WatchHub`, `DownloadsService`, `OfflineWatcher`), portés par `AppModel`, parce qu'ils touchent le lecteur, le catalogue et les images.
- `AdminProvider` rejoint `FlickCore` (contrat) et `FlickProviders` (Jellyfin, Plex), comme `PlaybackProvider` au chantier 2.
- Le lecteur ne sait rien de FlickSync : `RoomPlayback` (FlickUI) implémente `PlaybackController` sur `PlayerSession`, et `PlayerModel` passe ses commandes par `WatchHub.intercept` (un seul site, comme `Hub::intercept`).

**Tech Stack:** Swift 6 (concurrence stricte), SwiftUI, CryptoKit (`HMAC<SHA256>`), Foundation (`URLSessionWebSocketTask`, `URLSession` d'arrière-plan, `FileHandle`), Network (`NWPathMonitor`, `IPv4Address` / `IPv6Address`), OSLog (`OSLogStore`), AppKit (`NSWorkspace`), Swift Testing.

**Spec:** `docs/superpowers/specs/2026-11-14-flick-swift-design.md` (§2, §4.4, §5, §7 chantier 5, §10). Lire aussi `docs/HANDOFF.md` (§2 à §4) et le registre `docs/parity.md` (lignes du chantier 5 : `awk -F'|' '$4 ~ /^ *5 *$/' docs/parity.md`, 136 lignes).

**Source desktop** (`DESK/`) : sur ce PC `D:\DEV\FlickDesktop` (Git Bash : `/d/DEV/FlickDesktop`), sur le Mac `/Users/seoloon/Documents/GitHub/Projets perso/flick_desktop`. Protocole serveur : `D:\DEV\FlickServer\docs\{protocol,flickdd-integration,client-invitation}.md` (le desktop prime en cas d'écart). Fichiers du chantier :
- `crates/flickserver/src/{invite,key}.rs` ; `crates/flicksync/src/*`, `crates/flicksync/tests/{diagnose,session}.rs` ; `crates/flickdd/src/*`, `crates/flickdd/tests/download.rs` ;
- `crates/providers/{jellyfin,plex}/src/admin.rs`, `crates/core/src/provider.rs` (`AdminProvider`), `crates/catalog/src/lib.rs` (`set_local`, `set_offline`) ;
- `app/src/{flickserver,flicksync,downloads,offline,diagnostics}.rs`, `app/src/commands/{flicksync,flickserver,downloads,offline,admin,system}.rs` ;
- `ui/src/features/{watch,downloads,server,admin,debug}/*`, `ui/src/shell/navItems.ts`, `ui/src/features/player/PlayerView.tsx` (salon), `ui/src/features/detail/Detail.tsx` (boutons Watch Together / Download), `ui/src/features/settings/Settings.tsx` (section `flickserver`, groupe Diagnostics) ;
- `docs/{FLICKSYNC,FLICKSYNC_INTEGRATION,flickdd-integration}.md`.

## Global Constraints

- **Sur le PC, rien ne compile** (pas de Xcode). Chaque tâche écrit le code et ses tests Swift Testing, se relit pour la compilation Swift 6 (isolation, `Sendable`, `#if os`, `throws(…)` typés), et laisse `swift test` / `scripts/build-all.sh` au retour sur le Mac (HANDOFF §0). Le journal note chaque tâche « non compilée ».
- Cibles iOS / iPadOS / tvOS / macOS **26**. Aucune signature, aucun appareil enregistré. **Aucune nouvelle dépendance** : CryptoKit, Network et OSLog sont du système. Licence MPL-2.0 inchangée.
- **Le desktop prime sur tout nombre deviné** :
  - synchro : < 100 ms ignoré, 100–500 ms ± 2 %, 500–1 500 ms ± 5 %, ≥ 1 500 ms saut ; recul de 3 s entre deux sauts ; saut immédiat dès 250 ms après un ordre ; tic 400 ms ; `sync_report` toutes les 5 s ; ping toutes les 1 s pour les 4 premiers puis toutes les 30 s ; horloge : 8 échantillons, RTT lissé 0,8 / 0,2 ;
  - reconnexion : 0,5 / 1 / 2 / 4 / 8 puis 10 s, ± 20 % ; abandon après 60 s ; première connexion abandonnée après 3 échecs ; poignée de main 10 s ; « au revoir » 2 s ; ouverture du lecteur attendue 20 s ;
  - salon : 200 messages gardés, message de 500 caractères, titre partagé 120, nom 64, jeton 1 h ; bandeau de chat 5 s ;
  - test de connexion : 8 s par étape, écart d'horloge toléré 25 s, `/health` 5 s, salon sonde `DIAGNOSTIC` ;
  - FlickDD : 3 téléchargements à la fois, 8 échecs sans octet → pause, 3 `SOURCE_CHANGED` sans octet → échec, attente `random(0, min(60 s, 1 s · 2ⁿ))`, `TOO_MANY_DOWNLOADS` attend `backoff(min(fails + 3, 6))`, `Retry-After` respecté, silence de 20 s = calage, création 30 s, libération 15 s, plafond 3 600 s, progrès à l'écran toutes les 250 ms, enregistrement au plus toutes les 1 s, 400 épisodes au plus par série, 4 captures en parallèle ;
  - hors ligne : sonde de 4 s par serveur, toutes les 60 s en ligne, 15 s hors ligne ;
  - Diagnostics : lecture toutes les 1 s, 2 000 entrées gardées, 500 affichées, salon toutes les 500 ms ; Admin : relecture 1,5 s après une action ; « Clean » armé 4 s.
- Libellés anglais du desktop mot pour mot via `L("…")` (les messages de `UserMessage`, `InviteError`, du test de connexion et des pannes FlickDD sont du texte desktop, dans `FlickServer`, sans `L`, comme les messages de `FlickError`). Le test `noBareLiteralReachesSwiftUI` reste vert. Chaque message d'erreur garde son code `FLK-SYNC-*`, `FLK-LINK-*`, `FLK-DL-*` (déjà dans `Codes.swift`).
- **Secrets** : le lien, la clé, les JWT et les jetons de téléchargement ne vont jamais dans un log, `downloads.json`, `Debug`, une description (`CustomStringConvertible` les masque) ni l'interface (seule l'adresse en sort, `InvitationInfo`). Toute URL loggée passe par `Redact.tokens` (`token=` y est déjà) ; identifiants de salon et de téléchargement en `privacy: .private`.
- Les closures et délégués confiés aux frameworks (`URLSessionDownloadDelegate`, `NWPathMonitor.pathUpdateHandler`, observateurs `NotificationCenter`) ne sont pas isolés au MainActor (HANDOFF §4) : `@Sendable` / file privée, retour au main par `Task { @MainActor in … }`.
- Documents par `Store` seulement (`downloads.json` comme `settings.json`). Les lancements de démo n'écrivent ni les vrais réglages ni le Trousseau (secrets en mémoire). Drapeaux DEBUG de capture : `-FlickDemoWatch` (salon simulé) et `-FlickDemoDownloads` (file simulée).
- Aucun réseau réel dans les tests : `StubURLProtocol` pour le REST, faux socket et faux transport pour le reste, `ManualClock` / sommeil injecté pour le temps.
- Commits en anglais, `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`, sur la branche `chantier-5-server`.

## Review Focus

1. **Une boucle de rétroaction** : une pause, un saut ou une vitesse appliqués par la salle ne repartent jamais comme commande ; seule une action de la personne part, avec la dernière séquence appliquée, sans être appliquée localement. Test : tâche 7, `remoteChangesAreNeverSentBack`.
2. **Un secret qui fuit** : `downloads.json` contient l'état `done` mais jamais le jeton du grant ; aucune description ni journal ne montre la clé. Test : tâche 9, `aDownloadCompletesAndFreesItsSlot` (assertion `!saved.contains("tok1")`).
3. **Une perte de données à la reprise** : après un arrêt brutal ou un réveil par la session d'arrière-plan, l'offset enregistré ne dépasse jamais les octets sur disque, le `.part` est tronqué à l'offset, un `.part` plus court repart de 0. Test : tâche 10, `relaunchResumesFromThePartFileSize`.
4. **Une coupure réseau dans un salon** : l'état passe à `reconnecting`, le lecteur n'est ni arrêté ni mis en pause, la reconnexion prend un jeton neuf, retrouve le salon sans recharger le titre et se recale. Test : tâche 6, `reconnectsKeepsTheRoomAndResynchronizes`.
5. **Des données hostiles du serveur** : une trame mal formée ou hors limites est jetée sans couper la connexion ni être journalisée en clair ; un `ws_path` ou un chemin de téléchargement venu du serveur ne mène jamais ailleurs que sous l'adresse du lien. Test : tâche 6, `aMalformedFrameKeepsTheConnection`.

## Décisions du plan (D-C5-x)

- **D-C5-1 Paquet** : un seul `FlickServer` (`Link/`, `Sync/`, `Downloads/`), sans dépendance à `FlickCatalog` ni à l'interface ; la colle de l'app va dans `FlickUI` (`Features/{Watch,Downloads,Admin,Debug}`), comme `ProfileService` avait suivi `app/src/state.rs`.
- **D-C5-2 tvOS** : Watch Together, Admin et Diagnostics sont gardés ; **téléchargements et mode hors ligne : `dropped (tvOS ne garantit aucun stockage persistant : seuls Caches et tmp, purgeables à tout moment ; des fichiers de plusieurs Go y disparaîtraient sans prévenir)`**. Sur tvOS, ni onglet Downloads, ni bouton Download, ni barre de téléchargement, ni `OfflineWatcher` (`#if !os(tvOS)`).
- **D-C5-3 Transferts** : iOS / iPadOS : `URLSessionConfiguration.background(withIdentifier: "com.seoloon.flick.downloads")` (`isDiscretionary = false`, `sessionSendsLaunchEvents = true`), une tâche de téléchargement par segment, jeton dans `?token=` **et** l'en-tête (le serveur préfère l'en-tête) ; segment = `chunk_bytes` app active, `max_range_bytes` app inactive (le système espace les relances de tâches en arrière-plan ; ≥ `chunk_bytes`, donc la règle des 120 requêtes / min tient). macOS : `.default`, même moteur. Calage = `timeoutIntervalForRequest = 20` (délai entre deux paquets). **Adapté** : le « bloc » de §10 est le segment (une tâche d'arrière-plan rend un fichier entier) ; un segment coupé est redemandé depuis l'offset local, au plus `chunk_bytes` perdus.
- **D-C5-4 Emplacement** : `Application Support/Flick/Downloads/` (pas Caches : purgeable), `isExcludedFromBackup`, protection `.completeUntilFirstUserAuthentication` sur iOS (écritures d'arrière-plan écran verrouillé). Les enregistrements gardent des **noms** relatifs à ce dossier (le chemin du conteneur iOS change à chaque mise à jour). *Open folder* : macOS `NSWorkspace.shared.activateFileViewerSelecting` ; iOS `dropped (le dossier est privé à l'app, invisible dans Fichiers)`, la ligne *Folder* aussi.
- **D-C5-5 `seal` / `relay`** : `dropped` (chiffrement AES-CTR des fichiers + relais de lecture en boucle locale). Remplacés par le bac à sable et la Protection des données ; un fichier en clair se lit directement par mpv comme par AVPlayer, sans serveur local (qui demanderait l'entitlement `network.server` sur macOS) et la déclaration de chiffrement reste exemptée. Coût si l'auteur le refuse : sur macOS, une copie tirée du conteneur reste lisible ; il faudrait porter `Seal` (CommonCrypto CTR) et un relais `NWListener`.
- **D-C5-6 Conditions** : Wi-Fi seulement par défaut (`allowsExpensiveNetworkAccess` / `allowsConstrainedNetworkAccess` = réglage), nouveau réglage iOS `downloads.cellular` (« Download over cellular », faux). Perte de la condition, Low Power Mode ou chaleur `≥ .serious` : la file est **tenue** (grants libérés, éléments `queued` avec une note), jamais en échec ; reprise seule quand la condition revient. **Adapté** : la batterie faible est représentée par Low Power Mode.
- **D-C5-7 Hors ligne** : `LocalLibrary` est un `PlaybackProvider` (identifiant fixe `00000000-0000-4000-8000-00000000F11C`) qui rend le fichier en `file://`, en lecture directe seulement : le moteur de décision et `PlayerSession` existants choisissent l'engin. Le mode hors ligne fait parcourir au `Catalog` ce seul fournisseur.
- **D-C5-8 WebSocket** : `URLSessionWebSocketTask` avec `Authorization: Bearer` sur la requête ; statut de la poignée de main lu sur `task.response`, code de fermeture sur `task.closeCode`. `FlickSyncClient` est `@MainActor @Observable` (trames rares et petites ; pas de verrous comme le desktop) ; le temps passe par une `Clock<Duration>` injectée.
- **D-C5-9 Liens `flickserver://`** : le schéma est déjà déclaré (`Info.plist`, spec §10). `onOpenURL` ouvre *Settings › Flick Server › Connection* avec le lien déjà saisi ; rien n'est enregistré sans **Connect** (un lien venu d'une page web ne remplace jamais le serveur en silence). Le préfixe historique `flicksync://` reste lu par `Invitation.parse`, sans être déclaré.
- **D-C5-10 Journaux** : OSLog reste la sortie (sous-système `com.seoloon.flick`, catégorie = la cible du desktop). Diagnostics lit `OSLogStore(scope: .currentProcessIdentifier)` (cette exécution seulement, comme l'anneau du desktop). *Log detail* (Normal / Detailed / Everything = `info` / `debug` / `trace`) choisit le niveau minimal affiché et autorise les messages `.debug` de Flick ; `Info.plist` reçoit `OSLogPreferences` (niveau `Debug` gardé en mémoire pour le sous-système), sans quoi `OSLogStore` ne rend pas les messages de débogage.
- **D-C5-11 Admin** : `AdminProvider` dans `FlickCore`, conformité Jellyfin et Plex dans `FlickProviders` ; montré pour un compte connecté `user.isAdmin`, sur les quatre plateformes.
- **D-C5-12 Identité dans un salon** : participant = `Token.sanitizeUserID(Store.identity().deviceId)` ; nom = `flickSync.displayName`, sinon le profil actif, sinon le compte du premier serveur activé, sinon « Flick » (64 caractères).
- **D-C5-13 iPhone** : la barre d'onglets du bas (largeurs égales) ne prend pas Admin ; *Settings › Advanced › Diagnostics* y ajoute « Server Management » quand un compte administre un serveur. Watch Together reste un onglet.

---

### Task 1: Paquet `FlickServer`, invitation, clé et jetons

**Files:**
- Modify: `Packages/FlickKit/Package.swift` (produit et cible `FlickServer` : `["FlickCore", "FlickNet", "FlickStorage"]` ; `FlickServerTests` : `["FlickServer", "FlickCore", "FlickNet", "FlickStorage", "FlickTestSupport"]` ; `FlickUI` et `FlickUITests` dépendent de `FlickServer`)
- Create: `Packages/FlickKit/Sources/FlickServer/Link/{Invitation,SigningKey,Token,ServerLink}.swift`
- Test: `Packages/FlickKit/Tests/FlickServerTests/{InvitationTests,SigningKeyTests,ServerLinkTests}.swift`, `Tests/FlickServerTests/ManualClock.swift` (copie de celle de `FlickCatalogTests`, comme les autres cibles)

**Interfaces:**
- Produces:
  - `public enum InviteError: Error, Equatable, Sendable { case notAnInvitation, missingKey, badKey, badAddress, badPath, badVersion, unsupportedVersion, badTLS; var message: String; var code: Code }` (messages de `invite.rs` mot pour mot ; codes de `invite_code` : `linkNotInvitation`, `linkNewer`, `linkIncomplete`, `linkDamaged`) ;
  - `public struct SigningKey: Sendable, CustomStringConvertible { let kid, serverID: String; static func parse(_ s: String) throws(KeyError) -> SigningKey }` (`kid:server_id:secret`, le secret est tout ce qui suit le 2e `:`, ≥ 32 caractères ; identifiants `[A-Za-z0-9._:@-]{1,128}` ; `description` sans le secret) ;
  - `public struct Invitation: Sendable, CustomStringConvertible { static func parse(_ s: String) throws(InviteError) -> Invitation; var link: String; var host: String; var address: String; var tls: Bool; var baseURL: URL; var isInsecureRemote: Bool; let key: SigningKey }` : analyseur écrit à la main, port ligne à ligne de `invite.rs` (`normalize_prefix`, `normalize_authority`, `param`, `is_local`) ; base64url **sans** remplissage (un `=` → `badKey`) ; IPv4 / IPv6 par `Network.IPv4Address` / `IPv6Address` (privé, boucle, lien local ; `fc00::/7`, `fe80::/10`) ; nom nu, `.local`, `.lan`, `.home.arpa` sont locaux ;
  - `public struct Identity: Sendable { var userID, displayName: String }`, `public enum Token { static func sanitizeUserID(_:) -> String; static func mint(key: SigningKey, who: Identity, ttl: Int, now: Int) -> String }` : HS256 par `HMAC<SHA256>` de CryptoKit ; en-tête `{alg: HS256, typ: JWT, kid}` ; revendications `sub`, `server_id`, `aud: "flicksync"`, `name` (64 caractères), `perms: ["rooms:create", "rooms:join", "chat:send", "downloads:create"]`, `iat`, `exp` ; JSON à clés triées ;
  - `public struct InvitationInfo: Equatable, Sendable { address, tls, insecureRemote }` ; `public struct ServerLink: Sendable { static let entry = "flickserver-invite"; init(secrets: any SecretsBackend); func stored() -> Invitation?; func save(_:) throws(FlickError); func clear() throws(FlickError) }` (un lien qui ne s'analyse plus compte comme aucun, journalisé sans son contenu). **Adapté** : pas de migration `flicksync-invite` / `flicksync-key`, que Flick Swift n'a jamais écrits (spec §1, aucun partage avec le desktop).

- [ ] **Step 1: tests** (port de `invite.rs`, 13 tests, et `key.rs`, 4 tests, mêmes assertions) : `theServersExampleIsParsedAndReproducedIdentically` (lien `LINK` du desktop, `baseURL == https://sync.example.com/`, `link == LINK`), `linksFromBeforeTheRenameAreReadAndWrittenWithTheNewScheme`, `pastedWhitespaceIsTolerated`, `anIPv6HostWithAPortOverPlainHTTP`, `unknownParametersAreIgnored`, `theHostIsLowercased`, `refusedLinksSayWhy`, `aProxyPrefixIsKeptInTheBaseURLTheAddressAndTheLink` (`https://flick.example.com/services/api/v1/rooms`), `invalidPrefixesAreRefused` (les 9 chemins), `badPortsAndHostsAreRefused` (les 11 autorités), `unreadableKeysAreRefused`, `plainHTTPIsOnlyAcceptableOnALocalNetwork` (les 8 hôtes locaux), `theSecretNeverShowsInDescriptions` ; `keyParsingRequiresAllPartsAndARealSecret`, `mintedTokenHasTheClaimsFlickSyncRequires` (`exp == 1_790_003_600`), `signatureIsStandardHMACSHA256` (recalcul indépendant), `userIDsAreSanitized` (`"a b/c<d>" → "abcd"`, `"///" → "flick"`, 128 caractères). `ServerLinkTests` (`MemoryBackend`) : `aSavedLinkRoundTrips`, `aSavedLinkThatNoLongerParsesCountsAsNone`.
- [ ] **Step 2:** écrire les types, puis `Package.swift`.
- [ ] **Step 3:** Commit `feat(server): FlickServer package, invitation links and HS256 tokens`.

### Task 2: Protocole FlickSync et messages pour la personne

**Files:**
- Create: `Packages/FlickKit/Sources/FlickServer/Sync/{SyncProtocol,SyncErrors}.swift`
- Test: `Packages/FlickKit/Tests/FlickServerTests/{SyncProtocolTests,SyncErrorsTests}.swift`

**Interfaces:**
- Produces (port de `protocol.rs` et `errors.rs`, clés JSON du serveur en `snake_case`) :
  - `SyncProtocol.version = 1`, `maxPositionSecs = 7 × 24 × 3600`, `rateRange = 0.25...4.0`, `static func validID(_:) -> Bool` (`[A-Za-z0-9._:-]{1,128}`) ;
  - `enum SyncProvider { jellyfin, plex }`, `enum MediaType { movie, episode }`, `struct MediaRef: Codable, Hashable, Sendable { provider, serverID, mediaID, mediaType, seasonID?, episodeID?, title?, durationSecs?; func validate() throws(SyncError) }`, `enum PlayState { playing, paused }`, `struct PlaybackSnapshot { state, position, rate, serverTime: Double, sequence: UInt64 }`, `enum Presence`, `struct Participant`, `enum ControlMode { everyone, hostOnly }` (`host_only`), `struct RoomView`, `struct ChatMessage { id: UInt64, senderID, senderName, text, timestamp }`, `enum Correction { adjustRate(rate:durationMs:sequence:), seek(position:sequence:) }`, `enum PlaybackKind`, `enum ServerMessage` (mêmes cas que le desktop, dont `unknown(String)` coupé à 64 caractères) ;
  - `static func parse(_ text: String) throws(SyncError) -> ServerMessage` : enveloppe `{protocol_version, type, payload}`, version ≠ 1 → `incompatibleVersion`, champs inconnus ignorés, instantanés et corrections validés (finis, dans les bornes) ;
  - `enum ClientMessage { ping, selectMedia, play, pause, seek, rate, syncRequest, syncReport, chat, updateRoom, closeRoom, leave; var json: String }` (types `playback_play`…, `leave_room` ; un optionnel absent n'est pas écrit, jamais `null`) ;
  - `enum SyncError: Error { protocol(String), incompatibleVersion, network(String), unauthenticated, notConfigured, noRoom, server(code: String); var userMessage: UserMessage }`, `enum UserMessage: String, Sendable` (14 cas `snake_case`) avec `text` mot pour mot et `code` (table `sync_code` → `FlickCode.sync*`), `static func forServerCode(_:) -> UserMessage`.

- [ ] **Step 1: tests** (port de `protocol.rs`, 9 tests, et `errors.rs`, 1 test) : `parsesAPauseBroadcast`, `parsesRoomStateAndIgnoresUnknownFields`, `unknownTypesAreIgnoredNotErrors`, `rejectsMalformedFrames`, `rejectsHostileValues` (position -1, vitesse 99, 1e300, `media_id` `http://evil/x`), `rejectsOtherProtocolVersions`, `correctionsAreValidated`, `clientMessagesDropNullOptionsAndCarryTheVersion`, `mediaIDsAreChecked` ; `serverCodesMapToFriendlyMessages` ; plus `everyMessageHasItsDocumentedCode` (les 14 paires de `CODES` de `watch/store.ts`).
- [ ] **Step 2:** écrire les types (décodage par `CodingKeys` explicites ; aucun `JSONDecoder.keyDecodingStrategy` global, qui casserait `server_id` / `serverID`).
- [ ] **Step 3:** Commit `feat(sync): FlickSync wire protocol and user messages`.

### Task 3: `SyncEngine` et `ClockSync` (pur)

**Files:**
- Create: `Packages/FlickKit/Sources/FlickServer/Sync/{SyncEngine,ClockSync}.swift`
- Test: `Packages/FlickKit/Tests/FlickServerTests/SyncEngineTests.swift`

**Interfaces:**
- Produces (port de `sync.rs`, temps en millisecondes `Double` monotones) :
  - `struct SyncConfig: Sendable` (`ignoreMs 100`, `gentleMs 500`, `strongMs 1500`, `gentleMultiplier 0.02`, `strongMultiplier 0.05`, `seekCooldownMs 3000`, `immediateSeekMs 250`, `tickMs 400`, `reportIntervalMs 5000`) ;
  - `enum PlaybackOrigin { user, remoteSync, internalCorrection }`, `enum LocalIntent`, `struct LocalPlayback { ready, position, paused, buffering, rate }`, `enum PlayerAction { seek(Double), setRate(Double), play, pause }`, `struct Evaluation { actions, canonicalPosition, driftMs, multiplier }`, `enum Applied { accepted, stale }` ;
  - `struct ClockSync { mutating func record(sentAt:receivedAt:serverTime:); var hasEstimate; var rttMs: Double?; var offsetMs: Double; func serverNow(_:) -> Double }` (8 échantillons, l'offset du RTT le plus bas, RTT lissé 0,8 / 0,2, échantillon négatif ou non fini ignoré) ;
  - `struct SyncEngine: Sendable { var clock: ClockSync; init(config:); lastSequence; snapshot; mutating setDuration(_:); reset() (garde l'horloge); resyncNow(); mediaChanged(); applySnapshot(_:heartbeat:) -> Applied; applyCorrection(_:now:) -> Applied; canonicalPosition(now:) -> Double?; roomRate; evaluate(_:now:) -> Evaluation; outbound(origin:intent:) -> ClientMessage?; report(_:) -> ClientMessage?; multiplier }`.

- [ ] **Step 1: tests** (port de `sync.rs`, 22 tests, mêmes assertions ; `SERVER_EPOCH = 1_790_000_000_000`, horloge qui associe 0 local à l'époque) : `expectedPositionAdvancesWithTimeAndRate`, `pausedPositionDoesNotAdvance`, `staleSnapshotsAreIgnored`, `staleCorrectionsAreIgnored`, `driftCorrectionThresholds` (table `0, 50 → rien ; 100.5, 300 → ± 0,02 ; 500.5, 1000 → ± 0,05 ; 2000 → saut à 110,0`, en avance et en retard), `correctionIsAMultiplierAroundTheUserRate` (`1.5 × 0.98`, puis retour à 1,5 exactement), `hysteresisAvoidsFlappingAroundTheThreshold`, `hardSeeksRespectTheCooldown`, `aNewCanonicalStateSeeksImmediatelyEvenForModerateDrift`, `pauseFromTheRoomPausesAndLandsOnTheCanonicalPosition` (`[pause, seek(123.4)]`), `joinWhilePausedLoadsPausedAtThePosition` (#2-3), `joinWhilePlayingStartsAtTheDerivedPosition` (`[play, seek(107)]`), `nothingHappensUntilTheMediaIsReady`, `bufferingNeitherCorrectsNorPausesTheRoomAndResyncsAfter` (#4, #9), `serverRateCorrectionTakesOverUntilItExpires`, `remotePauseDoesNotGenerateAPauseCommand`, `internalCorrectionDoesNotGenerateAUserEvent`, `userActionsBecomeCommandsWithTheLastAppliedSequence`, `clockSyncUsesTheLowestRTTSampleAndSmoothsRTT`, `clockSyncIgnoresNonsenseSamples`, `reportsAreSilentWhenNotReadyAndCarrySequenceAndRTT`, `resetForgetsTheRoomButKeepsTheClockEstimate`. Les cas #6-8 (ordres répétés, saut et lecture simultanés) sont tenus par `staleSnapshotsAreIgnored`.
- [ ] **Step 2: moteur** : port ligne à ligne de `evaluate` (ordre des actions compris), `rate_multiplier` (hystérésis : arrêt sous `ignoreMs / 2`), `target_rate` (vitesse du serveur tant qu'elle dure, bornée à 0,25–4).
- [ ] **Step 3:** Commit `feat(sync): the deterministic synchronization engine`.

### Task 4: `RoomState`, REST des salons, recul et `ws_path`

**Files:**
- Create: `Packages/FlickKit/Sources/FlickServer/Sync/{RoomState,SyncConnection}.swift`
- Modify: `Packages/FlickKit/Sources/FlickNet/HTTPClient.swift` (`exchange`)
- Test: `Packages/FlickKit/Tests/FlickServerTests/{RoomStateTests,SyncConnectionTests}.swift`, `Tests/FlickNetTests/HTTPClientTests.swift` (un test)

**Interfaces:**
- Produces:
  - `public func exchange(_ request: URLRequest) async throws(URLError) -> (Data, HTTPURLResponse)` dans `HTTPClient` : même session et même politique, mais **tout** statut est rendu avec son corps (FlickSync et FlickDD lisent `error.code` et `Retry-After`) et l'erreur de transport reste un `URLError` (le test de connexion distingue refus, DNS, TLS, délai) ;
  - `enum ConnectionState { disconnected, connecting, connected, reconnecting, authenticationFailed, unavailable, error }`, `struct PlaybackView`, `struct RoomState: Equatable, Sendable { roomID, shareCode, hostID, you, participants, media, playback, controlMode, chatEnabled, connection, chat, closedReason; isHost; canControlPlayback; mutating apply(_ m: ServerMessage) -> RoomChange; setPlayback(_:); presence(of:) }`, `RoomState.maxChat = 200`, `enum RoomChange { snapshot, participants, host(becameHost:lostHost:), media, playback, settings, chat, closed, none }` (port de `room.rs` : les instantanés de lecture ne sont **pas** appliqués par `apply`, le moteur garde l'ordre des séquences) ;
  - `enum SyncConnection { static func backoffDelay(attempt: Int, jitter: Double) -> Duration; static let giveUpAfter: Duration = .seconds(60); static func wsURL(base: URL, wsPath: String) throws(SyncError) -> URL }` ;
  - `struct JoinedRoom: Decodable, Sendable { roomID, shareCode (défaut ""), participantID, wsPath }`, `struct SyncREST: Sendable { http: HTTPClient; base: URL; func createRoom(token:controlMode:chat:) async throws(SyncError) -> JoinedRoom; func joinRoom(token:code:) async throws(SyncError) -> JoinedRoom; func health() async -> Bool }` (`POST api/v1/rooms` `{control_mode, chat_enabled}` ; `POST api/v1/rooms/{code}/join`, code filtré `[A-Za-z0-9-]`, vide ou > 64 → `ROOM_NOT_FOUND` ; `GET health`, 5 s) ; erreurs comme `error_from` (401 → `unauthenticated` ; un code dans le corps → `server(code)` ; 404 sans code → `ROOM_NOT_FOUND` ; 5xx sans code → `network` ; sinon `HTTP_<n>`).

- [ ] **Step 1: tests** : `room.rs` (7) : `joinGivesOneCanonicalState`, `participantsComeAndGo`, `hostTransferUpdatesPermissionsImmediately` (#13-14), `controlModeDecidesWhetherGuestsMayControlPlayback`, `roomClosureIsRecorded`, `mediaSelectionReplacesTheMedia`, `chatIsBoundedAndDeduplicated` ; `connection.rs` (5) : `backoffGrowsThenPlateaus` (`[500, 1000, 2000, 4000, 8000, 10000, 10000]`), `backoffJitterStaysWithinTwentyPercent`, `websocketURLFollowsTheBaseScheme`, `websocketURLKeepsTheProxyPrefixOfTheBase`, `aHostileWSPathIsRefused` (les 6 chemins) ; plus `restErrorsKeepTheServerCode` (`StubURLProtocol`) et, dans FlickNet, `exchangeReturnsErrorStatusesWithTheirBody`.
- [ ] **Step 2:** écrire les types ; `wsURL` refuse tout chemin hors de `/api/v1/rooms/`, avec `//`, `..`, `?` ou `#`, et garde le préfixe de la base.
- [ ] **Step 3:** Commit `feat(sync): room state, room REST calls and reconnection back-off`.

### Task 5: Test de connexion et service du lien

**Files:**
- Create: `Packages/FlickKit/Sources/FlickServer/Link/{Diagnosis,FlickServerService}.swift`
- Test: `Packages/FlickKit/Tests/FlickServerTests/{DiagnosisTests,FlickServerServiceTests}.swift`

**Interfaces:**
- Consumes: `Invitation`, `ServerLink`, `Token` (tâche 1), `HTTPClient.exchange` (tâche 4).
- Produces:
  - `enum DiagnosisStep: String { config, reach, ready, clock, auth }`, `enum DiagnosisStatus { ok, failed, skipped }`, `struct DiagnosisCheck { step, status, detail }`, `struct DiagnosisReport: Sendable { checks; static func configFailed(_:) -> Self; var reachableAndReady: Bool; var passed: Bool }` (les 5 étapes toujours présentes, « Not tested. » par défaut) ;
  - `enum Diagnosis { static func run(http: HTTPClient, base: URL, token: @Sendable () async throws(SyncError) -> String, now: @Sendable () -> Date = Date.init) async -> DiagnosisReport }` : port de `diagnose.rs`, phrases mot pour mot (`health` : statut `ok` + version ; `ready` : 200 / 503 / 404 / autre ; horloge depuis l'en-tête `Date`, ± 25 s, « ahead of » / « behind » ; clé : `GET api/v1/rooms/DIAGNOSTIC`, 401 → `explainRejection(message)`, 403, 5xx, sinon ok) ; `describeTransport` **adapté** : choisi sur `URLError.code` (`.timedOut` ; codes TLS / certificat ; `.cannotFindHost`, `.dnsLookupFailed` ; `.cannotConnectToHost` ; sinon générique) au lieu du texte de l'erreur ; `ws`/`wss` sondés en `http`/`https` ;
  - `struct InvitationAdded { info: InvitationInfo; saved: Bool; report: DiagnosisReport }` ;
  - `@MainActor @Observable public final class FlickServerService { init(link: ServerLink, http: @escaping @MainActor () -> HTTPClient, identity: @escaping @MainActor () -> Identity, enabled: @escaping @MainActor () -> Bool); private(set) var info: InvitationInfo?; var invitation: Invitation? ; func add(link: String) async throws(InviteError) -> InvitationAdded; func clear(); func diagnose() async -> DiagnosisReport; func token() -> String? }` (`add` n'enregistre que si `reachableAndReady` ; `diagnose` sans lien ou désactivé : `configFailed` avec « Watch together isn't set up. » ; jeton de 1 h) ;
  - `static func identity(displayName: String?, profileName: String?, accountName: String?, deviceID: String) -> Identity` (D-C5-12).

- [ ] **Step 1: tests** : `diagnose.rs` (4) : `rejectionsPointAtThePartOfTheKeyToCheck`, `skewIsSignedFromOurPointOfView`, `websocketAddressesAreProbedOverHTTP`, `anIncompleteSetupReportsEveryStep` ; `tests/diagnose.rs` (7, `StubURLProtocol` routé par chemin) : `aHealthyServerPassesEveryStep` (« 1.2.3 », horloge sautée sans `Date`), `aServerBehindAProxyPrefixIsReachedUnderThatPrefix` (`/sync/health`…), `aRejectedKeySaysWhichPartToCheck` (« new invitation link », `reachableAndReady`), `aServerWithoutKeysIsReportedBeforeAuthIsBlamed`, `somethingThatIsNotFlickSyncIsNotMistakenForIt` (« isn't FlickSync »), `aSkewedClockIsNamed` (`Date: Tue, 15 Nov 1994 08:12:31 GMT` → « ahead of »), `nothingListeningIsAReachFailure` (le bouchon lève `URLError(.cannotConnectToHost)`) ; service : `addingKeepsTheLinkOnlyWhenTheServerIsReady`, `infoNeverCarriesTheKey`, `theNameFallsBackToProfileThenAccountThenFlick`.
- [ ] **Step 2:** écrire `Diagnosis` puis le service (lien au Trousseau par `ServerLink`, jamais rendu à l'interface).
- [ ] **Step 3:** Commit `feat(server): step-by-step connection test and the invitation service`.

### Task 6: `FlickSyncClient` — session, WebSocket, reconnexion

**Files:**
- Create: `Packages/FlickKit/Sources/FlickServer/Sync/{FlickSyncClient,SyncSocket,WebSocketConnection}.swift`
- Test: `Packages/FlickKit/Tests/FlickServerTests/{SyncSessionTests,FakeSyncServer}.swift`

**Interfaces:**
- Consumes: tâches 2 à 4.
- Produces:
  - `@MainActor public protocol PlaybackController: AnyObject { func local() -> LocalPlayback; func play(); func pause(); func seek(_ secs: Double); func setRate(_ rate: Double); func load(_ media: MediaRef) async -> LoadResult; func unload() }`, `enum LoadResult { loaded, unavailable, failed(String) }` ;
  - `enum SocketFrame { text(String), closed(code: Int) }`, `protocol SyncSocket: Sendable { func send(_ text: String) async throws; func receive() async throws -> SocketFrame; func close() }`, `enum ConnectFailure: Error { unauthenticated, roomGone, retry(String) }`, `protocol SyncSocketFactory: Sendable { func connect(_ url: URL, token: String) async throws(ConnectFailure) -> any SyncSocket }` ; `WebSocketConnection` (D-C5-8 : 10 s pour la poignée de main ; 401 / 403 → `unauthenticated`, 404 / 410 → `roomGone`, le reste → `retry` sans l'URL ; code de fermeture inconnu = 1006 ; pings du protocole WebSocket laissés à `URLSession`) ;
  - `public enum ClientEvent: Sendable { notice(UserMessage), mediaUnavailable(title: String?), left(reason: String?) }`, `struct SyncDebugInfo: Codable { connection, roomID, participantID, rttMs, canonicalPosition, localPosition, driftMs, correctionRate, sequence, lastServerEvent }` (réponse de `flicksync_debug`) ;
  - `@MainActor @Observable public final class FlickSyncClient { init(rest: SyncREST, base: URL, token: @escaping @Sendable () async throws(SyncError) -> String, sockets: any SyncSocketFactory, controller: any PlaybackController, clock: any Clock<Duration> = ContinuousClock(), config: SyncConfig = .init(), jitter: @escaping @Sendable () -> Double = { .random(in: 0..<1) }, onEvent: @escaping @MainActor (ClientEvent) -> Void); private(set) var room: RoomState?; var inRoom: Bool; func debug() -> SyncDebugInfo; func available() async -> Bool; func createRoom(_ mode: ControlMode) async throws(SyncError) -> RoomState; func joinRoom(_ code: String) async throws(SyncError) -> RoomState; func selectMedia(_:) throws(SyncError); func userPlay/userPause/userSeek(_:)/userRate(_:) throws(SyncError); func resyncMedia() throws(SyncError); func sendChat(_:) throws(SyncError); func updateRoom(controlMode:chatEnabled:) throws(SyncError); func closeRoom() throws(SyncError); func leave() async }`.

- [ ] **Step 1: tests** (faux serveur scripté derrière `SyncSocketFactory` ; `ManualClock`) : port de `tests/session.rs` (4) : `followsTheRoomWithoutEchoingRemoteChanges` (code `ROOM-1`, chargement puis saut vers ~50, pause distante non renvoyée, séquence 2 < 4 ignorée, `userSeek(42.5)` part avec `"sequence":4` sans saut local, `leave` envoie `leave_room`), `reconnectsKeepsTheRoomAndResynchronizes` (état `reconnecting`, pas d'`unload`, 2e connexion, recalage sans recharger), `missingMediaKeepsUsInTheRoom` (#5), `roomClosureReturnsToTheLobbyAndNonHostsCannotPickMedia` (#15, `left("host_closed")`) ; plus `aMalformedFrameKeepsTheConnection` (#26), `hostNeverStartingSendsNothing` (#1), `staleRoomStateAfterReconnectIsIgnored` (#12), `downForSixtySecondsGivesUp` (#10-11 : recul 0,5 / 1 / 2 / 4 / 8 / 10 s, jeton neuf à chaque essai, `unavailable` après 60 s), `aRefusedTokenIsRefreshedOnceThenTheSessionEnds` (#17 : `authenticationFailed`, `sessionExpired`, `left("authentication_failed")`), `firstConnectionGivesUpAfterThreeAttempts` (#16), `replacedByAnotherDeviceDoesNotReconnect` (4001 : `left("replaced")`), `closeCodesEndTheSession` (4002 `removed`, 4003 raison du `room_closed` sinon `closed`, 1008 `refused`), `aDroppedSocketIsJustADrop` (#22 : fermeture 1006 → reconnexion, rien n'est envoyé au serveur).
- [ ] **Step 2: session** : port de `client.rs` (`run`, `run_socket`, `on_text`, `apply`, `accept_snapshot`, `begin_load`, `on_loaded`, `drive`, `finish`) dans une seule `Task` par salon, annulée par `leave` après 2 s d'au revoir. Points à garder : jeton neuf avant chaque connexion ; pendant une attente, seul `leave` est honoré ; `CONTROL_DENIED`, `INVALID_SEQUENCE`, `NO_MEDIA` → `sync_request` ; une trame mal formée est jetée et journalisée **sans contenu** ; version incompatible → avis + refus ; garde de génération sur les chargements ; `finish` remet le moteur à zéro, `room = nil`, `controller.setRate(1)`, puis `left`. Journal `Logger(subsystem: "com.seoloon.flick", category: "flicksync")`.
- [ ] **Step 3:** Commit `feat(sync): the watch room session over WebSocket`.

### Task 7: Watch Together dans l'app (`WatchHub`, `RoomPlayback`)

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Watch/{WatchHub,RoomPlayback,MediaResolver}.swift`
- Modify: `Shell/AppModel.swift` (`server: FlickServerService`, `watch: WatchHub`), `Features/Player/PlayerModel.swift` (le site unique `session.command` passe d'abord par `app.watch.intercept` ; avant `session.play`, `app.watch.routePlay`), `Shell/RootView.swift` (la fenêtre active ouvre le lecteur demandé par la salle)
- Test: `Packages/FlickKit/Tests/FlickUITests/WatchHubTests.swift`

**Interfaces:**
- Consumes: `FlickSyncClient` (tâche 6), `FlickServerService` (tâche 5), `PlayerSession.{liveTiming,nowPlaying,command}`, `Catalog.item`, `AppModel.servers`.
- Produces:
  - `RoomPlayback: PlaybackController` (port d'`AppController`) : `local()` prêt seulement sur le titre de la salle en `playing / paused / buffering` ; `load` résout le titre, rend aussitôt s'il joue déjà ou si l'hôte l'a lancé lui-même, sinon publie `openRequest` et attend l'appel `play` correspondant (porte, 20 s) ; `unload` n'arrête que le titre de la salle ;
  - `enum MediaResolver { static func resolve(_ m: MediaRef, servers: [ServerEntry], item: (ItemRef) async -> Bool) async -> ItemRef?; static func mediaRef(for item: MediaItem, server: ServerDescriptor) throws(FlickError) -> MediaRef }` (même fournisseur **et** même `remoteID`, connexion connectée et activée ; film ou épisode seulement, sinon `syncKind` « Only movies and episodes can be watched together. » ; épisode « Série · Titre » avec `·` U+00B7 ; titre 120 caractères ; durée depuis `runtimeMs`) ;
  - `@MainActor @Observable final class WatchHub { private(set) var status: WatchStatus /* available, configured, inRoom, message */; var room: RoomState?; private(set) var unread: Int; var chatOpen: Bool; private(set) var openRequest: ItemRef?; func refreshStatus() async; func create(hostOnly: Bool) async throws(FlickError); func join(_ code: String) async throws(FlickError); func leave() async; func selectMedia(_ item: ItemRef) async throws(FlickError); func chat(_:) throws(FlickError); func updateRoom(hostOnly: Bool?, chatEnabled: Bool?) throws(FlickError); func closeRoom() throws(FlickError); func resyncMedia() throws(FlickError); var currentItem: ItemRef?; func debug() -> SyncDebugInfo?; func routePlay(_ item: ItemRef) async throws(FlickError) -> PlayRoute; func intercept(_ c: PlayerCommand) -> Bool; func hostPlayDone(_:) }` — les commandes `flicksync_*` ; client reconstruit quand l'empreinte `invite|adresse|tls|kid|nom` change, jamais pendant un salon ; erreurs → `FlickError` avec le code de `UserMessage` ; `unread` comme `setRoom` de `store.ts` (croît du nombre de messages nouveaux dans le même salon, 0 quand le chat est ouvert ou le salon quitté) ; `status` : configuré mais injoignable = « unreachable », pas « not set up ».
  - `enum PlayRoute { normal, host, joiner }` : la porte de la salle → `joiner` ; invité → `syncOnlyHostMedia` ; hôte → `selectMedia` puis lecture normale.

- [ ] **Step 1: tests** (doubles existants de `PlayerModelTests`, `FakeProvider`, faux socket de la tâche 6) : `remoteChangesAreNeverSentBack` (pause distante appliquée au lecteur, aucune trame `playback_pause` envoyée), `playerControlsBecomeRoomCommandsOnTheRoomMedia` (#19 : `TogglePause`, `SeekRelative`, `SetSpeed` deviennent `user*` et ne sont pas appliqués ; hors du titre de la salle, contrôle local ordinaire ; `CONTROL_DENIED` → avis), `resolveOnlyMatchesTheSameProviderAndServer` (#23-24 : même identifiant sur un Plex et un Jellyfin, ou sur un autre serveur, jamais retenu), `anUnresolvedTitleKeepsTheRoom` (#5, 25), `aGuestPlayingAnotherTitleIsRefused` (#18), `theHostPlayAnnouncesTheTitle`, `closingThePlayerKeepsTheRoomAndOpenPlayerReloads` (#21), `statusIsUnreachableNotUnsetWhenConfigured` (#16), `unreadCountsOnlyWhileTheChatIsClosed`, `aNewDisplayNameRebuildsTheClientOutsideARoom`.
- [ ] **Step 2:** brancher `AppModel` (statut relu au lancement, quand `flickSync.enabled` change et quand le lien change) et `PlayerModel` (une commande interceptée n'atteint pas `PlayerSession`).
- [ ] **Step 3:** Commit `feat(watch): watch rooms drive the existing player`.

### Task 8: FlickDD — modèle, API, fichiers, recul

**Files:**
- Create: `Packages/FlickKit/Sources/FlickServer/Downloads/{DownloadItem,DownloadAPI,DownloadFiles,DownloadBackoff}.swift`
- Modify: `Packages/FlickKit/Sources/FlickNet/HTTPClient.swift` (`credentialQueryItems` += `"token"` : le jeton de téléchargement ne suit jamais une redirection)
- Test: `Packages/FlickKit/Tests/FlickServerTests/{DownloadAPITests,DownloadFilesTests,DownloadBackoffTests}.swift`, `Tests/FlickNetTests/HTTPClientTests.swift` (un test)

**Interfaces:**
- Produces (port de `item.rs`, `api.rs`, `files.rs`, `backoff` d'`engine.rs`) :
  - `struct DownloadItem: Codable, Identifiable, Sendable` (`camelCase` : `id` (UUID en 32 hex), `backend`, `itemID`, `itemRef`, `title`, `subtitle`, `kind`, `state` (`queued / active / paused / done / failed`), `offset: UInt64`, `size`, `etag`, `filename`, `mime`, `tempName`, `finalName`, `error`, `note`, `speed`, `createdMs` ; `missing` calculé, jamais décodé) ; pas de champ `sealed` (D-C5-5) ; noms relatifs (D-C5-4) ;
  - `struct NewDownload`, `enum DownloadBackend { jellyfin, plex }`, `enum DownloadKind { movie, episode }` ;
  - `enum DownloadFailure: Error, Sendable { http(status: Int, code: String, retryAfter: Int?), network(String), stalled, cutShort, notConfigured(String), disk(String) }` ;
  - `struct Grant: Decodable, Sendable, CustomStringConvertible { url, downloadID, token, size, filename, mime (défaut ""), etag, chunkBytes, maxRangeBytes? }` (description sans jeton) ;
  - `struct DownloadLink: Sendable { http: HTTPClient; base: URL; func resolve(_ path: String) throws(DownloadFailure) -> URL }` (seulement `/api/v1/downloads/…` sans `//`, `..`, `?`, `#`) ;
  - `enum DownloadAPI { static func create(_ link:, jwt:, backend:, itemID:, title:, kind:) async throws(DownloadFailure) -> Grant` (30 s, titre 200 caractères, grant inutilisable si `size == 0`, `chunkBytes == 0` ou `url` ne finit pas par `/file`) ; `static func release(_ link:, _ grant:) async` (15 s, au mieux) ; `static func segmentRequest(_ link:, _ grant:, offset:, end:) throws(DownloadFailure) -> URLRequest` (`Range: bytes=o-e`, `If-Range: <etag>`, `Authorization: Bearer <token>`, et `?token=` pour la session d'arrière-plan) ; `static func parseContentRange(_:) -> (UInt64, UInt64, UInt64)?` ; `static func check(_ response: HTTPURLResponse, body: Data?, grant:, offset:) throws(DownloadFailure) -> UInt64` (rend `Content-Length` ; `200` ou `Content-Range` qui ne commence pas à l'offset ou n'a pas la taille → `http(409, "SOURCE_CHANGED")` ; autre statut → panne lue du corps et de `Retry-After`) }` ;
  - `enum DownloadFiles { static func sanitize(_:) -> String; static let mediaExtensions; static func mediaFilename(_:) -> String; static func uniqueURL(in:name:) -> URL; static func open(_ url: URL, at offset: UInt64) throws -> FileHandle /* crée, tronque à l'offset, se place */; static func size(of:) -> UInt64 }` ;
  - `enum DownloadBackoff { static func delay(failures n: Int, unit: Double) -> Duration }` (`unit` dans `[0, 1)`, plafond `min(60 000, 1 000 × 2^min(n, 16))` ms).

- [ ] **Step 1: tests** : `api.rs` (2) : `contentRangeIsParsed`, `onlyDownloadPathsAreFollowed` ; `files.rs` (4) : `namesAreMadeSafe`, `onlyVideoExtensionsSurvive`, `namesNeverOverwrite`, `openAtDropsBytesPastTheOffset` (`"0123XY"`) ; `engine.rs` (1) : `backoffIsCappedAndJittered` ; plus `segmentRequestCarriesRangeIfRangeAndToken`, `aWholeFileAnswerIsSourceChanged`, `anUnusableGrantIsRefused`, et dans FlickNet `downloadTokenNeverFollowsARedirect`.
- [ ] **Step 2:** écrire les types.
- [ ] **Step 3:** Commit `feat(downloads): FlickDD records, REST calls and file names`.

### Task 9: FlickDD — le gestionnaire de téléchargements

**Files:**
- Create: `Packages/FlickKit/Sources/FlickServer/Downloads/{DownloadManager,SegmentTransport}.swift`
- Modify: `Packages/FlickKit/Sources/FlickStorage/Store.swift` (`public func loadDocument<T: Codable>(_ name: String, default: T) -> T`, `public func saveDocument<T: Codable>(_ value: T, as name: String) throws(FlickError)` : les accès privés actuels rendus publics ; `downloads.json`)
- Test: `Packages/FlickKit/Tests/FlickServerTests/{DownloadManagerTests,FakeFlickDD}.swift`

**Interfaces:**
- Consumes: tâche 8, `Store`.
- Produces:
  - `struct SegmentResult: Sendable { response: HTTPURLResponse; body: URL /* fichier temporaire */; bytes: UInt64 }`, `protocol SegmentTransport: Sendable { func fetch(_ request: URLRequest, download id: String, offset: UInt64) async throws(DownloadFailure) -> SegmentResult; func cancel(download id: String) }` ;
  - `protocol DownloadSource: Sendable { func connect() async throws(DownloadFailure) -> (link: DownloadLink, jwt: String); var directory: URL { get } }` ;
  - `enum DownloadEvent: Sendable { changed(DownloadItem), removed(String) }` ;
  - `actor DownloadManager { static let maxActive = 3; init(source:, transport:, store: Store, sleep: @escaping @Sendable (Duration) async throws -> Void, unit: @escaping @Sendable () -> Double, onEvent: @escaping @Sendable (DownloadEvent) -> Void); func start(); func list() -> [DownloadItem]; func enqueue(_ r: NewDownload) -> DownloadItem; func item(_ id: String) -> DownloadItem?; func pause(_ id: String); func resume(_ id: String); func remove(_ id: String, deleteFile: Bool); func clear(); func fileURL(_ id: String) -> URL? }`.

- [ ] **Step 1: tests** (`FakeFlickDD` : `POST` / `DELETE` par `StubURLProtocol`, segments par un faux transport qui sert `content(size)` avec `Range`, vérifie `If-Range` et `Bearer tok…`, et qu'un crochet `hook(n)` peut casser la n-ième requête ; `CHUNK = 1000`, fichier de 3 500 octets, `ETag "e1"` ; sommeil injecté qui note les durées) — port de `tests/download.rs` (7 sur 9) : `aDownloadCompletesAndFreesItsSlot` (nom « The Long Night (2021).mkv », contenu identique, `.part` renommé, 1 `DELETE`, 1 création, évènement `done`, `downloads.json` contient `"done"` et pas `tok1`), `aServerErrorIsRetriedFromTheLocalOffset` (502 à n = 1, une seule création), `aDeadGrantIsRecreatedAndTheDownloadResumes` (404 à n = 2, deux créations, même ETag, repris sur place), `aForbiddenAccountFailsWithoutRetrying` (403 → `failed` avec erreur), `pausingStopsAndResumingFinishes`, `cancellingDeletesThePartialFile` (`DELETE`, `.part` et enregistrement supprimés), `theSameTitleIsNotQueuedTwice` ; les deux tests du relais sont `dropped` (D-C5-5). Règles du guide : `tooManyDownloadsWaitsWithoutCountingAFailure` (`backoff(min(fails + 3, 6))`, note « Waiting for a free download slot on the server »), `rateLimitedWaitsForRetryAfter`, `sourceChangedRestartsFromZeroAndFailsAfterThree` (partiel supprimé, offset 0, 3e de suite → `failed` « The file keeps changing on the server. »), `aRecreatedGrantCountsAsAFailure`, `rangeNotSatisfiableAtTheEndFinishes`, `eightFailuresWithoutAByteSoftlyPause` (`paused`, « … Resume it when the connection is back. », compteur remis à zéro par un octet), `anEmptyFileFails` (400), `aFirstCreate404SaysDownloadsAreNotAvailable`, `aBackendNotConfiguredFails` (503), `aWrongFinalSizeRestarts`, `atMostThreeRunAtOnceAndGrantsAreCreatedJustInTime`, `pausingReleasesTheGrant`, `oneRequestAtATimePerGrant`.
- [ ] **Step 2: gestionnaire** : port d'`engine.rs` (`open`, `pump`, `worker`, `step`, `create`, `segment`, `finish`, `on_error`, `wait`, `describe`, `enqueue`, `discard`) avec ces adaptations : un segment = un `fetch` (D-C5-3) dont le corps est écrit à l'offset (`DownloadFiles.open`, écriture, `synchronize()` = fsync), puis l'offset avance et l'enregistrement est sauvé (écrire d'abord, sauver ensuite) ; vitesse = octets du segment / durée, lissée `(ancienne + nouvelle × 2) / 3` ; un élément `active` trouvé au démarrage repasse `queued` ; `TOO_MANY_DOWNLOADS` n'est pas un échec ; recréer un grant compte comme un échec et attend son recul ; tout grant abandonné encore vivant est libéré (`release`) d'abord ; le jeton n'est ni sauvé ni journalisé. Messages de `describe` et d'`on_error` mot pour mot, avec leurs codes `FLK-DL-*`.
- [ ] **Step 3:** Commit `feat(downloads): the resumable FlickDD download manager`.

### Task 10: Transferts système, conditions et reprise après arrêt

**Files:**
- Create: `Packages/FlickKit/Sources/FlickServer/Downloads/{URLSessionTransport,DownloadConditions}.swift`
- Modify: `DownloadManager.swift` (`hold`, `connectivityRestored`, reprise des résultats d'arrière-plan), `Packages/FlickKit/Sources/FlickCore/Settings.swift` (`downloads: DownloadSettings { cellular = false }`, clé `downloads`), `FlickSwift/FlickApp.swift` (iOS : `.backgroundTask(.urlSession("com.seoloon.flick.downloads")) { await DownloadsService.shared?.finishBackgroundEvents() }` sur la scène)
- Test: `Packages/FlickKit/Tests/FlickServerTests/{DownloadConditionsTests,URLSessionTransportTests,DownloadResumeTests}.swift`, `Tests/FlickCoreTests/SettingsTests.swift` (un test)

**Interfaces:**
- Produces:
  - `final class URLSessionTransport: NSObject, SegmentTransport, URLSessionDownloadDelegate, @unchecked Sendable` (D-C5-3) : délégué sur une `OperationQueue` privée, jamais le MainActor ; `taskDescription = "<id>:<offset>"` ; `didFinishDownloadingTo` déplace le fichier **avant de rendre la main** vers `Downloads/.segments/<id>-<offset>` ; au réveil, `getAllTasks` rattache les tâches en cours et garde les résultats finis (`pendingResult(id:offset:)`) ; `timeoutIntervalForRequest = 20`, `timeoutIntervalForResource = 3600`, `waitsForConnectivity = true` (macOS), réseaux coûteux / contraints selon `downloads.cellular` ; `.timedOut` → `stalled`, coupure → `network`, statut et corps transmis tels quels ; `static func configuration(cellular: Bool) -> URLSessionConfiguration` ;
  - `static func segmentEnd(grant:, offset:, appActive: Bool) -> UInt64` (`chunkBytes` actif, `max(chunkBytes, maxRangeBytes ?? chunkBytes)` inactif, borné à la taille) ;
  - `struct PathState { satisfied, expensive, constrained: Bool }`, `enum DownloadConditions { static func hold(path: PathState, lowPower: Bool, thermal: ProcessInfo.ThermalState, cellular: Bool) -> String? }` (« Waiting for Wi-Fi », « Waiting for the network », « Paused: Low Power Mode », « Paused: the device is too warm ») ; `final class ConditionMonitor` (`NWPathMonitor`, `NSProcessInfoPowerStateDidChange`, `ProcessInfo.thermalStateDidChangeNotification`) qui appelle `manager.hold(_:)` et, au retour du réseau, `manager.connectivityRestored()` (réveille les attentes, nouvel essai immédiat, recul remis à zéro) ;
  - reprise : au `start`, pour chaque élément non fini, `.part` plus court que l'offset → repart de 0 ; sinon tronqué à l'offset ; un résultat d'arrière-plan fini qui commence à l'offset est ajouté puis l'offset avance (« A background session may have written bytes the app never accounted for »).
  - tvOS : tout le dossier `Downloads/` sous `#if !os(tvOS)` (D-C5-2).

- [ ] **Step 1: tests** : `relaunchResumesFromThePartFileSize` (offset 2 000 et `.part` de 2 500 → tronqué à 2 000 ; `.part` de 1 500 → 0), `aFinishedBackgroundSegmentIsAppendedAfterRelaunch`, `backgroundSegmentsUseTheLargestRange`, `theDownloadTokenTravelsInTheQueryAndTheHeader`, `theSessionWaitsForTheNetworkAndIsNotDiscretionary`, `aStallIsTwentySecondsWithoutData` (`timeoutIntervalForRequest == 20`, `.timedOut` → `stalled`), `conditionsHoldForCellularLowPowerAndHeat` (table), `aHeldQueueReleasesItsGrantsAndNeverFails`, `connectivityWakesTheBackoffAndResetsIt`, `downloadsCellularDefaultsOff`.
- [ ] **Step 2:** écrire le transport et les conditions ; brancher la reprise du `DownloadManager`.
- [ ] **Step 3:** Commit `feat(downloads): background transfers, Wi-Fi and power conditions, relaunch resume`.

### Task 11: Téléchargements dans l'app et mode hors ligne

**Files:**
- Create: `Packages/FlickKit/Sources/FlickServer/Downloads/LocalLibrary.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Downloads/{DownloadsService,OfflineWatcher}.swift`
- Modify: `Packages/FlickKit/Sources/FlickCatalog/Catalog.swift` (`setLocal(_:)`, `local`, `setOffline(_:)`, `isOffline`, `servers` ; les lectures agrégées et `provider(_:)` parcourent le fournisseur local seul hors ligne, et le trouvent par son identifiant en ligne), `FlickStorage/Paths.swift` (`downloads: URL?`, nil sur tvOS, D-C5-4), `Images/ImageLoader.swift` (accepte les URL `file://` de `LocalLibrary`), `Shell/AppModel.swift` (`downloads`, `offline`)
- Test: `Packages/FlickKit/Tests/FlickServerTests/LocalLibraryTests.swift`, `Tests/FlickCatalogTests/CatalogTests.swift`, `Tests/FlickUITests/{DownloadsServiceTests,OfflineWatcherTests}.swift`

**Interfaces:**
- Produces:
  - `LocalLibrary: PlaybackProvider` (port d'`offline.rs`, D-C5-7) : nom « Local », utilisateur « Downloads » ; `libraries` = une bibliothèque « Downloads » (mixte) s'il y a un titre ; `home` = « Downloaded movies » puis une rangée par série ; `items`, `search`, `adjacentEpisodes` dans la même série ; un titre absent → `dlGone` « This download is no longer on this computer. Download it again. » (sur iOS « …on this device… », **adapté**) ; `playbackInfo` en lecture directe seulement ; `stream` → `file://` ; `report` sans effet ; `setPlayed` / `setFavorite` → `unsupported` (« Downloads cannot be marked as watched. », « Downloads cannot be favourited. ») ; `imageURL` → `meta/<id>.<kind>` ; `safeID` (alphanumérique, 1–64) ;
  - `@MainActor @Observable final class DownloadsService { private(set) var items: [String: DownloadItem]; var configured: Bool; private(set) var forbidden: Bool; var directory: URL; func enqueue(_ item: ItemRef) async throws(FlickError) -> [DownloadItem]; func pause/resume(_:); func remove(_ id: String); func clear(); func openFolder() /* macOS */; func download(of ref: ItemRef) -> DownloadItem?; func finishBackgroundEvents() async }` (les commandes `downloads_*` ; `enqueue` : non configuré → `dlNotConfigured` « Downloads need a Flick Server invitation link: add one in Settings › Flick Server. » ; saison / série → leurs épisodes, 400 au plus ; rien → `dlNothing` ; autre type → `dlKind` ; titre / sous-titre comme `request` (« S01E02 · Titre », l'année pour un film) ; capture de l'instantané et des images poster / backdrop / thumb / logo, 4 en parallèle ; `remove` oublie l'instantané et invalide l'élément local ; `clear` vide aussi les fichiers égarés ; un 403 met `forbidden`, qui masque les boutons Download jusqu'au prochain lien, §3.5) ;
  - `OfflineWatcher` : hors ligne si au moins un serveur et aucun `online` / `unauthorized` en 4 s ; au lancement, à chaque changement de `NWPathMonitor`, puis toutes les 60 s (15 s hors ligne) ; au basculement, `catalog.setOffline`, bibliothèques et Home rechargées.

- [ ] **Step 1: tests** : port d'`offline.rs` (2) : `downloadIDsCannotReachOtherFiles`, `theLibraryListsMoviesThenSeriesInOrder` ; `aLocalTitlePlaysItsFileDirectly` ; Catalog (`lib.rs`, partie du chantier 5) : `offlineModeBrowsesOnlyTheDownloads`, `theLocalProviderIsFoundOnlineToo` ; `everyServerOutOfReachIsOffline`, `anUnauthorizedServerIsReachable`, `noServerIsNotOffline` ; `aSeriesQueuesEveryEpisodeUpTo400`, `aForbiddenAccountHidesDownloads`, `removingForgetsTheDetailsAndArtwork`. Le test d'`app/src/downloads.rs` (`parse_key`) est `dropped` avec la clé des fichiers (D-C5-5).
- [ ] **Step 2:** écrire `LocalLibrary`, le service (démarré par `AppModel` hors tvOS, `DownloadManager` sur `Paths.downloads`, identité et jeton par `FlickServerService`) et le guetteur.
- [ ] **Step 3:** Commit `feat(downloads): downloads in the app and offline mode`.

### Task 12: Admin

**Files:**
- Modify: `Packages/FlickKit/Sources/FlickCore/Provider.swift` (`AdminProvider`, `AdminServerInfo`, `AdminSession`, `AdminTask`, `AdminUser`), `Shell/{Navigation,NavItems}.swift` (`Route.admin`, section `admin`, entrée « Admin » après Search, icône `checkmark.shield` ; D-C5-13)
- Create: `Packages/FlickKit/Sources/FlickProviders/Jellyfin/JellyfinAdmin.swift`, `Plex/PlexAdmin.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Admin/{AdminView,AdminModel}.swift`, fixtures `Tests/FlickProvidersTests/Fixtures/{jellyfin,plex}/admin-*.json`
- Test: `Tests/FlickProvidersTests/{JellyfinAdminTests,PlexAdminTests}.swift`, `Tests/FlickUITests/{AdminModelTests,NavItemsTests}.swift`

**Interfaces:**
- Produces:
  - `public protocol AdminProvider: MediaProvider { func serverInfo() async throws -> AdminServerInfo; func sessions() async throws -> [AdminSession]; func users() async throws -> [AdminUser]; func tasks() async throws -> [AdminTask]; func runTask(_ id: String) async throws; func scanLibrary(_ library: ItemRef) async throws; func logs() async throws -> [String] }` (401 / 403 → `forbidden`, jamais contournés) ;
  - Jellyfin (port d'`admin.rs`) : `System/Info` (extras « Local address », « Restart pending », « FFmpeg »), `Sessions?activeWithinSeconds=960`, `Users`, `ScheduledTasks?isHidden=false`, `POST ScheduledTasks/Running/{id}`, `POST Items/{key}/Refresh?Recursive=true&MetadataRefreshMode=Default`, `System/Logs` ; Plex : `/` (« Plex Pass », « Active video transcodes »), `status/sessions` (« Série — Titre »), `accounts` (id > 0, administrateur = id 1), `butler` (« Scheduled » / « Disabled », catégorie « Butler »), `POST butler/{id}`, `GET library/sections/{n}/refresh` (clé `section:` sinon `srvBadSection`), `logs` → `unsupported` « Plex only offers its logs as a zipped download, so they cannot be browsed here. » ;
  - `@MainActor @Observable final class AdminModel { servers; picked; overview: AdminOverview? /* chaque section : Result indépendant */; func load() async; func run(_ label: String, _ action: …) async }` (compte non administrateur → `authNotAdmin` « Your account is not an administrator of this server. ») ;
  - `AdminView` (port d'`Admin.tsx`) : « Server Management », sous-titre mot pour mot, `Segmented` des serveurs s'il y en a plusieurs ; panneaux Server (Name, Version + « Update available », System, extras), Playing Now (« Unknown user », « on {appareil} », « Transcoding », « Nobody is watching right now. »), Libraries (« Scan {nom} »), Scheduled Tasks (état · % · « last run: », Run), Users (« Administrator », « Disabled »), Log Files (20 premiers) ; une section en échec montre son message à sa place ; toast « {label}: started », relecture 1,5 s après ; aucun serveur : « None of your accounts administers a connected server. ».

- [ ] **Step 1: tests** : `jellyfinAdminReadsInfoSessionsTasksUsersAndLogs`, `jellyfinScanAndRunPostTheRightPaths`, `plexAdminMapsButlerAccountsAndSessions`, `plexScanNeedsASectionKey`, `plexLogsAreUnsupported` ; `aForbiddenSectionDoesNotHideTheOthers` ; `NavItemsTests` : `adminShowsForAConnectedAdministrator` (remplace `watchTogetherAndAdminStayHidden`), `adminIsNotATabOnThePhone`.
- [ ] **Step 2:** écrire le contrat, les deux conformités, puis l'écran (verre, `FlickButton`, `Pill`, `Panel` existants).
- [ ] **Step 3:** Commit `feat(admin): server management for administrator accounts`.

### Task 13: Diagnostics et *Advanced › Diagnostics*

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Debug/{DebugView,LogReader}.swift`
- Modify: `Shell/Navigation.swift` (`Route.debug`, section `settings`), `Features/Settings/SettingsSections.swift` (`AboutRows` suivi d'un groupe « Diagnostics »), `FlickSwift/Info.plist` (`OSLogPreferences`, D-C5-10)
- Test: `Packages/FlickKit/Tests/FlickUITests/{LogReaderTests,SettingsTests,NavigationTests}.swift`, `InfoPlistOrientationsTests.swift` (un test)

**Interfaces:**
- Produces:
  - `struct LogEntry: Identifiable { seq, time, level, category, message }`, `enum LogArea` (All, Decisions = `playback`, Player = `avplayer` / `airplay` / `player`, Engine = `mpv`, Servers = `provider`, Capabilities = `capabilities`, Watch = `flicksync`, Library = `catalog`, Cache = `storage` / `images` ; libellés du desktop), `struct LogReader { func pull() -> [LogEntry] /* nouvelles entrées du sous-système depuis la dernière */; static func shown(_ all: [LogEntry], area: LogArea, detail: String) -> [LogEntry] /* 500 plus récentes d'abord, niveau ≥ detail */ }` ; chaque message affiché passe par `Redact.tokens` ;
  - `DebugView` (port de `Debug.tsx`) : titre « Diagnostics », `Segmented` « Logs » / « This Computer » (« This Device » hors macOS, **adapté**) / « Last Playback » / « Watch Room » ; Logs : zone, lignes `heure · catégorie · message` monospaces, couleurs par niveau, « No entries yet. », relève 1 s, 2 000 gardées ; This Computer : rapport de `CapabilityManager` en JSON, « Probe Again » ; Last Playback : `session.stats()` et la dernière décision en JSON ; Watch Room : `watch.debug()` toutes les 500 ms ;
  - groupe « Diagnostics » : `SelectRow` « Log detail » (Normal / Detailed / Everything sur `advanced.logLevel`), `LinkRow` « Open diagnostics » → `.debug` ; sur iPhone, `LinkRow` « Server Management » → `.admin` si un compte administre (D-C5-13).

- [ ] **Step 1: tests** : `areasMatchTheirCategories`, `onlyLevelsAtOrAboveTheDetailAreShown`, `theNewestFiveHundredComeFirst`, `displayedEntriesAreRedacted` (`token=abc` → `token=***`), `advancedEndsWithDiagnostics`, `debugBelongsToSettings`, `infoPlistKeepsDebugLogsInMemory` (`OSLogPreferences` présent pour `com.seoloon.flick`).
- [ ] **Step 2:** écrire le lecteur (`OSLogStore(scope: .currentProcessIdentifier)`, position depuis la dernière date lue), l'écran et les lignes.
- [ ] **Step 3:** Commit `feat(debug): diagnostics screen and the Advanced › Diagnostics rows`.

### Task 14: *Settings › Flick Server* (Connection / Watch Together / Downloads)

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Settings/{FlickServerRows,ConnectionRows,WatchSettingsRows,DownloadsRows}.swift`, `Features/Downloads/DownloadFormat.swift`
- Modify: `Features/Settings/{SettingsView,SettingsSections}.swift` (`SettingsSection.flickserver` « Flick Server » entre Metadata et Profiles ; `moved` += `watch`, `downloads` → `flickserver`), `Shell/Navigation.swift` (`.settings(section:personal:tab:)`, `tab` par défaut `nil` ; motifs `.settings(let …)` mis à jour), `Shell/RootView.swift` (`onOpenURL` `flickserver://`, D-C5-9)
- Test: `Packages/FlickKit/Tests/FlickUITests/{DownloadFormatTests,FlickServerSettingsTests}.swift`

**Interfaces:**
- Produces:
  - `enum DownloadFormat { bytes(_:), eta(_:), remaining(_:), totalRemaining(_:), percent(_:), state(_:), sorted(_:) }` (port de `format.ts`, chaînes mot pour mot) ;
  - onglets (`Segmented`, libellé « Flick Server ») : Connection, Watch Together, Downloads (pas de Downloads sur tvOS) ; sans lien, hors Connection : « No Flick Server is set up yet: add its invitation link in the Connection tab. » ;
  - Connection (port de `Connection.tsx`) : groupe « Invitation » (note mot pour mot ; « Server » `adresse` + « (not encrypted) » ; avis `insecureRemote` mot pour mot ; champ masqué « Invitation link » / « Replace with a new link », `flickserver://…` ; « Connect » / « Connecting… », « Remove Link » ; non enregistré → « Nothing was saved: the server didn't answer or isn't ready yet. Check the link, then try again. » avec `FLK-LINK-006` ; toast « Connected to {adresse} » ; un premier lien allume `flickSync.enabled`) ; groupe « Connection » (note mot pour mot, « Test Connection » / « Testing… », étapes Settings / Server reachable / Server ready / Clock / Sign-in key, ✓ ✗ –, détail sauf ok, puis l'étape en échec ou « Everything checks out. Watch together is ready to use. ») ;
  - Watch Together (port de `WatchSettings.tsx`) : avis « Watch together needs your Flick Server: add its invitation link in the Connection tab first. », groupe « Watch Together » (note mot pour mot, « Enable watch together », « Status » : Off / Available / message / Unreachable / Not set up), groupe « You » (« Name shown to others », « Defaults to your profile name », Save ; vide = `nil`) ;
  - Downloads (port de `Downloads.tsx`) : avis non configuré mot pour mot ; « FlickDD · Queue » (note mot pour mot, « Time left for everything », « Nothing is downloading. », lignes Pause / Resume ou « Try again » / « Cancel and delete », barre, `DownloadFormat.state`) ; « Storage » (note mot pour mot ; Folder et « Open folder » sur macOS seulement, D-C5-4 ; « Used » = tailles finies + offsets ; « Clean » → « Delete everything? », armé 4 s, étiquette « Delete all downloads ») ; iOS : « Download over cellular » (D-C5-6) ; « Downloaded on this computer » (« …on this device » sur iOS, **adapté**) : affiche locale, titre, « sous-titre · taille », « The file is no longer there », Play, Delete ; « No downloaded titles yet. » ;
  - `onOpenURL` : un lien `flickserver://` ouvre `.settings(section: "flickserver", tab: "connection")` avec le champ prérempli, sans l'enregistrer.

- [ ] **Step 1: tests** : port de `format.test.ts` (6) : `formatsSizes` (`0 B`, `1.5 KB`, `4.5 GB`, `250 MB`), `computesProgress`, `saysWhatIsGoingOn` (`1.0 KB of 4.0 KB · 2.0 KB/s · 2 s left`, `Paused · 50 %`…), `estimatesTheTimeLeft` (`1 s`, `45 s`, `2 min`, `1 h 05`), `estimatesTheTimeLeftForTheWholeQueue` (20), `listsRunningDownloadsFirst` ; `theWatchAndDownloadsParamsLandOnFlickServer`, `aFirstSavedLinkTurnsWatchTogetherOn`, `anOpenedLinkFillsTheFieldWithoutSaving`, `tvOSHasNoDownloadsTab`, `cleanNeedsTwoPresses`, `statusTextFollowsTheSwitchAndTheServer`.
- [ ] **Step 2:** écrire les lignes (composants de `SettingsList`, `FlickTextField` masqué, `FlickButton`, `Notice`) ; démo `-FlickDemoDownloads`.
- [ ] **Step 3:** Commit `feat(settings): the Flick Server section`.

### Task 15: Écran Watch Together et entrée de navigation

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Watch/{WatchView,RoomParts,WatchEvents}.swift`
- Modify: `Shell/{Navigation,NavItems,RootView}.swift` (`Route.watch`, section `watch` ; « Watch Together » après Favourites, icône `person.2`, montré si `watch.status.available` ou un salon ; évènements de la salle écoutés toute la vie de l'app)
- Test: `Packages/FlickKit/Tests/FlickUITests/{RoomPartsTests,WatchEventsTests,NavItemsTests}.swift`

**Interfaces:**
- Produces:
  - `WatchView` (port de `Watch.tsx`) : non configuré → `EmptyState` « Watch together », texte mot pour mot, « Set Up » → `.settings(section: "flickserver", tab: "watch")` ; salon d'attente : « Watch Together », « Everyone plays from their own server, in sync. », avis d'indisponibilité, panneau « Create a room » (texte mot pour mot, « Only I control playback » / « Others can still chat and leave. », « Create Room »), panneau « Join a room » (« Room code », `ABCD-1234-WXYZ`, « Join », « Cancel ») ; salon : code + pastille (« Connecting… », « Reconnecting… », « Disconnected »), « Share this code. Everyone watches from their own server. », « Copy Code » (« Room code copied » ; `FLK-UI-002` « Couldn't copy the code »), « Leave » ; panneaux Participants, « Now playing » (titre ou « Shared title », « Open Player », « Nothing yet. », phrases hôte / invité mot pour mot), « Room settings » (hôte), « Chat (n) » ; tvOS : pas de « Copy Code » (pas de presse-papiers, **adapté**) ;
  - `RoomParts` : `initials(_:)`, `participantState(_:room:)` (« Reconnecting… », « Waiting », « Watching », « Paused »), `ParticipantsList` (« (you) », « Host »), `HostControls` (« Everyone can control playback » / « When off, only you can play, pause and seek. », « Chat », « Close Room for Everyone » ; rien pour un invité), `ChatView` (« Chat is turned off in this room. », « No messages yet. », « Message », « Say something… », « Send » ; texte brut ; `chatTime(_ ms: Double) -> String` jamais en erreur ; `chatOpen` tenu par l'apparition de la vue) ;
  - `WatchEvents` : avis → texte + code ; `mediaUnavailable` → « “{titre}” isn't available on your connected server. » (`FLK-SYNC-012`) + « You're still in the room. » ; `left` → `leftText` (table de `store.ts` mot pour mot, `unavailable` avec `FLK-SYNC-017`) ; `openRequest` → la fenêtre active ouvre le lecteur (remplace celui qui est ouvert) ; démo `-FlickDemoWatch`.

- [ ] **Step 1: tests** : port de `RoomParts.test.tsx` (2) : `chatTextAndTimesNeverThrow` (horodatages ordinaire, NaN, 1e300, -5 ; `hello <b>x</b>` gardé en texte brut), `participantsHostControlsAndChatDisabled` (« Alice », contrôles absents pour un invité, chat éteint) ; `leftTextSaysWhyTheRoomEnded`, `watchTogetherShowsWhenAvailableOrInARoom`, `watchHasItsOwnSection`.
- [ ] **Step 2:** écrire l'écran et les morceaux partagés avec le lecteur.
- [ ] **Step 3:** Commit `feat(watch): the Watch Together screen and navigation entry`.

### Task 16: Lecteur, fiche et barres d'état

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Watch/{RoomPanel,ChatBanner}.swift`, `Shell/StatusBars.swift`
- Modify: `Features/Player/{PlayerBottomBar,PlayerScreen,PlayerModel}.swift`, `Features/Detail/DetailView.swift`, `Features/Downloads/DownloadsService.swift` (toasts de fin), `Shell/Shell.swift` (barres d'état sous le contenu)
- Test: `Packages/FlickKit/Tests/FlickUITests/{ChatBannerTests,PlayerModelTests,DetailModelTests}.swift`

**Interfaces:**
- Produces:
  - lecteur : boutons « Watch room » (`person.2`) et « Chat » (bulle, point « Unread messages » quand `unread > 0` et chat fermé) ; même bouton = fermer, autre = basculer ; ouvrir un panneau ferme menu, épisodes et AirPlay ; Retour ferme le panneau d'abord, Lecture / Pause passe toujours ; `RoomPanel` (carte en bas à droite au-dessus des commandes, ≤ 416 pt, noir 75 %, `Motion.panel`, « Room » / « Chat », « Room code » + Copy, participants, `HostControls`, phrase invité, « Leave Room ») ; dans un salon : ni Up Next automatique ni compte à rebours, fin du titre = rien d'envoyé (#20), « Next episode » seulement pour l'hôte, pas de prérolls, pas de bouton AirPlay (le desktop masque Cast) ; invité refusé → toast et le lecteur se ferme ;
  - `ChatBanner` : `static func banner(room:seen:chatOpen:) -> (seen: UInt64?, show: ChatMessage?)` (port de `bannerFor`), dernier message seulement, 5 s, jamais les siens, ni chat ouvert, ni historique, `Motion.enter` ;
  - fiche : « Watch Together » (film / épisode, hors salon, disponible) → `.watch` ; « Watch in Room » (hôte) → `selectMedia` ; Play d'un invité → toast « Only the host can choose what the room watches. » ; bouton Download (icône ; « Downloading · n % » / « Paused » ; téléchargé → `.settings(section: "flickserver", tab: "downloads")`, étiquette « Downloaded: open in Flick Server settings ») caché sur tvOS, hors configuration, si `forbidden` ou pour un titre local ; toasts « {n} episodes added to downloads » / « Added to downloads » ; badge « Local » pour un titre de `LocalLibrary` ;
  - `StatusBars` (hors tvOS) : barre de téléchargement (premier en cours « titre · sous-titre », « +n more », « x / y · vitesse/s · n left », trait de progrès de 2 pt) et « Offline mode · only downloaded titles are shown » (`wifi.slash`), glissement 0,4 s courbe `(0.32, 0.72, 0, 1)`, à gauche au bord du contenu + 16 ; toasts « Downloaded: {titre} » / « Download failed: {titre} » et rechargement des bibliothèques quand un élément entre ou sort de `done`.

- [ ] **Step 1: tests** : port de `ChatBanner.test.ts` (6) : `treatsTheChatAlreadyThereAsHistory`, `showsANewMessageFromSomeoneElseOnce`, `showsOnlyTheLatestWhenSeveralArrive`, `staysQuietForOwnMessagesAnOpenChatAndAChatTurnedOff`, `followsAFullChatHistory`, `handlesLeavingTheRoomAndAnEmptyChat` ; `noAutoplayInARoom` (#20), `aGuestCannotPickTheNextEpisode`, `backClosesTheRoomPanelFirst`, `downloadButtonFollowsTheDownloadState`.
- [ ] **Step 2:** écrire les vues et les branchements.
- [ ] **Step 3:** Commit `feat(watch): room and chat in the player, watch and download buttons on the detail page`.

### Task 17: Préparation App Store, registre et passation

**Files:** `FlickSwift/Info.plist`, `FlickSwift/PrivacyInfo.xcprivacy` (relu), `docs/parity.md`, `docs/HANDOFF.md`

- [ ] **Step 1: App Store** : aucune nouvelle bibliothèque, donc rien à ajouter à *Licences* (vérifier `Resources/Licenses`) ; manifeste de confidentialité : aucune nouvelle catégorie d'API à raison obligatoire (FlickDD ne lit ni la capacité du volume ni les dates de fichiers : « Used » additionne les enregistrements) — le relire après les tâches 9 à 11 et ajouter la raison si une API listée est apparue ; `NSLocalNetworkUsageDescription` → « Flick connects to Jellyfin, Plex and Flick servers on your network. » ; schéma `flickserver` déjà déclaré ; aucun mode d'arrière-plan nouveau (la session `URLSession` d'arrière-plan n'en demande pas) ; déclaration de chiffrement inchangée (HMAC d'authentification et TLS du système, aucun fichier chiffré, D-C5-5) ; aucun entitlement nouveau.
- [ ] **Step 2: registre** : chaque ligne du chantier 5 passe à `ported` / `adapted (raison)` / `dropped (raison)` avec ses chemins Swift (table ci-dessous) ; `awk -F'|' '$4 ~ /^ *5 *$/ && $5 ~ /todo/' docs/parity.md` vide. Lignes non `ported` : tvOS sans téléchargements (D-C5-2), segment = bloc (D-C5-3), Open folder iOS (D-C5-4), `seal.rs`, `relay.rs`, deux tests de `download.rs`, test d'`app/src/downloads.rs` (D-C5-5), batterie faible = Low Power Mode (D-C5-6), Log detail (D-C5-10), `describe_transport` par code `URLError`, « This Device », « …on this device », Copy Code sur tvOS.
- [ ] **Step 3: passation** : `docs/HANDOFF.md` : état du chantier 5, décisions D-C5-x et R-C5-x, « à compiler et vérifier sur le Mac » (tout le chantier), vérifications de l'auteur : un vrai Flick Server (lien, test de connexion, salon à deux appareils Jellyfin / Plex, dérive, coupure Wi-Fi pendant un salon, chat), un téléchargement iPhone app fermée puis rouverte, écran verrouillé, Wi-Fi seulement, Low Power Mode, lecture hors ligne en mode avion, Admin sur un compte administrateur, Diagnostics avec *Log detail* = Everything.
- [ ] **Step 4:** Commit `docs: parity ledger and handoff after chantier 5`.

---

## Registre → tâches (136 lignes du chantier 5)

| Ligne du registre (`DESK/…` › élément) | Tâche |
|---|---|
| `commands/flicksync.rs` › `flicksync_status`, `flicksync_create`, `flicksync_join`, `flicksync_leave`, `flicksync_state`, `flicksync_select_media`, `flicksync_chat`, `flicksync_update_room`, `flicksync_close_room`, `flicksync_resync_media`, `flicksync_current_item` (11) | 7 |
| `commands/flicksync.rs` › `flicksync_debug` | 6 (`SyncDebugInfo`), vue tâche 13 |
| `commands/flickserver.rs` › `flickserver_diagnose`, `flickserver_invitation`, `flickserver_add_invitation`, `flickserver_clear_invitation` (4) | 5 |
| `commands/downloads.rs` › `downloads_status`, `downloads_list`, `downloads_enqueue`, `downloads_pause`, `downloads_resume`, `downloads_remove`, `downloads_clear`, `downloads_open_folder` (8) | 11 |
| `commands/offline.rs` › `offline_check` | 11 |
| `commands/system.rs` › `diagnostics` | 13 |
| `commands/admin.rs` › `admin_overview`, `admin_run_task`, `admin_scan_library` (3) | 12 |
| `App.tsx` › `/watch` | 15 |
| `App.tsx` › `/admin` | 12 |
| `App.tsx` › `/debug` | 13 |
| `watch/Watch.tsx` › Watch (Watch Together) | 15 |
| `watch/RoomPanel.tsx` › RoomPanel | 16 |
| `watch/RoomParts.tsx` › RoomParts (participants, chat, hôte) | 15 |
| `watch/ChatBanner.tsx` › ChatBanner | 16 |
| `watch/WatchEvents.tsx` › WatchEvents | 15 |
| `watch/store.ts` › store Watch Together | 7 (`WatchHub` : `unread`, `status`), textes tâche 15 |
| `watch/WatchSettings.tsx` › WatchSettings | 14 |
| `downloads/Downloads.tsx` › Downloads (file FlickDD, téléchargés) | 14 |
| `downloads/DownloadEvents.tsx` › DownloadEvents | 16 |
| `downloads/OfflineWatcher.tsx` › OfflineWatcher | 11 |
| `downloads/StatusBars.tsx` › StatusBars | 16 |
| `downloads/store.ts` › store téléchargements | 11 (`DownloadsService`) |
| `downloads/format.ts` › format | 14 |
| `server/FlickServerSettings.tsx` › onglets Connection / Watch Together / Downloads | 14 |
| `server/Connection.tsx` › Connection (invitation, Test Connection) | 14 |
| `admin/Admin.tsx` › Admin | 12 |
| `debug/Debug.tsx` › Debug | 13 |
| `shell/navItems.ts` › entrée Watch Together | 15 |
| `shell/navItems.ts` › entrée Admin | 12 |
| `server/Connection.tsx` › Invitation › Invitation link / Replace with a new link ; › Invitation › Server ; › Invitation › Connect / Remove ; › Connection › Test Connection (4) | 14 |
| `watch/WatchSettings.tsx` › Enable watch together ; Status ; Name shown to others (3) | 14 |
| `downloads/Downloads.tsx` › Storage › Folder ; Storage › Used ; Storage › Delete all downloads ; FlickDD · Queue ; Downloaded on this computer (5) | 14 |
| `settings/Settings.tsx` › Advanced › Diagnostics › Log detail ; › Open diagnostics (2) | 13 |
| `FLICKSYNC_INTEGRATION.md` › #1 Host never starts playback | 6 |
| › #2-3 Join while playing / paused | 3 |
| › #4 Join while buffering | 3 |
| › #5, 25 Media not on my server | 7 (+ `missingMediaKeepsUsInTheRoom`, tâche 6) |
| › #6-8 Repeated seeks, simultaneous seek/play | 3 |
| › #9 Host pauses while a guest buffers | 3 |
| › #10-11 Disconnect during playback/seek | 6 |
| › #12 Reconnect with stale sequence | 6 |
| › #13-14 Host disconnects / reconnects | 4 |
| › #15 Room destroyed | 6 |
| › #16 FlickSync unavailable | 7 (+ `firstConnectionGivesUpAfterThreeAttempts`, tâche 6) |
| › #17 Token expires | 6 |
| › #18 Non-host opens another title | 7 |
| › #19 Local speed change | 7 |
| › #20 Media ends | 16 |
| › #21 User closes the player | 7 |
| › #22 User closes Flick | 6 |
| › #23-24 Jellyfin ↔ Plex, same title on both | 7 |
| › #26 Malformed data | 6 (+ parseur, tâche 2) |
| `flickdd-integration.md` §5 › Network error, DNS, TLS, reset, body cut short | 9 |
| §5 › Timeout ou 20 s sans octet | 10 |
| §5 › 5xx (dont 502) | 9 |
| §5 › 429 RATE_LIMITED | 9 |
| §5 › 429 TOO_MANY_DOWNLOADS | 9 |
| §5 › 429 QUOTA_EXCEEDED, 401, 404 sur route jeton | 9 |
| §5 › 409 SOURCE_CHANGED | 9 |
| §5 › 416 | 9 |
| §5 › 403 | 9 |
| §5 › Backoff à gigue complète, Retry-After | 8 (formule) et 9 (usage) |
| §5 › Give up softly (8 échecs) | 9 |
| §5 › Recréer une grant compte comme un échec | 9 |
| §5 › Wait for connectivity | 10 |
| §5 › Stall detection 20 s | 10 |
| §5 › One request per grant | 9 |
| §5 › Respect the request rate (`chunk_bytes`) | 9 (+ `max_range_bytes` en arrière-plan, tâche 10) |
| §6 › Au plus 10 grants, file locale | 9 |
| §6 › Grant créée juste avant, une par épisode | 9 (+ série, tâche 11) |
| §6 › Pause libère le créneau, reprise = nouvelle grant | 9 |
| §7 › `?token=` en query string, l'en-tête gagne | 10 |
| §7 › Wi-Fi seulement par défaut | 10 |
| §7 › Batterie faible / Low Power Mode / chaleur | 10 |
| §7 › App kill : offset depuis la taille du `.part` | 10 |
| §8 › Annulation : DELETE, `.part`, enregistrement | 9 |
| §10 › Enregistrement après chaque bloc, fsync, troncature | 9 |
| §10 › Content-Range et Content-Length vérifiés | 9 (`check`, tâche 8) |
| §10 › Taille finale, renommage atomique, DELETE | 9 |
| §10 › Le token ne figure jamais dans les logs | 9 |
| §3.5 › 400 INVALID_PAYLOAD « empty file » | 9 |
| §3.5 › 404 sur le premier create | 9 |
| §3.5 › 403 FORBIDDEN : masquer les téléchargements | 11 (`forbidden`) |
| `app/src/downloads.rs` (1 test) | 11 (`dropped`, D-C5-5) |
| `app/src/offline.rs` (2 tests) | 11 |
| `crates/flickdd/src/api.rs` (2 tests) | 8 |
| `crates/flickdd/src/engine.rs` (1 test) | 8 |
| `crates/flickdd/src/files.rs` (4 tests) | 8 |
| `crates/flickdd/src/relay.rs` (3 tests) | 17 (`dropped`, D-C5-5) |
| `crates/flickdd/src/seal.rs` (3 tests) | 17 (`dropped`, D-C5-5) |
| `crates/flickdd/tests/download.rs` (9 tests) | 9 (7 portés, 2 `dropped`) |
| `crates/flickserver/src/invite.rs` (13 tests) | 1 |
| `crates/flickserver/src/key.rs` (4 tests) | 1 |
| `crates/flicksync/src/connection.rs` (5 tests) | 4 |
| `crates/flicksync/src/diagnose.rs` (4 tests) | 5 |
| `crates/flicksync/src/errors.rs` (1 test) | 2 |
| `crates/flicksync/src/protocol.rs` (9 tests) | 2 |
| `crates/flicksync/src/room.rs` (7 tests) | 4 |
| `crates/flicksync/src/sync.rs` (22 tests) | 3 |
| `crates/flicksync/tests/diagnose.rs` (7 tests) | 5 |
| `crates/flicksync/tests/session.rs` (4 tests) | 6 |
| `ui/src/features/watch/RoomParts.test.tsx` (2 tests) | 15 |
| `ui/src/features/watch/ChatBanner.test.ts` (6 tests) | 16 |
| `ui/src/features/downloads/format.test.ts` (6 tests) | 14 |
