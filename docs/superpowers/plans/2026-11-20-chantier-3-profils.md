# Chantier 3 — Profils, favoris, personnes : plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Sur iOS, iPadOS, tvOS et macOS, Flick gère plusieurs personnes comme le desktop :
- profils A / B / C ;
- « Who's watching? » au démarrage, changement rapide, PIN Flick (Argon2id, verrouillage croissant) ;
- PIN Plex des membres Plex Home, connexions Jellyfin sans mot de passe à la première utilisation ;
- fusion / séparation, réglages personnels par profil.

S'y ajoutent les Favoris (favoris Jellyfin + Watchlist plex.tv) et les pages personnes complétées par TMDB (clé au Trousseau).

**Architecture:**
- Les règles pures vont dans `FlickCore` (types de `core/src/profile.rs`) et dans `FlickStorage` :
  - `Pin.swift`, port de `storage/src/pin.rs` ;
  - `Profiles.swift`, port de `storage/src/profiles.rs` ;
  - `Store` qui lit et écrit `profiles.json`.
- L'orchestration (`app/src/commands/profiles.rs` + la partie profils de `app/src/state.rs`) devient `ProfileService` dans `FlickCatalog`, à côté de `ServerRegistry`. Ce dernier apprend à ne charger que les connexions « chargeables ».
- TMDB devient `FlickProviders/TMDB`, port de `providers/tmdb`.
- Les commandes `people.rs` deviennent `PeopleService` dans `FlickCatalog`.
- L'interface va dans `FlickUI/Features/{Profiles,Favorites,Person}` et dans deux sections de réglages (Profiles, Metadata).

**Tech Stack:** Swift 6 (concurrence stricte), SwiftUI, Swift Testing, GRDB (cache existant), **swift-sodium** (Argon2id, nouvelle dépendance), Keychain (`Secrets`), Xcode 27.1.

**Spec:** `docs/superpowers/specs/2026-11-14-flick-swift-design.md`. Lire §1, §4.4, §4.5, §5, §6 et §7 avant toute tâche.

**Source desktop** (abrégée `DESK/`) : `/Users/seoloon/Documents/GitHub/Projets perso/flick_desktop`. « Porter `DESK/x` » a le même sens qu'aux chantiers 1 et 2 :
- même comportement, mêmes cas limites ;
- mêmes messages anglais mot pour mot ;
- les `#[test]` et les tests Vitest portés avec les mêmes assertions.

Fichiers desktop de ce chantier :
- `crates/core/src/profile.rs`, `crates/storage/src/{profiles,pin}.rs`, `app/src/commands/{profiles,people}.rs`, `app/src/state.rs` (l. 150-440), `app/src/commands/system.rs` (`settings_set`, `tmdb_palette`) ;
- `crates/providers/tmdb/{src,tests}` ;
- `ui/src/features/{profiles,favorites,person}/*`, `ui/src/features/settings/TmdbSettings.tsx` ;
- `ui/src/components/tv/{AccountPills,PinPad,ProfileAvatar,TmdbLogo}.tsx`, `ui/src/lib/{profiles,favorites,person}.ts` et leurs tests.

## Global Constraints

- Cibles minimales iOS / iPadOS / tvOS / macOS **26**. Bundle ID `com.seoloon.flick`, équipe `G7UL7XV2ZF`.
  - **Le compte Apple est prêté** : ne rien toucher dessus, ni certificat, ni identifiant, ni appareil. **Ne jamais signer ni enregistrer d'appareil.**
  - Toutes les compilations se font avec `CODE_SIGNING_ALLOWED=NO` (`scripts/build-all.sh`, `scripts/run.sh`).
- Licence **MPL-2.0**, aucune dépendance GPL. swift-sodium (ISC) et libsodium (ISC) vont dans l'écran Licences (`Resources/Licenses`). MPVKit reste en LGPL : aucun `*GPL*` ni `*smbclient*` dans `Flick.app`.
- **Le desktop est la spécification fonctionnelle.** Ses nombres priment sur toute valeur devinée :
  - PIN de 4 chiffres exactement ;
  - verrouillage après 5 échecs : 30 s, puis 60 s au 6e, puis 300 s ;
  - découverte : 3 s par serveur ;
  - fondu de sortie au changement de profil : 200 ms (`LEAVE_MS`) ; intro du sélecteur : 700 ms (`INTRO_MS`) ;
  - TMDB : réponses gardées 7 jours, une personne inconnue redemandée après 1 jour ;
  - au plus 20 cartes « Also known for » ;
  - couleurs de profil `#5e8bff #ff6b6b #3ecf8e #ffb547 #b07cff #ff7ac6 #35c6d6 #a3a3a3`.
- Un PIN n'est jamais stocké ni loggé en clair : seule la chaîne PHC Argon2id va dans `profiles.json`. Les jetons et la clé TMDB ne vont jamais dans les logs ni les messages. Toute URL loggée passe par `Redact.tokens`, et la clé TMDB (`api_key=`) doit y être masquée elle aussi.
- Interface en **anglais**, libellés du desktop mot pour mot, via `L("…")` et le String Catalog. Monochrome, verre natif (`.flickGlass`), pas de `List` / `Form` système visibles. Ressorts du desktop (`focusSpring`, `panelSpring`, `pillSpring`) via `Motion.swift`.
- Swift 6, concurrence stricte. Types du modèle `Sendable`, `Codable`, `Hashable`. JSON avec les noms et discriminants du desktop : `profiles.json` se lit comme celui du desktop (`camelCase`, `origin` étiqueté par `kind`, champs absents → valeurs par défaut sûres).
- Documents persistants via `Store` uniquement : `profiles.json` sur macOS / iOS, `UserDefaults` sur tvOS, comme `settings.json`.
- Disque :
  - avant de compiler, exporter `SCRATCH=/private/tmp/claude-501/-Users-seoloon-Documents-FlickSwift/f82c6ef0-64ee-46af-bc84-0a30d7428184/scratchpad` ;
  - tests : `scripts/test.sh --scratch-path "$SCRATCH/swiftpm"` (`FLICK_MPV_TESTS=1` et `--skip LiveTests` pour la passe complète) ;
  - compilations : `DERIVED_DATA="$SCRATCH/dd" SPM_DIR="$SCRATCH/spm" scripts/build-all.sh` ;
  - ne rien supprimer hors du scratchpad sans l'accord de l'auteur.
