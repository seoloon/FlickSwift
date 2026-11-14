# Chantier 1 — Socle : plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Une app Flick native qui compile et tourne sur iOS, iPadOS, tvOS et macOS. On peut y ajouter des serveurs Jellyfin et Plex, et parcourir le catalogue fusionné : Home, Libraries, grille, fiche, Search, Settings (sections hors lecture). Le rendu est celui du desktop, en verre natif SwiftUI.

**Architecture:** Un paquet Swift local `Packages/FlickKit` contient un module par crate desktop : `FlickCore`, `FlickNet`, `FlickStorage`, `FlickProviders`, `FlickCatalog`, `FlickUI`. La cible d'app `FlickSwift` (produit « Flick ») importe `FlickUI` et ne contient que le point d'entrée. Chaque module porte le code Rust correspondant **fichier par fichier** : le code desktop est la spécification détaillée, ce plan fixe les noms, les frontières et les tests.

**Tech Stack:** Swift 6 (concurrence stricte), SwiftUI, Swift Testing, URLSession, Keychain, GRDB 7 (cache SQLite), Xcode 27.1.

**Spec:** `docs/superpowers/specs/2026-11-14-flick-swift-design.md` (lire §4 à §7 avant toute tâche).

**Source desktop** (abrégée `DESK/` dans ce plan) : `/Users/seoloon/Documents/GitHub/Projets perso/flick_desktop`. « Porter `DESK/x.rs` » veut dire : reproduire en Swift le même comportement, les mêmes cas limites et les mêmes messages (anglais, mot pour mot), et porter ses `#[test]` avec les mêmes assertions.

## Global Constraints

- Cibles minimales : iOS / iPadOS / tvOS / macOS **26**. visionOS et watchOS : non.
- Bundle ID `com.seoloon.flick` sur toutes les plateformes, équipe `G7UL7XV2ZF`, signature automatique. **Ne rien toucher d'autre sur ce compte Apple Developer** : ni certificat, ni identifiant, ni appareil.
- Licence **MPL-2.0**. Aucune dépendance GPL.
- Interface en **anglais**, libellés identiques au desktop, dans un String Catalog.
- Verre : **natif SwiftUI** (`glassEffect`, `GlassEffectContainer`). *Frosted glass* off → surfaces opaques.
- Monochrome : aucune couleur d'accent système. Toute couleur vient des œuvres (fond ambiant). Pas de `List`, de `Form` ni de `NavigationSplitView` au style système visibles.
- Swift 6, `SWIFT_STRICT_CONCURRENCY = complete`. Les types du modèle sont `Sendable`, `Codable`, `Hashable` quand c'est possible.
- Noms Swift : ceux du desktop en camelCase (`runtime_ms` → `runtimeMs`), acronymes en capitales (`ServerID`, `imageURL`). Le JSON écrit sur disque garde les clés camelCase du desktop.
- Les identifiants du serveur de test vivent dans `.env.local` (ignoré par git) : jamais dans le code, les logs ou les commits.
- Tests du paquet : `swift test --package-path Packages/FlickKit`. Tests live ignorés si `FLICK_JELLYFIN_URL` est absent.
- Chaque tâche met à jour `docs/parity.md` (statut et chemin Swift des lignes qu'elle couvre).

## Review Focus

1. **Adresse de serveur saisie à la main** : `watch.seoloon.work`, sans schéma, avec `/` final, avec préfixe de proxy (`https://h/jellyfin`). La sonde trouve le serveur et garde le préfixe dans toutes les URL. → Tâche 6 : `probeAcceptsBareHostTrailingSlashAndPrefix`.
2. **Un serveur hors ligne ou lent** : Home, Libraries et Search s'affichent quand même avec les autres serveurs, et le serveur en panne apparaît dans les `issues`, sans bloquer au-delà du timeout réglé. → Tâche 8 : `oneUnreachableServerDoesNotBlockTheOthers`.
3. **Fichiers de réglages ou de serveurs absents ou corrompus** au lancement : valeurs par défaut, fichier corrompu mis de côté, aucun plantage. → Tâche 5 (tests portés `corrupt_settings_fall_back_to_defaults`, plus `corruptServersFileIsKeptAsideAndListIsEmpty`).
4. **Grosse bibliothèque** (10 000 titres) : la grille charge par pages, jamais tout d'un coup. → Tâche 15 : `gridRequestsPagesOfLimitAndStopsAtTotal`.
5. **Jetons et mots de passe** jamais dans les logs ni dans les messages d'erreur. → Tâche 4 (tests portés `redacts_tokens`, `redacts_pins`) ; Tâche 6 : `loginErrorNeverContainsPassword`.

---

### Task 1 : Projet, paquet et cibles

**Files:**
- Modify: `FlickSwift.xcodeproj/project.pbxproj`
- Delete: `FlickSwift/ContentView.swift`
- Modify: `FlickSwift/MyApp.swift` → renommer `FlickSwift/FlickApp.swift`
- Create: `FlickSwift/Flick.entitlements`, `FlickSwift/Info.plist`
- Create: `Packages/FlickKit/Package.swift`, un fichier `Placeholder.swift` par module, `Packages/FlickKit/Tests/<Module>Tests/SmokeTests.swift`
- Create: `LICENSE` (texte officiel MPL-2.0), `scripts/build-all.sh`, `scripts/test.sh`
- Create: `FlickSwift.xcodeproj/xcshareddata/xcschemes/FlickSwift.xcscheme`
- Commit aussi : `.gitignore` et la spec (déjà présents, non suivis)

**Interfaces:**
- Produces : les modules vides `FlickCore`, `FlickNet`, `FlickStorage`, `FlickProviders`, `FlickCatalog`, `FlickUI`, et un module `FlickTestSupport` réservé aux tests. Dépendances : Core ← Net ← Storage ← Providers ← Catalog ← UI. Storage dépend de GRDB (`https://github.com/groue/GRDB.swift`, `from: "7.0.0"`).
- Produces : `FlickUI.RootView` (vue publique), seule chose qu'importe l'app.
- Produces : `scripts/build-all.sh`, qui compile le schéma `FlickSwift` pour `generic/platform=iOS Simulator`, `generic/platform=tvOS Simulator` et `platform=macOS`, avec `CODE_SIGNING_ALLOWED=NO`, et sort en erreur au premier échec.

- [ ] **Step 1 : Paquet.** `Package.swift` en `swift-tools-version: 6.2`, plateformes `.iOS(.v26), .tvOS(.v26), .macOS(.v26)`, un produit bibliothèque par module, des cibles de test `<Module>Tests`, et `FlickTestSupport` en dépendance des tests seulement. Chaque `SmokeTests.swift` contient un `@Test func moduleLinks()` qui importe le module.
- [ ] **Step 2 : Vérifier.** Lancer `swift test --package-path Packages/FlickKit`. Attendu : tous les `moduleLinks` passent.
- [ ] **Step 3 : Réglages du projet** (pbxproj, cible et projet, Debug et Release) :
  - `SUPPORTED_PLATFORMS = "iphoneos iphonesimulator appletvos appletvsimulator macosx"` ;
  - `TARGETED_DEVICE_FAMILY = "1,2,3"` ;
  - `IPHONEOS/TVOS/MACOSX_DEPLOYMENT_TARGET = 26.0` ;
  - retirer `XROS_*` et `WATCHOS_*` ;
  - `PRODUCT_NAME = Flick` ;
  - `PRODUCT_BUNDLE_IDENTIFIER = com.seoloon.flick` ;
  - `DEVELOPMENT_TEAM = G7UL7XV2ZF` ;
  - `CODE_SIGN_STYLE = Automatic` ;
  - `SWIFT_VERSION = 6.0` ;
  - `SWIFT_STRICT_CONCURRENCY = complete` ;
  - `INFOPLIST_FILE` et `CODE_SIGN_ENTITLEMENTS` vers les fichiers créés.

  Ajouter le paquet local : `XCLocalSwiftPackageReference` `Packages/FlickKit`, `XCSwiftPackageProductDependency` `FlickUI`, et l'entrée de la phase *Frameworks*.
- [ ] **Step 4 : Info.plist et entitlements.**
  - `Info.plist` :
    - `NSLocalNetworkUsageDescription` = « Flick connects to Jellyfin and Plex servers on your network. » ;
    - `UIBackgroundModes` = `audio` ;
    - `GCSupportedGameControllers` (ExtendedGamepad) ;
    - `CFBundleURLTypes` avec le schéma `flickserver` ;
    - `UIRequiresFullScreen` = NO ;
    - `ITSAppUsesNonExemptEncryption` = NO.
  - Entitlements macOS : `com.apple.security.app-sandbox` et `com.apple.security.network.client`. Aucune entitlement JIT.
- [ ] **Step 5 : Point d'entrée.** `FlickApp.swift` : `@main struct FlickApp: App` avec `WindowGroup { RootView() }`. Sur macOS : `.windowStyle(.hiddenTitleBar)` et une taille par défaut de 1440×900. `RootView` affiche le mot « Flick » sur `Theme.background` en attendant la tâche 12.
- [ ] **Step 6 : Vérifier.** Lancer `scripts/build-all.sh`. Attendu : `** BUILD SUCCEEDED **` trois fois.
- [ ] **Step 7 : Commit.** `git add -A && git commit -m "chore: multiplatform project, FlickKit package, MPL-2.0"`. Vérifier avant que `git status` ne liste pas `.env.local`.

### Task 2 : Registre de parité

**Files:**
- Create: `docs/parity.md`

**Interfaces:**
- Produces : un tableau par domaine (Commandes, Écrans, Composants, Réglages, Cas limites FlickSync / FlickDD, Tests). Colonnes : `Desktop` (chemin `DESK/`), `Élément`, `Chantier` (1-5), `Statut`, `Swift`.

- [ ] **Step 1 : Inventaire.** Une ligne pour chacun de ces éléments :
  - chaque `#[tauri::command]` de `DESK/app/src` (≈ 90) ;
  - chaque route de `DESK/ui/src/App.tsx` ;
  - chaque composant de `DESK/ui/src/components/tv` ;
  - chaque `label=` de `DESK/ui/src/features/settings/*.tsx` ;
  - chaque cas de la table « Edge cases » de `DESK/docs/FLICKSYNC_INTEGRATION.md` ;
  - chaque fichier de tests Rust et TS.

  Reprendre telles quelles, avec leur raison, les lignes `dropped` et `adapted` de la spec §5.
- [ ] **Step 2 : Vérifier.** Lancer `grep -c "#\[tauri::command\]" -r "DESK/app/src"`. Le nombre de lignes de la section Commandes doit être égal à ce total.
- [ ] **Step 3 : Commit.** `docs: parity ledger`.

### Task 3 : FlickCore, le modèle

**Files:**
- Create dans `Packages/FlickKit/Sources/FlickCore/` : `IDs.swift`, `Media.swift`, `Stream.swift`, `Server.swift`, `Query.swift`, `Person.swift`, `Text.swift`, `FlickError.swift`, `Codes.swift`, `Settings.swift`, `Provider.swift`
- Test: `Packages/FlickKit/Tests/FlickCoreTests/` (un fichier par source)

Portent, dans l'ordre : `DESK/crates/core/src/{ids,media,stream,server,query,person,text,error,codes,settings,provider}.rs`. Hors périmètre : `playback.rs`, `capabilities.rs` (chantier 2) et `profile.rs` (chantier 3).

**Interfaces:**
- Produces :
  - `struct ServerID: Hashable, Codable, Sendable { let uuid: UUID }` ;
  - `struct ItemRef: Hashable, Codable, Sendable, LosslessStringConvertible { server: ServerID; key: String }`, encodé en chaîne `"<uuid>:<key>"`, découpée au **premier** `:`.
- Produces : `MediaItem`, `ItemKind`, `ImageRef`, `ImageSet`, `ImageKind`, `ImageSize` (`maxWidth` : 160 / 360 / 720 / 1920 / nil), `UserState.progress(runtimeMs:)`, `Credit`, `PersonRole`, `ExternalIds.matches(_:)`, `EpisodeInfo`, `Marker`, `MediaSource` et les types de `stream.rs`, `ServerDescriptor.merged(with:)`, `UserProfile`, `Library`, `LibraryKind`, `ServerStatus`, `ProviderKind.label`, `ItemQuery`, `ItemFilter`, `GenreQuery`, `SortBy`, `SortOrder`, `Page<T>`, `HomeRow`, `HomeRowKind` (JSON avec discriminant `type`, comme le desktop), `PersonInfo`.
- Produces : `enum FlickError: Error, Sendable`, avec les cas de `error.rs`, `kind: String` et `message: String` (règles `plain`/`unsupported`) ; `struct Code` et toutes les constantes de `codes.rs` (`FlickCode.netTimeout`…).
- Produces : `Text.normalizeName(_:)`, `Text.findGenre(_:in:)` et le reste de `text.rs`.
- Produces : `struct Settings: Codable` et ses sous-structures, avec les **valeurs par défaut exactes** de `settings.rs` et un décodage tolérant (clé absente → défaut), plus `PersonalSettings`. On ajoute :
  - `VideoSettings.matchDisplay: Bool = false` (spec §4.2) ;
  - `PlaybackSettings.playerEngine: PlayerEngineChoice = .automatic` (`.automatic`, `.alwaysMPV`).

  On retire de `AdvancedSettings` : `libmpvPath` et `presenter`.
- Produces :

```swift
public protocol MediaProvider: Sendable {
    var kind: ProviderKind { get }
    var descriptor: ServerDescriptor { get }
    func status() async -> ServerStatus
    func libraries() async throws -> [Library]
    func home() async throws -> [HomeRow]
    func items(_ query: ItemQuery) async throws -> Page<MediaItem>
    func item(_ id: ItemRef) async throws -> MediaItem
    func children(_ id: ItemRef, kind: ItemKind) async throws -> [MediaItem]
    func search(_ term: String, limit: Int) async throws -> [MediaItem]
    func similar(_ id: ItemRef, limit: Int) async throws -> [MediaItem]
    func adjacentEpisodes(_ id: ItemRef) async throws -> Adjacent
    func setPlayed(_ id: ItemRef, _ played: Bool) async throws
    func setFavorite(_ id: ItemRef, _ favorite: Bool) async throws
    func favorites(limit: Int) async throws -> [MediaItem]      // extension par défaut : filtre favoritesOnly de items()
    func genres(_ kind: ItemKind) async throws -> [String]       // défaut : throw .unsupported("genres")
    func byGenre(_ query: GenreQuery) async throws -> [MediaItem] // défaut : throw .unsupported("browsing by genre")
    func personItems(_ name: String, hint: ItemRef?) async throws -> [MediaItem] // défaut : unsupported
    func imageURL(_ image: ImageRef, size: ImageSize) throws -> URL
    func authHeaders() -> [String: String]
}
```

  Les méthodes de lecture (`playbackInfo`, `stream`, `report`, `markers`, `prerolls`, `subtitleFile`) arrivent au chantier 2, dans un protocole `PlaybackProvider: MediaProvider`. Celles d'admin (`AdminProvider`) arrivent au chantier 5, `person` au chantier 3.

- [ ] **Step 1 : Écrire les tests.** Porter tous les `#[test]` de ces fichiers, mêmes noms en camelCase et mêmes assertions. Par exemple `itemRefRoundtripKeepsColonsInKey`, `itemRefRejectsGarbage`, `reSigningInKeepsTheStoredIdAndDisabledChoice`, `reSigningInNeverTurnsAnOwnerConnectionIntoAHomeMember`. Le test de `codes.rs` qui vérifie `ERROR_IDENTIFIER.md` devient `everyCodeIsUniqueAndDocumented` : ids uniques, `meaning` non vide. Ajouter `settingsDecodeFromEmptyObjectGivesDefaults` : `{}` décode en `Settings()`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `swift test --package-path Packages/FlickKit --filter FlickCoreTests`. Attendu : échec de compilation, types absents.
- [ ] **Step 3 : Implémenter** les fichiers ci-dessus. `Text.normalizeName` : `decomposedStringWithCompatibilityMapping`, filtre des marques combinantes (`unicodeScalars`, `properties.generalCategory == .nonspacingMark`), minuscules, espaces repliés.
- [ ] **Step 4 : Vérifier.** Même commande. Attendu : PASS.
- [ ] **Step 5 : Commit.** `feat(core): domain model, errors, settings, provider contract`. Passer les lignes du registre à `ported`.

### Task 4 : FlickNet

**Files:**
- Create: `Sources/FlickNet/HTTPClient.swift`, `Redact.swift`, `URLJoin.swift`
- Create: `Sources/FlickTestSupport/StubURLProtocol.swift`
- Test: `Tests/FlickNetTests/NetTests.swift`

Porte `DESK/crates/net/src/lib.rs`.

**Interfaces:**
- Produces :
  - `final class HTTPClient: Sendable`, construit avec `init(settings: NetworkSettings, streaming: Bool = false, configuration: URLSessionConfiguration = .default)` ;
  - `func data(for: URLRequest) async throws(FlickError) -> (Data, HTTPURLResponse)`, qui convertit les erreurs en `FlickError.network` avec un code `FLK-NET-*`.
  - Comportement :
    - `timeoutSecs` → `timeoutIntervalForRequest` ;
    - client streaming sans délai total ;
    - `concurrentRequests` → `httpMaximumConnectionsPerHost` ;
    - `proxy` → `connectionProxyDictionary` ;
    - `allowInvalidCertificates` → délégué qui accepte la confiance serveur ;
    - `ipFamily` est noté `adapted` au registre (URLSession ne force pas la famille).
- Produces : `Redact.tokens(_ s: String) -> String` et `Redact.pins(_:)`, mêmes règles que le desktop ; `URL.joining(_ path: String) -> URL`, qui garde le préfixe de proxy.
- Produces (tests seulement) : `StubURLProtocol.register(_ handler: @Sendable (URLRequest) -> (Int, [String:String], Data))`, et `HTTPClient.stubbed()`, qui renvoie un client dont la configuration utilise `StubURLProtocol`.

- [ ] **Step 1 : Tests.** Porter `redacts_tokens`, `redacts_pins`, `join_keeps_reverse_proxy_prefix` et `a_streaming_client_is_not_cut_by_the_total_timeout_but_the_normal_one_is` (adapté : on vérifie les intervalles de la configuration). Ajouter `httpErrorsBecomeFlickErrorsWithoutTokens` : une réponse 401 dont l'URL contient `api_key=secret` donne `.unauthorized`, et le message ne contient pas `secret`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `swift test --package-path Packages/FlickKit --filter FlickNetTests`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Attendu : PASS.
- [ ] **Step 5 : Commit.** `feat(net): HTTP policy, redaction, URL join`.

### Task 5 : FlickStorage

**Files:**
- Create: `Sources/FlickStorage/{Paths,JSONStore,Store,Secrets,MetadataCache,ImageCache}.swift`
- Test: `Tests/FlickStorageTests/*.swift`

Porte `DESK/crates/storage/src/{lib,secrets,cache,images}.rs`. `profiles.rs` et `pin.rs` arrivent au chantier 3.

**Interfaces:**
- Produces : `struct Paths`, dont la racine est le dossier *Application Support* de l'app, avec `settings.json`, `servers.json`, `cache.sqlite` et `images/`. Tests : `Paths(root: tmp)`.
- Produces : `final class Store: Sendable` avec :
  - `loadSettings() -> Settings` et `saveSettings(_:) throws` ;
  - `loadServers() -> [ServerDescriptor]` et `saveServers(_:) throws` ;
  - `identity() -> Identity` (identifiant d'appareil stable, `Identity { deviceId: String; deviceName: String }`).

  Écritures atomiques. Un fichier illisible est renommé en `<nom>.corrupt-<timestamp>` et remplacé par les valeurs par défaut.
- Produces : `enum Secrets` avec `store(_ secret: String, key: String) throws`, `load(key:) throws -> String?`, `delete(key:) throws`, `storeToken(_:for: ServerID)` et `loadToken(for:)`. Keychain `kSecClassGenericPassword`, service `com.seoloon.flick`, accessibilité `afterFirstUnlock`. En test, un `SecretsBackend` en mémoire est injecté (protocole `SecretsBackend`, implémentations `KeychainBackend` et `MemoryBackend`).
- Produces : `actor MetadataCache` avec `init(path: URL?)` (nil = mémoire), `get<T: Decodable>(_ key: String) -> Cached<T>?`, `put<T: Encodable>(server:key:value:ttlSecs:)`, `invalidatePrefix(_:)`, `invalidateServer(_:)`, `purgeOlderThan(_:)` et `clear()` (GRDB). `Cached<T> { value: T; fresh: Bool; storedAt: Date }`.
- Produces : `actor ImageCache` avec `init(directory: URL, maxBytes: Int)`, `get(_ key:) -> Data?`, `put(_:data:)`, `enforceLimit() -> Int`, `clear()`, `sizeBytes()`, et les fonctions de clé `cacheKey(_ image: ImageRef, size:)`, `avatarCacheKey(_ url:)` et `tmdbCacheKey(_ url:)`. Hachage SHA-256 via CryptoKit, comme le desktop.

- [ ] **Step 1 : Tests.** Porter :
  - `settings_roundtrip_and_stable_identity`, `corrupt_settings_fall_back_to_defaults` ;
  - `put_get_ttl_and_invalidation`, `like_wildcards_in_keys_are_escaped` ;
  - `tmdb_and_avatar_keys_never_collide`, `keys_depend_on_size_and_do_not_leak_tags`, `concurrent_writers_of_one_key_never_mix_their_bytes`, `lru_eviction_keeps_budget`.

  Ajouter :
  - `corruptServersFileIsKeptAsideAndListIsEmpty` ;
  - `secretsRoundtripAndDelete`, sur `MemoryBackend` ;
  - `keychainBackendRoundtrip`, `@Test(.enabled(if: ProcessInfo.processInfo.environment["FLICK_KEYCHAIN_TESTS"] != nil))`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `swift test --package-path Packages/FlickKit --filter FlickStorageTests`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Attendu : PASS.
- [ ] **Step 5 : Commit.** `feat(storage): settings, servers, keychain, metadata and image caches`.

### Task 6 : Provider Jellyfin

**Files:**
- Create: `Sources/FlickProviders/Jellyfin/{JellyfinAuth,JellyfinDTO,JellyfinMap,JellyfinProvider,JellyfinIdentity}.swift`
- Create: `Tests/FlickProvidersTests/Fixtures/jellyfin/` (copier `DESK/crates/providers/jellyfin/tests/fixtures/*` et les corps JSON inline des tests Rust)
- Test: `Tests/FlickProvidersTests/Jellyfin*.swift`, `JellyfinLiveTests.swift`

Porte `DESK/crates/providers/jellyfin/src/{auth,dto,map,provider,profile}.rs` et ses tests. `profile.rs` est le `DeviceProfile` : le type est porté ici, son usage arrive au chantier 2. Hors périmètre : `playback.rs` et `admin.rs`.

**Interfaces:**
- Consumes : `HTTPClient`, `MediaProvider`, `FlickError`.
- Produces : `struct JellyfinIdentity { client: "Flick", device, deviceId, version }` et `header(token:) -> String`, au format exact de `auth.rs`.
- Produces : `struct JellyfinAuth` avec :
  - `probe(_ input: String) async throws -> (URL, PublicSystemInfo)` ;
  - `login(base:username:password:) async throws -> JellyfinSession` ;
  - `publicUsers(base:)` ;
  - `quickConnectStart(base:) -> QuickConnectResult` ;
  - `quickConnectPoll(base:secret:) -> JellyfinSession?`.
- Produces : `final class JellyfinProvider: MediaProvider`, construit avec `init(descriptor: ServerDescriptor, http: HTTPClient, identity: JellyfinIdentity, token: String)`.

- [ ] **Step 1 : Tests.**
  - Porter tous les tests de `DESK/crates/providers/jellyfin/tests/{genres,libraries,people,public_users}.rs` et les `#[test]` internes de `src/`, sur `StubURLProtocol`.
  - Ajouter `probeAcceptsBareHostTrailingSlashAndPrefix`. La sonde reçoit :
    - `watch.example` : HTTPS est essayé d'abord, l'URL rendue est `https://watch.example/` ;
    - `https://h/jellyfin/` : l'URL rendue garde `/jellyfin/`, et la requête suivante vise `/jellyfin/System/Info/Public`.
  - Ajouter `loginErrorNeverContainsPassword`.
  - Porter `live.rs` dans `JellyfinLiveTests`, avec `.enabled(if: env["FLICK_JELLYFIN_URL"] != nil)` et les variables `FLICK_JELLYFIN_USER` / `FLICK_JELLYFIN_PASSWORD`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `swift test --package-path Packages/FlickKit --filter Jellyfin`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier les tests unitaires.** Attendu : PASS. Puis lancer les tests live : `set -a; source .env.local; set +a; swift test --package-path Packages/FlickKit --filter JellyfinLiveTests`. Attendu : PASS contre `watch.seoloon.work`.
- [ ] **Step 5 : Commit.** `feat(providers): Jellyfin`.

### Task 7 : Provider Plex

**Files:**
- Create: `Sources/FlickProviders/Plex/{PlexAuth,PlexDTO,PlexMap,PlexProvider,PlexWatchlist,PlexIdentity}.swift`
- Create: `Tests/FlickProvidersTests/Fixtures/plex/`
- Test: `Tests/FlickProvidersTests/Plex*.swift`, `PlexLiveTests.swift`

Porte `DESK/crates/providers/plex/src/{auth,dto,map,provider,watchlist}.rs` et leurs tests. Hors périmètre : `playback.rs` et `admin.rs`.

**Interfaces:**
- Produces : `struct PlexIdentity` avec `headers(token:) -> [String:String]`, mêmes en-têtes `X-Plex-*`, produit « Flick ».
- Produces : `struct PlexAuth` avec :
  - `startPin() -> PinChallenge` ;
  - `pollPin(id:) -> PlexAccount?` ;
  - `account(token:)` ;
  - `homeUsers(accountToken:)` ;
  - `switchUser(accountToken:uuid:pin:) -> String` ;
  - `discover(accountToken:) -> [DiscoveredServer]` ;
  - `requireReachable(_:) throws -> URL`.
- Produces : `final class PlexProvider: MediaProvider`, construit avec `init(descriptor:http:identity:token:owned:watchlist:)`. `setFavorite` et `favorites` passent par la Watchlist plex.tv, comme le desktop.

- [ ] **Step 1 : Tests.** Porter `DESK/crates/providers/plex/tests/{genres,home,people,watchlist}.rs` et les `#[test]` de `src/`. Porter `live.rs`, ignoré sans `FLICK_PLEX_URL`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `swift test --package-path Packages/FlickKit --filter Plex`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Attendu : PASS.
- [ ] **Step 5 : Commit.** `feat(providers): Plex and Watchlist`.

### Task 8 : FlickCatalog

**Files:**
- Create: `Sources/FlickCatalog/{Catalog,Merge,Aggregated}.swift`
- Create: `Sources/FlickTestSupport/FakeProvider.swift`
- Test: `Tests/FlickCatalogTests/{MergeTests,CatalogTests}.swift`

Porte `DESK/crates/catalog/src/{lib,merge}.rs`. Hors périmètre : `set_local`, `set_offline` et `local` (chantier 5), et `person` (chantier 3). `personItems` est porté.

**Interfaces:**
- Produces :
  - `struct ServerIssue { server: ServerID; name: String; error: String }` ;
  - `struct Aggregated<T> { data: T; issues: [ServerIssue] }` ;
  - `struct ServerLibraries { server: ServerDescriptor; libraries: [Library] }`.
- Produces : `actor Catalog`, construit avec `init(cache: MetadataCache, ttlSecs: Int)`, avec :
  - gestion des providers : `add(_:)`, `remove(_:)`, `replace(_:)`, `providers`, `provider(_ id: ServerID) throws -> any MediaProvider` ;
  - lectures agrégées : `home()`, `libraries()`, `search(_:limit:)`, `favorites(limit:)`, `genres(_:)`, `byGenre(_:)`, `recommendations()`, `personItems(_:hint:)`, toutes renvoyant `Aggregated<…>` ;
  - lectures par élément : `items(_:)`, `item(_:)`, `cachedItem(_:)`, `children(_:kind:)`, `similar(_:limit:)`, `adjacent(_:)` ;
  - écritures : `setPlayed`, `setFavorite`, `invalidateItem(_:)`.

  Les appels aux serveurs partent en parallèle (`withTaskGroup`). Une erreur devient une `ServerIssue`, jamais un échec global.
- Produces : `enum Merge` avec `dedupe`, `mergeGenres`, `sortByTitle`, `recentSeeds`, `recommendationRows` et `mergeRows(_:multi:)`. Algorithmes identiques à `merge.rs`.
- Produces (tests) : `FakeProvider`, configurable (items, délai, erreur), qui conforme `MediaProvider`.

- [ ] **Step 1 : Tests.** Porter les 7 tests de `merge.rs` et les 3 de `lib.rs`. Ajouter `oneUnreachableServerDoesNotBlockTheOthers` : `FakeProvider` A répond, B lève `.network` ; `home()` renvoie les rangées de A et une issue pour B.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `swift test --package-path Packages/FlickKit --filter FlickCatalogTests`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Attendu : PASS.
- [ ] **Step 5 : Commit.** `feat(catalog): multi-server aggregation and merge`.

### Task 9 : Registre des serveurs (état de l'app)

**Files:**
- Create: `Sources/FlickCatalog/ServerRegistry.swift`
- Test: `Tests/FlickCatalogTests/ServerRegistryTests.swift`

Porte la partie serveurs de `DESK/app/src/state.rs` (`build_provider`, `register_server_with`, `remove_server`, `set_server_enabled`, `restore_servers`) et de `DESK/app/src/commands/servers.rs` (`servers_list`, `plex_pin_poll`, `plex_add_servers`). Les profils arrivent au chantier 3 : d'ici là, toutes les connexions non désactivées sont chargées.

**Interfaces:**
- Consumes : `Store`, `Secrets`, `Catalog`, `JellyfinProvider`, `PlexProvider`.
- Produces : `@MainActor @Observable final class ServerRegistry`, construit avec `init(store:secrets:catalog:http:)`, qui expose :
  - `entries: [ServerEntry]`, avec `ServerEntry { server: ServerDescriptor; connected: Bool; status: ServerStatus? }` ;
  - `restore() async` ;
  - `register(_ d: ServerDescriptor, token: String) async throws -> ServerDescriptor` : dédoublonnage sur `(kind, remoteId, user.id)` via `merged(with:)` ;
  - `remove(_:) async throws` : supprime le jeton du Trousseau et invalide le cache du serveur ;
  - `setEnabled(_:_:) async throws` ;
  - `refreshStatus(_:) async` ;
  - `jellyfinAuth()` et `plexAuth()` ;
  - `addPlexServers(machineIDs:account:) async throws -> [ServerDescriptor]`.

- [ ] **Step 1 : Tests.**
  - `registeringTheSameUserTwiceKeepsOneConnection` ;
  - `disabledServersAreListedButNotLoaded` ;
  - `removingAServerDeletesItsToken` ;
  - `restoreLoadsEveryEnabledServerWithItsToken`.

  Tous sur `MemoryBackend`, avec une fabrique de providers injectée : `init(..., makeProvider: @Sendable (ServerDescriptor, String) -> any MediaProvider)`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `swift test --package-path Packages/FlickKit --filter ServerRegistryTests`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Attendu : PASS.
- [ ] **Step 5 : Commit.** `feat(catalog): server registry`.

### Task 10 : Images et palette

**Files:**
- Create: `Sources/FlickUI/Images/{ImageLoader,Palette,ArtworkImage}.swift`
- Test: `Tests/FlickUITests/PaletteTests.swift`, `ImageLoaderTests.swift`

Porte `DESK/app/src/images.rs` : `load` et `palette`, avec `kmeans`, `saturation` et `tone`.

**Interfaces:**
- Produces :
  - `struct Palette: Sendable { colors: [String]; base: String; accent: String }` ;
  - `enum PaletteExtractor { static func palette(from data: Data) throws -> Palette }` : vignette 48×48 via `CGImageSource`, k-means k=5 sur 8 itérations, `base = tone(dominant, 0.075, 0.45)`, `accent = tone(plusSaturé, 0.55, 0.85)`.
- Produces : `actor ImageLoader`, construit avec `init(cache: ImageCache, catalog: Catalog)`, avec `data(_ image: ImageRef, size: ImageSize) async throws -> Data` (cache d'abord, sinon `provider.imageURL` + `authHeaders`) et `palette(_ image: ImageRef) async throws -> Palette` (mise en cache mémoire).
- Produces : la vue `ArtworkImage(_ ref: ImageRef?, size: ImageSize, contentMode:)`. Fondu de 0,25 s à l'arrivée ; pendant le chargement, fond `Theme.card`, ou le blurhash s'il est présent.

- [ ] **Step 1 : Tests.**
  - `paletteOfASolidRedImageIsDarkRedBaseAndRedAccent` : PNG 4×4 rouge généré en test ; luminance de `base` ≈ 0,075 (±0,01) ; teinte rouge.
  - `paletteOfEmptyImageThrowsImgDecode` : `FlickError` avec le code `IMG_DECODE`.
  - `loaderServesFromCacheWithoutNetwork`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `swift test --package-path Packages/FlickKit --filter "PaletteTests|ImageLoaderTests"`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Attendu : PASS.
- [ ] **Step 5 : Commit.** `feat(ui): image loading and artwork palette`.

### Task 11 : Design system, les primitives

**Files:**
- Create: `Sources/FlickUI/Design/{Theme,Metrics,Motion,Glass}.swift`
- Create: `Sources/FlickUI/Components/{FlickButton,FlickSwitch,Segmented,FlickTextField,Feedback,FlickMark,FlickWordmark,ProviderLogo,ClampedText,Format}.swift`
- Test: `Tests/FlickUITests/FormatTests.swift`

Porte `DESK/ui/src/index.css` (tokens), `lib/motion.ts`, `lib/format.ts` et `components/tv/{Button,Switch,Segmented,TextField,Feedback,FlickMark,FlickWordmark,ClampedText}.tsx`. Les tracés SVG viennent de `DESK/app/icons/basic/flick-mark.svg` et `flick-wordmark-flat.svg`.

**Interfaces:**
- Produces : `enum Theme`, avec les couleurs `background`, `foreground`, `card`, `mutedForeground`, `subtle`, `secondary`, `accent`, `border`, `hairline`, `input`, `ring`, `destructive`, `glassStrongOpaque`.
  - Conversion d'un gris oklch (chroma 0) : `v = srgbEncode(L*L*L)`, où `srgbEncode(x) = x <= 0.0031308 ? 12.92*x : 1.055*pow(x, 1/2.4) - 0.055`, puis l'opacité du token.
  - `destructive` = oklch(0.7 0.17 25), converti par la formule complète oklch → sRGB.
- Produces : `struct Metrics`, avec `gutter`, `pageTop`, `posterWidth`, `thumbWidth`, `cardGap`, `sidebarWidth`, `sidebarCollapsedWidth`, `contentLeft` et le rayon de base 14. Constantes statiques :

| Mise en page | gutter | pageTop | posterWidth | thumbWidth | cardGap | sidebarWidth | sidebarCollapsedWidth |
|---|---|---|---|---|---|---|---|
| `.desktop` (1 rem = 16 pt) | 56 | 64 | 168 | 320 | 24 | 248 | 90.4 |
| `.desktopCompact` (densité) | 56 | 64 | 144 | 272 | 18 | 248 | 90.4 |
| `.phone` (choix de ce plan) | 20 | 16 | 116 | 248 | 12 | — | — |

  `.flickFrame` arrive au chantier 4. Injection par `@Environment(\.metrics)`.
- Produces : `enum Motion`, avec :
  - `focus = .spring(response:dampingFraction:)`, équivalent de stiffness 420, damping 32, mass 0.7 ;
  - `panel` : 260 / 30 ;
  - `pill` : 500 / 40 ;
  - `enter = .timingCurve(0.32, 0.72, 0, 1, duration: 0.45)` ;
  - `ambient = .timingCurve(0.4, 0, 0.2, 1, duration: 1.1)`.

  Conversion : `.interpolatingSpring(mass:stiffness:damping:)` avec les valeurs brutes. `Motion.reduced` respecte *Animations = 0* et `accessibilityReduceMotion`.
- Produces : le modificateur `.flickGlass(_ style: GlassStyle = .regular, in shape:)`. Il vaut `glassEffect` quand `settings.appearance.blur` est vrai, sinon un fond `Theme.glassStrongOpaque`.
- Produces : `FlickButton(_ title:, icon:, variant: .primary/.glass/.ghost/.danger, size: .sm/.md/.lg/.icon/.iconLarge, action:)`. Focus et survol : blanc sur noir, ×1,08, ressort `focus`.
- Produces : `FlickSwitch`, `Segmented<T: Hashable>` (pilule par `matchedGeometryEffect`, ressort `pill`), `FlickTextField`, `Notice`, `Spinner`, `EmptyState`, `Pill`, `FlickMark`, `FlickWordmark(cropToMark: Bool)`, `ProviderLogo(kind:)` et `ClampedText`.
- Produces : `enum Format`, avec `runtime`, `clock`, `resolution`, `channels`, `bitrate`, `endTime` et la suite de `lib/format.ts`.

- [ ] **Step 1 : Tests.** Porter les 5 `it(...)` de `DESK/ui/src/lib/format.test.ts`, mêmes chaînes attendues. Ajouter `themeBackgroundIsOklch011` : `Theme.background` vaut sRGB ≈ (0,0.017,0.017)±0.003.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `swift test --package-path Packages/FlickKit --filter FormatTests`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.** Ajouter des `#Preview` pour chaque composant.
- [ ] **Step 4 : Vérifier.** Tests : PASS. Puis `scripts/build-all.sh` : `** BUILD SUCCEEDED **` ×3.
- [ ] **Step 5 : Commit.** `feat(ui): design tokens, motion, primitives`.

### Task 12 : Composants média et cadres (Shell)

**Files:**
- Create: `Sources/FlickUI/Components/{MediaCard,Shelf,Hero,ServerBadge,ItemMenu,SettingsList,FlickDialog,BackButton,Page}.swift`
- Create: `Sources/FlickUI/Shell/{AppModel,Navigation,NavItems,Sidebar,PhoneTabBar,AmbientBackdrop,Shell,RootView}.swift`
- Test: `Tests/FlickUITests/{NavItemsTests,NavigationTests}.swift`

Porte `DESK/ui/src/components/tv/{Card,Shelf,Hero,ServerBadge,ItemMenu,SettingsList,TvDialog,BackButton,Page}.tsx`, `shell/{Shell,Sidebar,AmbientBackdrop,TitleBar}.tsx`, `shell/navItems.ts`, `lib/{ambient,history,sidebar,servers}.ts`.

**Interfaces:**
- Consumes : `ServerRegistry`, `Catalog`, `ImageLoader`, `Store`.
- Produces : `@MainActor @Observable final class AppModel`, qui détient `store`, `settings` (sauvegardés à chaque modification), `registry`, `catalog`, `images`, `router` et `ambient: AmbientState`. `RootView` le crée et l'injecte par `.environment`.
- Produces : `enum Route: Hashable`, avec les cas `home`, `libraries(kind: LibraryKind?)`, `library(ItemRef)`, `item(ItemRef, section: String)`, `search`, `genre(ItemKind, String)` et `settings(section: String?)`. Puis `@Observable final class Router` avec `path: [Route]`, `section: String`, `go(_:)` et `back()` : Retour ferme d'abord le dialogue, sinon remonte la pile ; au premier niveau il ne fait rien.
- Produces : `NavItems.items(libraries:servers:) -> [NavItem]` et `NavItems.section(for: Route) -> String`, avec les règles de `navItems.ts`.
  - Au chantier 1, les entrées Favourites, Watch Together et Admin ne sont pas affichées : leurs écrans n'existent pas encore, et le registre de parité les garde en `todo`.
- Produces : la vue `Shell`, qui choisit la mise en page :
  - `.desktop` sur macOS et sur iPad en largeur régulière : barre latérale flottante en verre, repliable et mémorisée par appareil dans `UserDefaults` (`sidebar.collapsed`), wordmark rogné en mark quand elle est repliée ;
  - `.phone` sur iPhone et sur iPad en largeur compacte : `PhoneTabBar` en verre en bas, pilule glissante, mêmes entrées ;
  - **tvOS (intérim jusqu'au chantier 4)** : `TabView` système en haut avec les mêmes entrées.
- Produces : `AmbientBackdrop`. L'œuvre sélectionnée, floutée et assombrie (luminosité 0,62), avec deux sources lumineuses `MeshGradient` aux couleurs `base` et `accent` de la palette. Fondu `Motion.ambient`. Réglage *Artwork colour in background* (`appearance.backgroundIntensity`).
- Produces :
  - `MediaCard(item:, shape: .poster/.thumb, showsServer:)` : 2:3 ou 16:9, rayon 8 ou 12, progression, coche « vu ». Focus et survol : ×1,1, ombre profonde, reflet spéculaire, inclinaison vers le pointeur sur macOS et iPad (`onContinuousHover`).
  - `Shelf(title:, items:, shape:)` : défilement horizontal, `scrollTargetBehavior(.viewAligned)`, fondus de bord seulement là où le contenu continue.
  - `HeroBackdrop`, `TitleArt`, `MetaLine`, `ServerBadge`, `ItemMenu` (marquer vu/non vu, favori, aller à la série ou à la saison).
  - `SettingsGroup`, `ToggleRow`, `SelectRow`, `SliderRow`, `LinkRow`, `InfoRow`, `CompactRows`. Rayons concentriques : cadre 25, marge 6, lignes 19,6.
  - `FlickDialog`, `BackButton`, `Page`.
- Fenêtre macOS : barre de titre masquée. L'en-tête de la barre latérale laisse 28 pt en haut et 78 pt à gauche pour les feux tricolores.

- [ ] **Step 1 : Tests.**
  - `navItemsHideMoviesWithoutAMovieLibrary` ;
  - `detailKeepsTheSectionItWasOpenedFrom`, porté de `navSection` ;
  - `backAtTopLevelDoesNothing` ;
  - porter `DESK/ui/src/lib/history.test.ts`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `swift test --package-path Packages/FlickKit --filter "NavItemsTests|NavigationTests"`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Tests : PASS. `scripts/build-all.sh` : ×3 SUCCEEDED. Lancer sur le simulateur iPhone et sur macOS (`xcrun simctl boot`, `xcodebuild … -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build`, `simctl install` et `launch`), faire une capture `xcrun simctl io booted screenshot`, la regarder : barre d'onglets en verre en bas, fond noir.
- [ ] **Step 5 : Commit.** `feat(ui): media components and shells (desktop, phone, tvOS interim)`.

### Task 13 : Écrans Servers (ajout et gestion)

**Files:**
- Create: `Sources/FlickUI/Features/Servers/{ServersView,AddJellyfinFlow,AddPlexFlow,ServerRow}.swift`
- Test: `Tests/FlickUITests/AddJellyfinFlowTests.swift`

Porte `DESK/ui/src/features/servers/Servers.tsx` et la partie serveurs de `lib/servers.ts`.

**Interfaces:**
- Consumes : `ServerRegistry`.
- Produces : `ServersView`, affichée dans *Settings › Servers* : liste, statut (en ligne avec latence, non autorisé, injoignable), `FlickSwitch` pour activer ou désactiver, suppression avec confirmation.
- Produces : `@Observable final class AddJellyfinModel`, avec les états `address → probing → credentials(serverName) → quickConnect(code) → done | failed(message)`.
  - Quick Connect interroge le serveur toutes les 2 s.
  - Mêmes libellés que le desktop.
- Produces : `AddPlexModel`.
  - Il affiche le code PIN et le lien `plex.tv/link`, ouvert avec `openURL`.
  - Il interroge plex.tv toutes les 2 s, puis propose la liste des serveurs (`PlexServerChoice`) à cocher.
  - Il ajoute ensuite les serveurs cochés avec `addPlexServers`.
  - Une fois le serveur ajouté, `catalog` est rechargé et Home se met à jour.

- [ ] **Step 1 : Tests.**
  - `jellyfinFlowGoesFromAddressToCredentialsAfterProbe` : registre sur `StubURLProtocol` ;
  - `wrongPasswordShowsTheServerMessageAndStaysOnCredentials` ;
  - `quickConnectStopsPollingWhenCancelled`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `swift test --package-path Packages/FlickKit --filter AddJellyfinFlowTests`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Tests : PASS. Dans le simulateur iPhone, ajouter `watch.seoloon.work` avec le compte de `.env.local`, tapé à la main par l'exécutant et jamais commité. Attendu : le serveur « Seoflix » apparaît, en ligne.
- [ ] **Step 5 : Commit.** `feat(ui): add and manage Jellyfin and Plex servers`.

### Task 14 : Home

**Files:**
- Create: `Sources/FlickUI/Features/Home/{HomeView,HomeModel,Featured}.swift`
- Test: `Tests/FlickUITests/HomeModelTests.swift`

Porte `DESK/ui/src/features/home/Home.tsx`.

**Interfaces:**
- Consumes : `Catalog.home()`, `Catalog.recommendations()`, `AmbientState`.
- Produces : `HomeModel`, avec `rows`, `featured`, `issues` et `load()`.
- Produces : `HomeModel.pickFeatured(rows: [HomeRow], seed: UInt32) -> [MediaItem]`, algorithme exact du desktop :
  - PRNG mulberry32 ;
  - 6 diapositives au plus, 2 au plus par rangée ;
  - rangées de reprise exclues du pool principal ;
  - repli sur le reste ensuite.

  `HomeModel.sessionSeed` est tiré une fois par lancement.
- Produces : `HomeView`.
  - Carrousel en tête : hauteur `max(544, 74 % de l'écran)`, avance automatique toutes les 9 s, pause au survol ou au focus, pastilles qui se remplissent, Play ou « Resume · <restant> », fond ambiant de la diapositive regardée.
  - Puis les rangées : `continueWatching` et `nextUp` en vignettes 16:9, le reste en affiches.
  - Puis les recommandations.
  - Accueil vide : `FlickMark` et un lien vers *Settings › Servers*.
  - Le bouton Play ouvre la fiche jusqu'au chantier 2 (registre : `todo`).

- [ ] **Step 1 : Tests.**
  - `pickFeaturedIsStableForASeed` ;
  - `pickFeaturedTakesAtMostTwoPerRowThenLiftsTheCap` ;
  - `pickFeaturedSkipsResumeRowsAndWatchedTitlesFirst` ;
  - `pickFeaturedNeedsABackdrop`.

  Données construites avec `MediaItem(id:kind:title:)`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `swift test --package-path Packages/FlickKit --filter HomeModelTests`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Tests : PASS. Capture du simulateur iPhone et de macOS connectés à Seoflix : carrousel et rangées présents.
- [ ] **Step 5 : Commit.** `feat(ui): Home`.

### Task 15 : Libraries et grille

**Files:**
- Create: `Sources/FlickUI/Features/Library/{LibrariesView,LibraryGridView,LibraryGridModel}.swift`
- Test: `Tests/FlickUITests/LibraryGridModelTests.swift`

Porte `DESK/ui/src/features/library/{Libraries,LibraryGrid}.tsx`.

**Interfaces:**
- Produces : `LibrariesView(kind: LibraryKind?)`. Bibliothèques groupées par serveur, filtrées par type pour Movies et TV Shows.
- Produces : `LibraryGridModel`.
  - État : `items`, `total`, `sort`, `order`, `filter`.
  - `loadMore()` demande des pages de `limit = 60`, en `start` croissant, et s'arrête quand `items.count >= total`.
  - Changer le tri ou le filtre repart de zéro.
- Produces : `LibraryGridView`, grille `LazyVGrid` adaptative de largeur `metrics.posterWidth`. `Segmented` pour le tri et les filtres, comme le desktop. `BackButton`.

- [ ] **Step 1 : Tests.**
  - `gridRequestsPagesOfLimitAndStopsAtTotal` : `FakeProvider` à 10 000 éléments ; trois `loadMore()` font exactement trois requêtes `start` = 0, 60 et 120 ; aucune requête une fois le total atteint ;
  - `changingSortRestartsFromZero`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `swift test --package-path Packages/FlickKit --filter LibraryGridModelTests`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Attendu : PASS.
- [ ] **Step 5 : Commit.** `feat(ui): libraries and paged grid`.

### Task 16 : Fiche (Detail)

**Files:**
- Create: `Sources/FlickUI/Features/Detail/{DetailView,DetailModel,EpisodeList,CastRow}.swift`
- Test: `Tests/FlickUITests/DetailModelTests.swift`

Porte `DESK/ui/src/features/detail/Detail.tsx`.

**Interfaces:**
- Produces : `DetailModel(id: ItemRef)`, avec `item`, `seasons`, `episodes(season:)`, `similar`, `alsoOn: [ServerDescriptor]` (depuis `item.alternates`), `endTime(now:) -> Date?`, `toggleFavorite()` et `togglePlayed()`. Mise à jour optimiste, annulée en cas d'erreur, avec une `Notice`.
- Produces : `DetailView`.
  - Héros avec `TitleArt` (le logo de l'œuvre s'il existe), `MetaLine`, l'heure de fin estimée, Play / Resume (registre : `todo` chantier 2), favori, vu, versions (`Segmented`).
  - Sélecteur de saisons et liste d'épisodes pour une série.
  - « Also on » avec `ServerBadge`.
  - Rangée du casting, sans navigation avant le chantier 3.
  - Similaires.
  - Fond ambiant de l'œuvre.

- [ ] **Step 1 : Tests.**
  - `endTimeIsNowPlusRemainingRuntime` : runtime 2 h, position 30 min, à 20 h 00 → 21 h 30 ;
  - `alsoOnListsTheOtherServersOfAMergedTitle` ;
  - `favoriteToggleRollsBackOnError`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `swift test --package-path Packages/FlickKit --filter DetailModelTests`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Tests : PASS. Capture d'une fiche de film et d'une fiche de série sur Seoflix.
- [ ] **Step 5 : Commit.** `feat(ui): detail page`.

### Task 17 : Search et genres

**Files:**
- Create: `Sources/FlickUI/Features/Search/{SearchView,SearchModel,GenreGridView,GenreTile}.swift`
- Test: `Tests/FlickUITests/SearchModelTests.swift`

Porte `DESK/ui/src/features/search/{Search,GenreGrid,GenreTile}.tsx`.

**Interfaces:**
- Produces : `SearchModel`.
  - État : `term`, `results`, `issues`.
  - Délai de 300 ms après la frappe ; une recherche en cours est annulée par une nouvelle frappe.
  - Terme vide : la grille des genres s'affiche à la place.
- Produces : `SearchView`, `GenreGridView(kind:genre:)` (via `Catalog.byGenre`), `GenreTile`.

- [ ] **Step 1 : Tests.**
  - `typingQuicklySendsOneSearchForTheLastTerm` : horloge injectable `Clock` ;
  - `emptyTermShowsGenresAndSendsNoSearch`.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `swift test --package-path Packages/FlickKit --filter SearchModelTests`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Attendu : PASS.
- [ ] **Step 5 : Commit.** `feat(ui): search and genres`.

### Task 18 : Settings (sections du socle)

**Files:**
- Create: `Sources/FlickUI/Features/Settings/{SettingsView,SettingsSections}.swift`, `LicensesView.swift`
- Create: `Packages/FlickKit/Sources/FlickUI/Resources/Licenses/` (MPL-2.0 et licence de GRDB)

Porte `DESK/ui/src/features/settings/Settings.tsx`, mais seulement les sections General, Appearance (Look, Motion and effects), Connection, Cache, Notifications, Privacy, About et Servers (tâche 13). Les autres sections arrivent avec leur chantier (registre). La section Updates est supprimée (spec §5).

**Interfaces:**
- Consumes : `AppModel.settings` (liaison qui sauvegarde à chaque modification) et `ImageCache.clear()`.
- Produces : `SettingsView(section:)`.
  - macOS et iPad : colonne de sections à gauche et contenu à droite, comme le desktop.
  - iPhone : liste de sections, puis la page de la section.
  - Lignes construites avec les composants `SettingsList` de la tâche 12.
  - *Clear artwork cache* affiche la taille libérée.
  - *About* : version, build et lien vers les licences.

- [ ] **Step 1 : Test.** `changingASettingPersistsIt` : modifier `appearance.blur` via `AppModel`, recharger `Store`, la valeur est conservée.
- [ ] **Step 2 : Vérifier l'échec.** Lancer `swift test --package-path Packages/FlickKit --filter changingASettingPersistsIt`. Attendu : FAIL.
- [ ] **Step 3 : Implémenter.**
- [ ] **Step 4 : Vérifier.** Test : PASS. Vérifier à l'écran que désactiver *Frosted glass* rend les surfaces opaques immédiatement.
- [ ] **Step 5 : Commit.** `feat(ui): settings (foundation sections) and licenses`.

### Task 19 : Vérification de fin de chantier

**Files:**
- Modify: `docs/parity.md`

- [ ] **Step 1 : Tests du paquet.** Lancer `swift test --package-path Packages/FlickKit`. Attendu : tout passe, tests live compris quand `.env.local` est chargé.
- [ ] **Step 2 : Compilation.** Lancer `scripts/build-all.sh`. Attendu : ×3 SUCCEEDED, aucun avertissement de concurrence.
- [ ] **Step 3 : Captures.** Prendre des captures de Home, d'une fiche, d'une grille, de Search et de Settings sur le simulateur iPhone, le simulateur iPad, le simulateur Apple TV et macOS, et les ranger dans le scratchpad pour les montrer à l'auteur.
- [ ] **Step 4 : Registre.** Toutes les lignes `Chantier = 1` doivent être `ported`, `adapted` ou `dropped`. Lancer `grep -E "\| 1 \|.*\| todo" docs/parity.md`. Attendu : aucune sortie.
- [ ] **Step 5 : Commit.** `docs: parity ledger after chantier 1`.