- Compte Jellyfin de test (`.env.local`, jamais affiché ni commité) : au plus UNE tentative de connexion réelle, puis on s'arrête en cas d'échec. Aucun test n'écrit sur le serveur. Pas d'appel réseau réel à plex.tv ni à TMDB dans les tests (talons `StubURLProtocol`).
- Chaque tâche met à jour `docs/parity.md` : statut et chemins Swift (source + test) des lignes qu'elle couvre. Le chantier se clôt avec **zéro `todo`** dans la colonne chantier 3.
- Ne jamais commiter `FlickSwift.xcodeproj/xcuserdata/…`. Pas de push (aucun remote).

## Review Focus

1. **Forcer un PIN.** Les mauvais PIN s'accumulent, par profil, dans le désordre :
   - par le sélecteur, le changement rapide, l'éditeur ou un changement de mode ;
   - un `nil` (invite affichée, rien tapé) n'est jamais une tentative ;
   - un changement de réglage qui ne demande pas de PIN n'est jamais bloqué par un verrou en cours.

   → Tâche 3 : les 12 tests portés de `pin.rs`. Tâche 6 : `everyPinEntryPointSharesTheProfilesGuard`.
2. **Un serveur hors ligne pendant la découverte.**
   - Le sélecteur s'affiche aussitôt avec la dernière liste.
   - Ce serveur garde ses utilisateurs et passe « offline ».
   - Plex sans jeton de compte compte comme un échec, pas comme une liste vide.
   - Un serveur lent ne bloque pas plus de 3 s.

   → Tâche 6 : `discoveryKeepsTheLastListOfAServerThatDoesNotAnswer`, `aSlowServerNeverHoldsThePickerPastThreeSeconds`, `plexWithoutAnAccountTokenKeepsItsMembers`.
3. **Le profil précédent ne réapparaît jamais après un changement**, même pendant une image : Home, bibliothèques, drapeaux (`overrides`), fond ambiant, réglages personnels. Une réponse tardive d'un chargement lancé sous l'ancien profil est ignorée. → Tâche 7 : `switchingDropsThePreviousProfilesDataAndLateAnswers`.
4. **Un membre Plex protégé ne se charge jamais sans son PIN Plex dans cette exécution.** Vérifier l'un n'ouvre pas l'autre. Le verrou plex.tv ne se confond pas avec une session plex.tv expirée. → Tâche 4 : tests portés de `loadable`. Tâche 6 : `aWrongPlexPinIsWrongPinButAnExpiredAccountIsAFailedServer`.
5. **Supprimer un serveur ou un profil ne laisse rien de bancal.**
   - Retirer une connexion la retire des `connections` / `detached` de chaque profil.
   - Supprimer un profil manuel rend les connexions que plus personne n'utilise, et l'interface propose de les retirer.
   - Un profil dérivé (mode B) se masque, il ne se supprime pas.

   → Tâche 5 : `removingAServerCleansEveryProfile`, `deletingAManualProfileReturnsOrphanConnections`, `derivedProfilesAreHiddenNotDeleted`.

## Décisions du plan

- **D1. Argon2id par swift-sodium** (`https://github.com/jedisct1/swift-sodium`, produit `Sodium`, ISC). Spec §4.4.
  - Version : épinglée exactement (`exact:`) sur le dernier tag publié, vérifié au moment de la tâche 3.
  - Paramètres : ceux d'`Argon2::default()` du desktop, `m = 19456 KiB`, `t = 2`, `p = 1`, via `pwHash.str(passwd:opsLimit:memLimit:alg: .Argon2ID13)` et `strVerify`. Le hash est la chaîne PHC standard.
  - Si le binaire `Clibsodium` n'a pas de tranche tvOS (appareil et simulateur), la tâche 3 s'arrête en BLOCKED : aucun repli sur un hachage plus faible sans décision.
- **D2. Où vit le code.** Règles pures dans `FlickStorage` (`Pin.swift`, `Profiles.swift`), comme `oneshot_storage`. Orchestration dans `FlickCatalog/ProfileService.swift` : `@MainActor @Observable`, une instance par app, créée par `AppModel`. Elle détient :
  - `ProfilesConfig`, le profil actif et les gardes PIN par profil ;
  - la garde de configuration, `verifiedPlex` et `offline`.

  `ServerRegistry` ne connaît pas les profils : il reçoit un filtre `loadable: (ServerDescriptor) -> Bool` par `setLoadable(_:)`, puis `restore()`.
- **D3. Nom du premier profil manuel** (modes A / C, desktop : `$USER`) : `ProcessInfo.processInfo.fullUserName` sur macOS (premier mot non vide, sinon `NSUserName()`) ; « Me » sur iOS / tvOS, où le nom de l'appareil est générique.
- **D4. Changement rapide (ProfileSwitcher)** :
  - macOS / iPad : dans l'en-tête de la barre latérale, comme le desktop ;
  - iPhone et barre d'onglets tvOS provisoire : la barre se termine par l'avatar du profil actif, qui ouvre le même panneau en verre. Le chantier 4 remplacera la barre tvOS par celle de Flick Frame, qui fait pareil.
- **D5. Séquence de changement**, port de `lib/profiles.ts` `switchProfile` :
  1. `phase = .leaving` (fondu du contenu, 200 ms) en même temps que `ProfileService.switch` ;
  2. puis `AppModel.resetForProfile()` : overrides et `playbackPatches` vidés, `homeGeneration` incrémenté, fond ambiant remis à zéro, routeur de chaque fenêtre ramené à Home, bibliothèques rechargées, réglages effectifs appliqués ;
  3. puis `phase = .entering` ; `finishSwitch()` une fois l'écran revenu.

  Le cache SQLite des métadonnées n'est pas vidé : il est indexé par connexion, donc déjà propre à chaque profil.
- **D6. Réglages personnels**, port de `settings_set`. Quand un profil est actif, `AppModel.settings` sauvegarde `splitSettings(effective:base:)` : la part partagée va au `Store`, la part personnelle à `profile.prefs`, via `ProfileService.updatePrefs`. À l'activation, les réglages effectifs sont ceux du `Store` avec `prefs.apply(to:)`.
- **D7. Le PIN Plex se tape sur le même `PinPad`** (4 chiffres, comme plex.tv).
- **D8. Clé TMDB au Trousseau**, entrée `"tmdb-key"` via `Secrets`. Langue des réponses TMDB : `settings.appearance.language` si elle est réglée, sinon `Locale.preferredLanguages.first`, sinon `en-US`, comme `uiLanguage` du desktop.
- **D9. Navigation.** Nouvelles routes :
  - `Route.favorites` : section `"favorites"`, entrée de navigation « Favourites » (icône `heart`) affichée dès qu'un serveur est connecté, comme `navItems.ts` ;
  - `Route.person(ItemRef, name: String, from: ItemRef?)`, qui reste dans la section d'où elle est ouverte.

  `ProfilePicker` n'est pas une route : c'est une surcouche plein écran de `RootView`, hors coquille, comme `/profiles` hors Shell au desktop.
- **D10. Aucun réseau réel dans les tests.** TMDB, plex.tv et Jellyfin passent par `StubURLProtocol` avec les corps JSON des tests Rust (`wiremock`) copiés en fixtures. Les essais réels (plusieurs comptes Jellyfin, Plex Home avec PIN, clé TMDB) vont à la liste de vérifications de l'auteur.

---

### Task 1: Reliquats du chantier 2

**Files:**
- Modify: `Packages/FlickKit/Sources/FlickUI/Shell/AppModel.swift` (règle `lastPlayed >= since`), `Packages/FlickKit/Sources/FlickPlayer/PlayerSession+Events.swift` (ou le fichier qui détient `reportWaiters`), `Packages/FlickKit/Sources/FlickUI/Features/Settings/AudioRows.swift`, `Packages/FlickKit/Tests/FlickUITests/SettingsTests.swift`, `docs/parity.md`
- Test: `Packages/FlickKit/Tests/FlickUITests/AppModelTests.swift` (ou le fichier des tests d'overrides existant)

Contexte : journal `.superpowers/sdd/2026-11-15-chantier-2-lecteur/progress.md`, lignes « Final: parked » et « Task 21b: minor ».

- [ ] **Step 1: Test RED** `aCopyReadBeforeTheStopAnswerIsNotFresh`. Une lecture commence à T0 et le rapport Stop reçoit sa réponse à T2. Une copie serveur lue à T1 (entre les deux), avec `lastPlayed >= T0`, ne remplace pas l'override. Une copie lue après T2 le remplace.
- [ ] **Step 2: Implémenter.**
  - Un override de lecture garde `since` et gagne `answeredAt: Date?`, posé quand le Stop reçoit sa réponse. Il ne cède qu'à une donnée lue après `answeredAt`.
  - Les lectures du catalogue portent déjà leur heure de lecture, ou la reçoivent, sans changer leur forme publique.
  - Ajouter à la ligne du registre « cycle de session » les limites de la règle : `lastPlayed` absent ou remis à zéro ailleurs, décalage d'horloge, horodatage Plex à la seconde.
- [ ] **Step 3: Petits points reportés.**
  - Commentaire de doc mal placé dans `SettingsTests.swift` (l. 268-281).
  - Un waiter annulé retiré tout de suite de `reportWaiters`.
  - `AudioRows` : pas de `note:` vide sur tvOS ; commentaire de tête remis en forme.
- [ ] **Step 4: Vérifier.** Suite complète, `build-all` ×3.
- [ ] **Step 5: Commit** `fix(app): playback overrides yield only to reads after the Stop answer; chantier 2 leftovers`.

### Task 2: Modèle des profils (FlickCore)

**Files:**
- Create: `Packages/FlickKit/Sources/FlickCore/Profile.swift`
- Test: `Packages/FlickKit/Tests/FlickCoreTests/ProfileTests.swift`

**Interfaces — Produces** (port de `core/src/profile.rs`, mêmes champs, mêmes valeurs par défaut) :
- `ProfileID` (UUID, `Codable` en chaîne, `init?(_ string:)`, `description`).
- `ProfileMode { serverUsers, local, linked }`.
- `AvatarStyle { server, initials }`.
- `ProfileOrigin { manual, derived(key: String) }` : JSON `{"kind":"manual"}` / `{"kind":"derived","key":…}`.
- `Profile` : `id, name, avatar, color, pin: String?, connections: [ServerID], prefs: PersonalSettings, origin, hidden, detached: [ServerID], merged: [String]`, et `init(name:color:origin:prefs:)`.
- `DiscoveredUser` : `server: ServerID, kind: ProviderKind, remoteUserID, switchID: String?, name, avatar: URL?, hasPassword, protected`.
- `ProfilesConfig` : `enabled = false`, `mode = .serverUsers`, `askOnStartup = true`, `lastProfile: ProfileID?`, `profiles`, `discovered`.
- `AccountState { connected, disabled, pending, offline }`.
- `ProfileAccount` : `kind, serverName, userName, state, connection: ServerID?, baseURL, needsPassword, plexPin`.
- `ProfileCard` : `id, name, color, avatarKey: String?, locked, hidden, merged, accounts`.
- `ProfilesState` : `enabled, mode, askOnStartup, active: ProfileID?, profiles: [ProfileCard], anyLocked`.

- [ ] **Step 1: Tests portés (3)** : `missingFileFieldsTakeSafeDefaults` (`{"enabled":true}` → `askOnStartup`, mode `serverUsers` ; défaut `enabled == false`), `originRoundtripsAsTaggedJSON` (encodé exactement `{"kind":"derived","key":"antoine"}`), `profileIDParsesFromItsDescription`.
- [ ] **Step 2: RED, puis implémenter.** Décodage tolérant comme `Settings` (`c.fill`).
- [ ] **Step 3: Vérifier** (`--filter ProfileTests`), registre : ligne `crates/core/src/profile.rs (3 tests)` → `ported`.
- [ ] **Step 4: Commit** `feat(core): profile model`.

### Task 3: PIN Argon2id et verrouillage (FlickStorage)

**Files:**
- Modify: `Packages/FlickKit/Package.swift` (swift-sodium, D1 ; `FlickStorage` dépend de `Sodium`)
- Create: `Packages/FlickKit/Sources/FlickStorage/Pin.swift`, `Packages/FlickKit/Sources/FlickUI/Resources/Licenses/` (texte ISC de swift-sodium et de libsodium, même format que les licences existantes), entrée correspondante dans `LicensesView`
- Test: `Packages/FlickKit/Tests/FlickStorageTests/PinTests.swift`

**Interfaces — Produces:**
- `enum PIN` :
  - `static func hash(_ pin: String) throws(FlickError) -> String` : `.invalid` avec le code `profPinFormat` et « A PIN is exactly 4 digits. » ;
  - `static func verify(hash: String, pin: String) -> Bool`.
- `struct PinGuard: Sendable` :
  - `func check(now: ContinuousClock.Instant) -> Duration?` : `nil` = ouvert, sinon l'attente restante ;
  - `mutating func fail(now:)` ;
  - `mutating func succeed()`.
- `static func checkPIN(hash: String?, given: String?, guard: inout PinGuard, now:) throws(FlickError)` : `.wrongPin` / `.pinLocked(seconds)`, au moins 1 s.
- `static func authorizeConfigChange(_ config: ProfilesConfig, enabled: Bool, mode: ProfileMode, pin: String?) throws(FlickError)` et `authorizeConfigChangeGuarded(…, guard: inout PinGuard, now:)`.

- [ ] **Step 1: Ajouter la dépendance** (D1). Vérifier les tranches `ios-arm64`, simulateur iOS, `tvos-arm64`, simulateur tvOS et macOS du binaire, et l'écrire dans le rapport. S'il n'y a pas de tranche tvOS : BLOCKED.
- [ ] **Step 2: Porter les 12 tests de `pin.rs`** avec leurs noms en camelCase (`pinsHashAndVerify`, `onlyFourDigitsArePins`, `guardLocksAfterFiveFailuresThenLonger` …). Mêmes assertions, dont 30 s au 5e échec, 60 s au 6e, 300 s ensuite. L'heure est injectée (`ContinuousClock.now + .seconds(n)`).
- [ ] **Step 3: RED, puis implémenter.** Le hachage tourne hors de l'acteur principal : les appelants l'invoquent depuis une tâche détachée. Argon2 prend des dizaines de millisecondes.
- [ ] **Step 4: Vérifier.** Tests, `build-all` ×3, contrôle des licences. Registre : `crates/storage/src/pin.rs (12 tests)` → `ported`.
- [ ] **Step 5: Commit** `feat(storage): argon2id profile PINs with growing lockout`.

### Task 4: Règles des profils et `profiles.json` (FlickStorage)

**Files:**
- Create: `Packages/FlickKit/Sources/FlickStorage/Profiles.swift`
- Modify: `Packages/FlickKit/Sources/FlickStorage/Store.swift` (`loadProfiles() -> ProfilesConfig`, `saveProfiles(_:) throws`, document `profiles.json`, `UserDefaults` sur tvOS)
- Test: `Packages/FlickKit/Tests/FlickStorageTests/ProfilesTests.swift`

**Interfaces — Produces** (port de `storage/src/profiles.rs`) :
- `enum Profiles` :
  - `static let colors: [String]` (les 8 couleurs) ;
  - `struct ResolvedAccount`, `struct Resolved` ;
  - `static func resolve(_ config: inout ProfilesConfig, servers: [ServerDescriptor], defaults: () -> PersonalSettings) -> [Resolved]` ;
  - `connections(of:) -> [ServerID]`, `avatar(of:) -> URL?` ;
  - `card(_:offline:) -> ProfileCard` (`avatarKey` = 12 premiers caractères de `avatarCacheKey(url)`) ;
  - `bestMatch(_:loaded:) -> ProfileID?` ;
  - `loadable(servers:discovered:wanted:verified:multiUser:) -> [ServerID]` ;
  - `lockedOwners(_ all: [Profile], id:, next:) -> [ProfileID]`.

  `TextRules.normalizeName` existe déjà.

- [ ] **Step 1: Porter les 17 tests de `profiles.rs`**, de `namesMatchAcrossCaseAccentsAndSpaces` à `attachingAConnectionToTheActiveProfileRespectsLockedOwners`. Ajouter `profilesDocumentRoundtripsThroughTheStore`, sur macOS et sur un `Store` en `UserDefaults`.
- [ ] **Step 2: RED, puis implémenter.** `colorFor(key)` reprend exactement le hachage du desktop : `h = h &* 31 &+ byte` sur des `UInt32`, puis `colors[h % 8]`.
- [ ] **Step 3: Vérifier**, registre : `crates/storage/src/profiles.rs (17 tests)` → `ported`.
- [ ] **Step 4: Commit** `feat(storage): profile rules and profiles.json`.

### Task 5: `ProfileService` — état, modes, édition (FlickCatalog)

**Files:**
- Create: `Packages/FlickKit/Sources/FlickCatalog/ProfileService.swift`
- Modify: `Packages/FlickKit/Sources/FlickCatalog/ServerRegistry.swift` :
  - `setLoadable(_:)` (D2) ;
  - `entries(all: Bool)` : les connexions du profil actif seulement, sauf `all`, comme `servers_list` ;
  - `register(_:token:attach:)` : en modes A / C, une nouvelle connexion rejoint le profil actif, sauf si un profil à PIN la possède (`attach_to_active`) ;
  - `remove` nettoie les profils par un rappel du service.
- Test: `Packages/FlickKit/Tests/FlickCatalogTests/ProfileServiceTests.swift`

**Interfaces — Produces** (`@MainActor @Observable final class ProfileService`) :
- Constructeur : `init(store: Store, registry: ServerRegistry, settings: @escaping () -> Settings, clock: any Clock<Duration> = ContinuousClock())`.
- État : `private(set) var state: ProfilesState`, `var activeID: ProfileID?`.
- `func configure(enabled:mode:askOnStartup:pin:) async throws(FlickError)`. En modes A / C sans profil manuel, crée le premier profil (D3) avec toutes les connexions.
- `func checkPIN(_ id: ProfileID, _ pin: String?) async throws(FlickError)` : une `PinGuard` par profil, partagée par tous les points d'entrée.
- `func create(name:color:) throws(FlickError) -> ProfileID` (« A profile needs a name. »).
- `func update(_ id:, edit: ProfileEdit, pin:, ownerPin:) async throws(FlickError)`, avec `struct ProfileEdit { name, color, avatar, connections, hidden }`, tous optionnels.
- `func setPIN(_ id:, current:, next:) async throws(FlickError)`.
- `func detach(_ id:, connection:, pin:) async throws(FlickError)`.
- `func merge(from:into:pin:intoPin:) async throws(FlickError)`, `func unmerge(_ id:, pin:) async throws(FlickError)`.
- `func delete(_ id:, pin:) async throws(FlickError) -> [ServerID]` : connexions orphelines.
- `func activate(_ id:) throws(FlickError) -> [String]` : serveurs non chargés.
- `func resumeLastProfile() -> Bool`.
- `func updatePrefs(_ prefs: PersonalSettings)` (D6).
- `var effectiveSettings: Settings` : le `Store` avec les `prefs` du profil actif.

Messages et codes du desktop mot pour mot (`profNotFound`, `profBusy`, `profName`, `profAccount`, `profMergeSelf`, `PROF_MERGE_KIND` « Only profiles made from server users can be merged. », `PROF_HIDE_ONLY` « Profiles made from server users are hidden, not deleted. Hide it instead. »). Ajouter à `Codes.swift` ceux qui manquent, avec le même identifiant `FLK-PROF-…` que le desktop.

- [ ] **Step 1: Tests (RED)** :
  - `configureNeedsAPinToTurnMultiUserOffOrChangeMode` ;
  - `enablingKeepsThePersonInTheProfileHoldingWhatIsLoaded` (`bestMatch`) ;
  - `manualModesStartWithOneProfileHoldingEveryConnection` ;
  - `everyPinEntryPointSharesTheProfilesGuard` ;
  - `linkingALockedProfilesConnectionNeedsTheOwnersPin` ;
  - `mergeIsTransitiveAndUnmergeRestoresThePeople` ;
  - `removingAServerCleansEveryProfile` ;
  - `deletingAManualProfileReturnsOrphanConnections` ;
  - `derivedProfilesAreHiddenNotDeleted` ;
  - `resumeSkipsAProfileThatNeedsTyping` ;
  - `settingsEditedUnderAProfileSplitBetweenStoreAndProfile`.

  Registre et catalogue de test : `FakeProvider` et un `Store` temporaire.
- [ ] **Step 2: Implémenter.** Ne jamais garder d'état muté pendant un `await` de hachage : copier, hacher, puis réappliquer, comme le desktop clone avant `authorize_config_change_guarded`.
- [ ] **Step 3: Vérifier.** Suite FlickCatalog + suite complète. Registre : `profiles_state`, `profiles_configure`, `profile_check_pin`, `profile_create`, `profile_update`, `profile_set_pin`, `profile_detach`, `profile_merge`, `profile_unmerge`, `profile_delete` → `ported`.
- [ ] **Step 4: Commit** `feat(catalog): profile service (modes, PINs, edits, merges)`.

### Task 6: `ProfileService` — découverte et changement de profil

**Files:**
- Modify: `Packages/FlickKit/Sources/FlickCatalog/ProfileService.swift`, `Packages/FlickKit/Sources/FlickCatalog/ServerRegistry.swift` (enregistrer les serveurs d'un membre Plex Home avec son jeton, filtrés aux machines déjà configurées : port de `register_plex(…, PlexUser::HomeMember)` ; `homeMember = true`)
- Test: `Packages/FlickKit/Tests/FlickCatalogTests/ProfileSwitchTests.swift`

**Interfaces:**
- Consumes : `JellyfinAuth.publicUsers(base:)`, `JellyfinAuth.login(base:username:password:)`, `PlexAuth.homeUsers(accountToken:)`, `PlexAuth.switchUser(accountToken:uuid:pin:)`, `PlexAuth.account(token:)`.
- Produces :
  - `func discover() async -> ProfilesState`. Jellyfin et Plex en parallèle, 3 s par serveur, un seul appel par serveur physique (`remoteID`). Échec ou pas de jeton : la dernière liste est gardée, le serveur passe « offline ».
  - `func switchTo(_ id: ProfileID, pin: String?, plexPin: String?) async throws(FlickError) -> SwitchOutcome`, avec `struct SwitchOutcome { failed: [String] }`. Un seul changement à la fois (`profBusy`). Les membres Plex non connectés, et les protégés à chaque fois : `switchUser`. Refus avec PIN : `.wrongPin`, sauf si `account(token:)` échoue aussi, auquel cas le serveur est noté en échec. Jellyfin sans mot de passe : `login` avec un mot de passe vide. `verifiedPlex` remplacé, pas fusionné.

- [ ] **Step 1: Tests (RED)**, réseau en `StubURLProtocol` :
  - `discoveryKeepsTheLastListOfAServerThatDoesNotAnswer` ;
  - `aSlowServerNeverHoldsThePickerPastThreeSeconds` (horloge injectée ou délai de talon > 3 s, durée mesurée < 4 s) ;
  - `plexWithoutAnAccountTokenKeepsItsMembers` ;
  - `switchingSignsInAPasswordlessJellyfinUser` ;
  - `aProtectedPlexMemberNeedsThePlexPinEveryTime` ;
  - `aWrongPlexPinIsWrongPinButAnExpiredAccountIsAFailedServer` ;
  - `verifiedPlexUsersAreReplacedNotMergedOnSwitch` ;
  - `aSecondSwitchWhileOneRunsIsBusy`.
- [ ] **Step 2: Implémenter.**
- [ ] **Step 3: Vérifier**, registre : `profiles_discover`, `profile_switch` → `ported`.
- [ ] **Step 4: Commit** `feat(catalog): server user discovery and profile switching`.

### Task 7: Brancher les profils dans l'app (AppModel, démarrage, réglages)

**Files:**
- Modify: `Packages/FlickKit/Sources/FlickUI/Shell/AppModel.swift` :
  - `let profiles: ProfileService` ;
  - au démarrage `start()` : `resumeLastProfile()`, puis restauration ;
  - `settings` qui sépare la part partagée et la part personnelle (D6) ;
  - `resetForProfile()` (D5) ;
  - `switchPhase: SwitchPhase` (`idle` / `leaving` / `entering`) ;
  - `func switchProfile(_ id:, pin:, plexPin:) async throws -> SwitchOutcome` (port de `lib/profiles.ts` `switchProfile`) ;
  - `finishSwitch()`.
- Modify: `Packages/FlickKit/Sources/FlickUI/Shell/RootView.swift` : fondu du contenu sur `switchPhase` ; garde de démarrage qui ouvre le sélecteur une fois (multi-utilisateur actif, personne de choisi, `anyPickable`), port de `ProfileGate`.
- Test: `Packages/FlickKit/Tests/FlickUITests/ProfileSwitchFlowTests.swift`

- [ ] **Step 1: Tests (RED)** :
  - `switchingDropsThePreviousProfilesDataAndLateAnswers` : overrides vidés, `homeGeneration` incrémenté, une réponse de bibliothèque partie avant le changement est ignorée ;
  - `theGateOpensThePickerOnceWhenNobodyIsPicked` ;
  - `personalSettingsFollowTheActiveProfile` ;
  - `turningMultiUserOffRestoresTheSharedSettingsAndEveryServer`.
- [ ] **Step 2: Implémenter.** Le lecteur ne peut pas être ouvert pendant un changement : le sélecteur est une surcouche qui le remplace.
- [ ] **Step 3: Vérifier**, registre : `ProfileGate` → `ported`.
- [ ] **Step 4: Commit** `feat(app): profiles drive settings, servers and the startup picker`.

### Task 8: Composants des profils

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Components/{ProfileAvatar,PinPad,AccountPills}.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Profiles/{ProfileTile,ProfileHelpers}.swift`
- Test: `Packages/FlickKit/Tests/FlickUITests/ProfileHelpersTests.swift`

**Interfaces — Produces:**
- `ProfileHelpers` (port de `lib/profiles.ts`) : `initials(_:)`, `visibleProfiles(_:)`, `anyPickable(_:)`, `needsPlexPin(_:)`, `pendingSignIns(_:)`, `accountTitle(_:)`, `pinError(_:) -> PinError?` (`.wrong` / `.locked(seconds)`), `enum PickStage { pin, plexPin, signIn, loading }`, `nextStage(_ card:, after:)`.
- `ProfileAvatar(card:size:)` : image serveur via `ImageLoader` (clé `avatarKey`), sinon initiales sur le dégradé radial d'`avatarGradient`.
- `PinPad(title:onSubmit: (String) async -> PinResult)` : 4 cases, pavé 0-9, effacer, chiffres du clavier physique, secousse sur erreur, compte à rebours du verrou. Utilisable à la télécommande tvOS (focus).
- `AccountPills(accounts:)`.
- `ProfileTile(card:selected:)`.

- [ ] **Step 1: Porter les 9 tests de `profiles.test.ts`.**
- [ ] **Step 2: RED, puis implémenter** les helpers et les vues, à l'identique des composants `components/tv` (tailles, couleurs, ressorts).
- [ ] **Step 3: Vérifier.** Tests, `build-all` ×3, captures `PinPad` et `ProfileTile` en démo (iPhone, tvOS, macOS). Registre : `PinPad`, `ProfileAvatar`, `AccountPills`, `ProfileTile`, `lib/profiles`, `profiles.test.ts (9 tests)` → `ported`.
- [ ] **Step 4: Commit** `feat(ui): profile avatar, PIN pad, account pills and tiles`.

### Task 9: « Who's watching? » (ProfilePicker)

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Profiles/{ProfilePicker,AccountSignIn,OtherUserDialog}.swift`, une démo (`ProfilesDemo.swift`, comme `HomeDemo`)
- Modify: `RootView.swift` (surcouche plein écran)
- Test: `Packages/FlickKit/Tests/FlickUITests/ProfilePickerModelTests.swift`

Port de `ProfilePicker.tsx`, `AccountSignIn.tsx` et `OtherUserDialog.tsx` :
- la marque Flick respire pendant le chargement des profils en cache, monte, puis les personnes arrivent en cascade (700 ms) ;
- au choix, l'avatar vole au centre (`matchedGeometryEffect`) s'il faut taper quelque chose, dans l'ordre `nextStage` : PIN Flick, PIN Plex, connexions ;
- un anneau tourne pendant le chargement, puis l'écran atterrit sur Home et l'avatar vole vers la barre latérale ou la barre d'onglets ;
- « Other User » : se connecter à un autre utilisateur d'un serveur existant ;
- bouton d'ajout de profil (modes A / C) vers l'éditeur (tâche 10).

- [ ] **Step 1: Tests (RED)** sur le modèle de vue, sans rendu : `theStagesFollowPinThenPlexPinThenSignIn`, `aWrongPinStaysOnThePadAndALockShowsTheCountdown`, `nothingMovesWhileTheProfileListReloads` (les tuiles sont figées pendant le changement).
- [ ] **Step 2: Implémenter**, puis captures du sélecteur sur les 4 plateformes (démo avec 3 profils, dont un verrouillé).
- [ ] **Step 3: Vérifier**, registre : `/profiles (ProfilePicker)`, `ProfilePicker`, `AccountSignIn`, `OtherUserDialog` → `ported`.
- [ ] **Step 4: Commit** `feat(ui): who's watching picker`.

### Task 10: Éditeur, section Profiles des réglages, changement rapide

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Profiles/{ProfileEditor,ProfileSwitcher}.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Settings/ProfilesRows.swift`
- Modify: `SettingsSections.swift` (section Profiles à la place du desktop), barre latérale (en-tête), `PhoneTabBar.swift` et barre tvOS provisoire (avatar en fin de barre, D4)
- Test: `Packages/FlickKit/Tests/FlickUITests/ProfilesSettingsTests.swift`

Port de `ProfileEditor.tsx` :
- nom, couleur, avatar (serveur / initiales), connexions (modes A / C, PIN du propriétaire si besoin), masquer, PIN (définir / changer / retirer) ;
- détacher un compte, fusionner / séparer (mode B) ;
- supprimer (modes A / C ; propose de retirer les connexions orphelines).

Port de `ProfilesSettings.tsx`, lignes du registre :
- *Multiple users*, *Profiles come from* (A / B / C), *Ask at startup* ;
- liste des profils (hidden, you) ;
- *Add Profile*, *Show / Hide Hidden Profiles*, *Choose Who's Watching…* ;
- *PIN Required* (PinPad pour les changements sensibles).

Port de `ProfileSwitcher.tsx` : panneau en verre des autres personnes. Un PIN Flick se tape sur place ; tout autre chose à taper renvoie au sélecteur.

- [ ] **Step 1: Tests (RED)** : `profileSectionRowsFollowTheMode`, `aSensitiveChangeAsksForAPin`, `theSwitcherSendsPlexPinsAndSignInsToThePicker`, `deletingOffersToRemoveOrphanConnections`.
- [ ] **Step 2: Implémenter**, puis captures : réglages Profiles, éditeur, panneau de changement rapide (macOS, iPad, iPhone, tvOS).
- [ ] **Step 3: Vérifier**, registre : `ProfileEditor`, `ProfileSwitcher`, `ProfilesSettings` et ses 8 lignes Profiles › … → `ported` ou `adapted` (D4, avec la raison).
- [ ] **Step 4: Commit** `feat(ui): profile editor, profiles settings and quick switch`.

### Task 11: Favoris

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Favorites/{FavoritesView,FavoriteShelves}.swift`
- Modify: `Navigation.swift` (`Route.favorites`), `NavItems.swift` (entrée Favourites, D9)
- Test: `Packages/FlickKit/Tests/FlickUITests/FavoritesTests.swift`

- [ ] **Step 1: Porter les 2 tests de `favorites.test.ts`** pour `favoriteShelves(_:)` (ordre Movies, TV Shows, Episodes, Collections, Other ; pas d'étagère vide), puis `favouritesEntryShowsWithAConnectedServer`.
- [ ] **Step 2: Implémenter.**
  - Écran : `Catalog.favorites`, dont le `.task(id:)` inclut `homeGeneration`.
  - État vide « No favourites yet » avec le texte du desktop mot pour mot.
  - Avis « Some servers did not answer: … » ; fond ambiant du premier titre.
- [ ] **Step 3: Vérifier**, captures, registre : `favorites`, `/favorites`, `Favorites`, entrée Favourites, `lib/favorites`, `favorites.test.ts (2 tests)` → `ported`.
- [ ] **Step 4: Commit** `feat(ui): favourites screen`.

### Task 12: Client TMDB (FlickProviders)

**Files:**
- Create: `Packages/FlickKit/Sources/FlickProviders/TMDB/{TMDB,TMDBDTO}.swift`, fixtures sous `Tests/FlickProvidersTests/Fixtures/tmdb/`
- Modify: `Packages/FlickKit/Sources/FlickNet/Redact.swift` (masquer `api_key=` s'il ne l'est pas)
- Test: `Packages/FlickKit/Tests/FlickProvidersTests/TMDBTests.swift`

**Interfaces — Produces** (port de `providers/tmdb/src/lib.rs`) :
- `struct TMDB` :
  - `init(http: HTTPClient, key: String, base: URL = …) throws(FlickError)` : clé v3 (32 hex) en `api_key`, jeton v4 en `Authorization: Bearer`, sinon `srvTMDBKey` ;
  - `check()`, `person(id:language:) -> TMDBPerson`, `castOf(_ kind: TitleKind, tmdbID:)`, `searchPerson(_:)`, `identify(name:from:known:) -> Int?` ;
  - `static pickByName(_:name:)`, `static imageURL(_:)`.
- `enum TitleKind { movie, tv }`.
- `PersonRef`, `TMDBPerson`.
- `func mergeDetails(name:server: PersonInfo?, tmdb: TMDBPerson?, used: TMDBUse) -> PersonDetails`.

Constantes du desktop : `API`, `IMAGES`, tailles `w185` / `h632` / `w342`, langue de repli `en-US`, rôles `self` / `himself` / `herself` / `themselves` écartés.

- [ ] **Step 1: Porter les 14 tests de `tmdb/tests/tmdb.rs`.** Corps `wiremock` copiés en fixtures, `StubURLProtocol`.
- [ ] **Step 2: RED, puis implémenter.**
- [ ] **Step 3: Vérifier**, registre : `crates/providers/tmdb/tests/tmdb.rs (14 tests)` → `ported`.
- [ ] **Step 4: Commit** `feat(providers): TMDB client`.

### Task 13: Service des personnes (FlickCatalog)

**Files:**
- Create: `Packages/FlickKit/Sources/FlickCatalog/PeopleService.swift`
- Modify: `Packages/FlickKit/Sources/FlickCore/Provider.swift` (`func person(_ id: ItemRef) async throws -> PersonInfo` dans `MediaProvider`, défaut « unsupported »), `PlexProvider.swift` (port du `person` Plex du desktop s'il existe, sinon le défaut), `Catalog.swift` (`person(_:)`), `ImageLoader` (images TMDB : `tmdbCacheKey`, et palette pour `tmdbPalette`)
- Test: `Packages/FlickKit/Tests/FlickCatalogTests/PeopleServiceTests.swift`

**Interfaces — Produces** (port de `commands/people.rs`, `@MainActor final class PeopleService`) :
- `var tmdbConnected: Bool`, `func setKey(_:) async throws(FlickError)` (vérifiée par `check()` avant d'aller au Trousseau, D8), `func removeKey() throws(FlickError)`.
- `func personServer(_ person: ItemRef, name:) async -> PersonDetails`.
- `func personDetails(_ person:, name:, from: ItemRef?, language:) async -> PersonDetails` : cache 7 jours, personne inconnue 1 jour, clé de correspondance par titre d'origine (`cast_source`, `match_key`).
- `func personItems(_ person:, name:) async -> Aggregated<[MediaItem]>`.
- `func tmdbPalette(path:) async throws -> Palette`.

- [ ] **Step 1: Porter les 4 tests de `people.rs`** (`anEpisodeIsToldApartByItsSeriesCast`, `someoneTMDBDoesNotKnowIsNotSearchedAgainAndAgain`, `anOldAnswerIsServedWhenTMDBDoesNotAnswer`, `aMatchIsRememberedPerTitleItWasFoundFrom`), puis `aKeyIsCheckedBeforeItIsStored`.
- [ ] **Step 2: RED, puis implémenter.**
- [ ] **Step 3: Vérifier**, registre : `tmdb_status`, `tmdb_set_key`, `tmdb_remove_key`, `person_details`, `person_server`, `person_items`, `tmdb_palette`, `app/src/commands/people.rs (4 tests)` → `ported`.
- [ ] **Step 4: Commit** `feat(catalog): person details with TMDB`.

### Task 14: Page personne

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Person/{PersonView,PersonModel,KnownForCard,PersonText}.swift`, `Packages/FlickKit/Sources/FlickUI/Components/TMDBLogo.swift`
- Modify: `Navigation.swift` (`Route.person`), `CastRow.swift` (chaque personne ouvre sa page, `from` = la fiche)
- Test: `Packages/FlickKit/Tests/FlickUITests/PersonTests.swift`

**Interfaces — Produces:** `PersonText` (port de `lib/person.ts`) : `age(birth:until:)`, `lifeLine(_:today:)`, `alsoKnownFor(_:onServers:limit: 20)`, `personShelves(_:)`, `uiLanguage(_:system:)`.

- [ ] **Step 1: Porter les 8 tests de `person.test.ts`.** `personPath` devient `Route.person` : un test vérifie que la route garde `name` et `from`.
- [ ] **Step 2: RED, puis implémenter** la page :
  - données du serveur tout de suite, puis complétées par TMDB ;
  - photo, ligne de vie, biographie dépliable ;
  - étagères Movies / TV Shows sur les serveurs, puis « Also known for » ;
  - attribution TMDB (`TMDBLogo`) quand TMDB est utilisé ;
  - fond ambiant depuis `tmdbPalette`.
- [ ] **Step 3: Vérifier**, captures, registre : `/person/:ref`, `PersonPage`, `KnownForCard`, `TmdbLogo`, `lib/person`, `person.test.ts (8 tests)` → `ported`.
- [ ] **Step 4: Commit** `feat(ui): person pages`.

### Task 15: Section Metadata (TMDB)

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Settings/MetadataRows.swift`
- Modify: `SettingsSections.swift`
- Test: `Packages/FlickKit/Tests/FlickUITests/SettingsTests.swift`

Port de `TmdbSettings.tsx` : état *Connected*, champ *API key or read access token*, vérification avant enregistrement, retrait, attribution TMDB, libellés et erreurs du desktop mot pour mot.

- [ ] **Step 1: Test (RED)** `metadataSectionChecksTheKeyBeforeSavingIt`.
- [ ] **Step 2: Implémenter**, puis captures.
- [ ] **Step 3: Vérifier**, registre : `TmdbSettings`, `Metadata › TMDB …` → `ported`.
- [ ] **Step 4: Commit** `feat(ui): metadata settings (TMDB key)`.

### Task 16: Clôture du chantier 3

**Files:** `docs/parity.md`, `docs/HANDOFF.md`

- [ ] **Step 1: Registre.** `awk -F'|' '$4 ~ /^ *3 *$/ && $5 ~ /todo/' docs/parity.md` doit être vide. Chaque ligne `ported` / `adapted` pointe vers des chemins qui existent.
- [ ] **Step 2: Passe complète.** `FLICK_MPV_TESTS=1 scripts/test.sh --scratch-path "$SCRATCH/swiftpm" --skip LiveTests` (0 échec, 0 avertissement), `build-all` ×3, contrôle des licences. Tests live Jellyfin : une seule passe (`--skip` absent) si `.env.local` est présent, sans écriture.
- [ ] **Step 3: Captures finales** sur 4 plateformes : sélecteur, éditeur, réglages Profiles, Favoris, page personne. Elles vont dans `.superpowers/screenshots/chantier-3/`.
- [ ] **Step 4: HANDOFF.**
  - État du chantier 3.
  - Liste de vérifications de l'auteur :
    - deux comptes Jellyfin, dont un sans mot de passe ;
    - Plex Home avec un membre protégé ;
    - PIN Flick et verrouillage ;
    - fusion, clé TMDB réelle, page personne ;
    - changement de profil sur tvOS à la télécommande.
  - Décisions prises.
- [ ] **Step 5: Commit** `docs: parity ledger and handoff after chantier 3`.
