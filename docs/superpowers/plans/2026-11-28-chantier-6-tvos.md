# Chantier 6 — Design tvOS dédié : plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** l'Apple TV reçoit sa propre présentation (focus natif, Home plein écran, fiche à fond fixe, lecteur à la Siri Remote, Réglages à listes, clavier de recherche intégré, Top Shelf) sans toucher à la logique partagée ni à l'identité Flick.

**Architecture:**
- Vues tvOS dans des fichiers `*TV.swift` sous `#if os(tvOS)`, à côté de la vue partagée ; la vue partagée choisit (`#if os(tvOS) XTV(model:) #else … #endif`) au point d'entrée existant. Modèles et services inchangés, sauf les ajouts nommés ci-dessous.
- Logique pure (balayage, liste de choix, instantané Top Shelf, liens `flick://`) dans des types sans SwiftUI, testés par `swift test` sur macOS.
- Top Shelf : nouveau module `FlickShelf` (Foundation seulement, partagé app ↔ extension), cible d'extension `FlickTopShelf` créée dans Xcode, App Group `group.com.seoloon.flick`.

**Tech Stack:** Swift 6, SwiftUI tvOS 26 (`hoverEffect(.highlight)`, `searchable`, `focusSection`), GameController (`GCMicroGamepad`, valeurs absolues du pavé), TVServices (`TVTopShelfContentProvider`, `TVTopShelfSectionedContent`), Swift Testing, XCUITest (`FlickTVUITests`).

**Spec:** `docs/superpowers/specs/2026-11-28-chantier-6-tvos.md`. Lire aussi `docs/HANDOFF.md` §0.0 et §4 (règles tvOS : `tvFocusRow`, `tvFocusSection`, `resetFocus`, `readableLine`, marges TV de `Metrics.frame(scale:)`), et `docs/MAC-CHECKLIST.md` partie A (le passage PC doit être compilé et vérifié **avant** ce chantier).

## Global Constraints

- **Exécuté sur le Mac** (simulateur visible) ; branche `chantier-6-tvos` depuis `main`. Simulateurs réservés seulement (« Flick UITest TV », R-C3-6). Cache unique `$SCRATCH/{dd,spm,swiftpm}` ; `df -h /` avant les grosses compilations.
- tvOS 26 ; aucune nouvelle dépendance ; licence MPL-2.0 ; aucun nouveau réglage.
- Seule la présentation tvOS change : iOS, iPadOS, macOS **identiques** (chaque fichier `*TV.swift` est entièrement sous `#if os(tvOS)` ; toute modification d'un fichier partagé est sous `#if os(tvOS)`).
- Textes : `L("…")` pour tout texte d'interface, anglais ; `noBareLiteralReachesSwiftUI` reste vert. Données des serveurs sans `L`.
- Mesures : `.ui` pour toute longueur fixe, `metrics` pour gouttière / haut de page / cartes (valeurs TV : `gutter` 60, `pageTop` 140, affiche 200, vignette 364, écart 32) ; texte jamais sous `Font.legible` (14 de base).
- Balayage : pleine largeur du pavé = **300 000 ms** ; résultat borné à `0…durationMs`. Liste de choix : au-delà de **3** options. Continue Watching : vignette **1,25 × `thumbWidth`**.
- Top Shelf : au plus **10** éléments par section, images JPEG **qualité 0,8**, largeur **1 280 px** (16:9) ; aucun jeton, aucune adresse de serveur dans l'instantané ; instantané vide si profil à PIN, aucun serveur ou hors ligne.
- Chaque tâche finit par une **capture** du simulateur montrée à l'auteur avant le commit (dossier `.superpowers/screenshots/chantier-6/`, hors git).
- Commits en anglais, signés, `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Le focus perdu** : chaque nouvel écran (fiche TV, panneau d'infos, liste de choix, recherche) se traverse à la télécommande seule, aller et retour, sans case inatteignable ni focus resté sur un élément caché. Tests : `RemoteNavigationTests` (tâches 3, 4, 5, 6).
2. **Un balayage qui sort de la vidéo** : un balayage au-delà du début ou de la fin s'arrête à 0 ou à la durée ; Retour annule sans saut ; un titre sans durée connue ignore le balayage. Test : tâche 4, `ScrubTests`.
3. **Un écran d'accueil indiscret** : un profil à PIN, un changement de profil, la suppression du dernier serveur ou le mode hors ligne vident l'instantané Top Shelf ; jamais de jeton ni d'adresse dedans. Test : tâche 7, `snapshotIsEmptyForAProtectedProfile`, `snapshotHoldsNoSecret`.
4. **Un lien `flick://` hostile ou périmé** : un lien mal formé, d'un serveur retiré ou d'un titre disparu ne plante pas et n'ouvre rien d'autre que Home avec un message. Test : tâche 7, `ShelfLinkTests`.
5. **Le focus natif qui ne marche pas** : si `.hoverEffect(.highlight)` est sans effet sur `ArtworkImage`, le repli garde un focus visible (jamais une carte sans état focalisé). Test : tâche 1, capture + `RemoteNavigationTests.testFocusedCardIsVisiblyLifted` (le cadre de la carte focalisée est plus grand que celui d'une voisine).

---

### Task 1: Focus natif des cartes

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Components/CardFocusTV.swift`
- Modify: `Components/MediaCard.swift` (`CardStyle` / `CardFace` : branche tvOS), `Features/Detail/CastRow.swift` (`FaceStyle`), `Features/Person/KnownForCard.swift`, `Features/Library/LibrariesView.swift` (tuiles), `Features/Search/GenreTile.swift`, `Features/Profiles/ProfileTile.swift`
- Test: `FlickTVUITests/RemoteNavigationTests.swift`

**Interfaces:**
- Produces: `extension View { func tvCardFocus(focused: Bool, shape: some Shape) -> some View }` (tvOS : `.hoverEffect(.highlight)` sur l'image ; ailleurs : identité) et `struct TVCardLabel: ViewModifier` (titre sous la carte : décalage `8.ui` vers le bas et blanc plein au focus).

- [ ] **Step 1: vérification** : dans un `#Preview` tvOS ou `-FlickDemo`, appliquer `.hoverEffect(.highlight)` à l'image d'une `MediaCard` dans un `Button` en `.buttonStyle(.borderless)` ; capturer. Si l'image se soulève avec parallaxe : voie native. Sinon : repli (garder `CardFace` actuel, ombre 0,7 / rayon 22, échelle 1,1) et le noter au journal ; les étapes suivantes s'appliquent avec le repli.
- [ ] **Step 2: test** `testFocusedCardIsVisiblyLifted` : `-FlickDemo`, descendre sur la première rangée ; le `frame` de l'élément focalisé (`app.buttons` sous focus) est plus large d'au moins 5 % que celui de la carte voisine.
- [ ] **Step 3:** brancher `tvCardFocus` dans les six vues listées (sous `#if os(tvOS)` ; macOS / iOS gardent `CardFace` et `FaceStyle`) ; supprimer sur tvOS l'échelle dessinée et `Sheen` (le reflet est celui du système).
- [ ] **Step 4:** `xcodebuild test` (`FlickTVUITests`) vert ; captures Home, fiche (distribution), grille, profils.
- [ ] **Step 5:** Commit `feat(tvos): native card focus — lift, parallax and sheen from the system`.

### Task 2: Home plein écran

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Home/HomeTV.swift`
- Modify: `Features/Home/HomeView.swift` (`content` : `HomeTV` sous tvOS), `Features/Home/Featured.swift` (hauteur paramétrable)
- Test: `Packages/FlickKit/Tests/FlickUITests/HomeTVLayoutTests.swift`

**Interfaces:**
- Consumes: `HomeModel` (inchangé), `Featured`, `Shelf`.
- Produces: `enum HomeTVLayout { static func heroHeight(screen: CGFloat, peek: CGFloat) -> CGFloat ; static func resumeThumbWidth(_ metrics: Metrics) -> CGFloat }` (pur, compilé partout pour les tests) ; `Featured(items:height:)` (`height: CGFloat?`, `nil` = calcul actuel).

- [ ] **Step 1: tests** : `heroFillsTheScreenButThePeek` : `heroHeight(screen: 1080, peek: 96) == 984` ; `resumeCardsAreAQuarterLarger` : `resumeThumbWidth(.frame(scale: 1)) == Metrics.frame.thumbWidth * 1.25`.
- [ ] **Step 2:** `HomeTV` : `ScreenScroll` avec `Featured(items:height: heroHeight(screen:peek: 96.ui))`, puis les rangées ; la rangée Continue Watching (`HomeModel.isResume`) prend `resumeThumbWidth` (paramètre `thumbWidth:` ajouté à `Shelf`, défaut `nil` = `metrics.thumbWidth`).
- [ ] **Step 3:** `swift test --filter HomeTVLayoutTests` vert ; capture Home au repos (seul le titre de la première rangée dépasse) et après un « bas ».
- [ ] **Step 4:** Commit `feat(tvos): Home opens on a full-screen hero, Continue Watching larger`.

### Task 3: Fiche d'un titre

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailTV.swift`, `Features/Detail/SeasonTabsTV.swift`
- Modify: `Features/Detail/DetailView.swift` (`page(_:)` : `DetailTV` sous tvOS ; `actions`, `watchButton`, `PlayButton`, `press` restent partagés et deviennent `internal` si besoin), `FlickTVUITests/RemoteNavigationTests.swift`

**Interfaces:**
- Consumes: `DetailModel` (`item`, `seasons`, `currentSeason`, `selectedSeason`, `episodes(season:)`, `similar`), `DetailView.playButtons(item:resume:)`, `DetailView.press(_:router:)`, `CastRow`, `Shelf`, `Facts` (via `MediaInfo`), `FlickDialog`, `readableLine()`.
- Produces: `struct DetailTV: View { var model: DetailModel }` ; `struct SeasonTabsTV: View { var seasons: [Choice<ItemRef>]; @Binding var selection: ItemRef }` ; `@State var focusedEpisode: MediaItem?` dans `DetailTV` (résumé affiché sous la rangée).

- [ ] **Step 1: tests d'interface** : `testDetailActionsAndOverview` (`-FlickDemo -FlickDemoDetail`) : la rangée d'actions contient Play/Resume puis les boutons ronds « Mark as watched » et « Favourite » ; « bas » atteint le résumé ; Select ouvre le dialogue du texte entier ; Retour le ferme et rend le focus au résumé. `testSeriesSeasonTabs` (`-FlickDemoSeries`) : « haut » depuis un épisode atteint les onglets de saison ; changer d'onglet charge ses épisodes ; le focus revient sur la rangée.
- [ ] **Step 2:** `DetailTV` : `HeroBackdrop` en `.background` **hors** du `ScreenScroll` (fixe, `ignoresSafeArea()`), dégradé noir 0 → 0,85 qui suit le défilement (`onScrollGeometryChange`), bloc du titre en bas à gauche (marge `metrics.gutter`), actions : pilule principale puis `FlickButton(icon:size: .iconLarge)` pour Vu, Favori, Watch Together ; résumé `ClampedText(lines: 3)` + `readableLine()` + activation → `FlickDialog(title: item.title)` avec le texte entier défilable (`readableLine` par paragraphe).
- [ ] **Step 3:** `SeasonTabsTV` : onglets texte (pas de verre), actif souligné d'un trait blanc `3.ui`, focus = fond blanc ; `tvFocusSection()` pleine largeur. Épisodes : `Shelf(shape: .thumb)` ; sous l'image « S\(s) · E\(e) » (`Format.episodeLabel`), titre, durée ; le résumé de `focusedEpisode` sous la rangée (2 lignes).
- [ ] **Step 4:** tests d'interface verts ; captures film et série.
- [ ] **Step 5:** Commit `feat(tvos): a title's page on a fixed backdrop, season tabs, readable overview`.

### Task 4: Lecteur à la Siri Remote

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Player/Scrub.swift`, `Features/Player/PlayerInfoPanelTV.swift`, `Features/Player/RemoteTouchSurface.swift`
- Modify: `Features/Player/PlayerModel.swift` (état du balayage), `Features/Player/PlayerInput.swift` (`.move(.down)` sur la barre → panneau d'infos sous tvOS), `Features/Player/PlayerScreen.swift` (panneau en haut, sous tvOS à la place de `menu`), `Features/Player/PlayerBottomBar.swift` (bulle de temps du balayage), `Features/Watch/RoomPanel.swift` (panneau latéral droit pleine hauteur sous tvOS)
- Test: `Packages/FlickKit/Tests/FlickUITests/ScrubTests.swift`, `FlickTVUITests/RemoteNavigationTests.swift`

**Interfaces:**
- Produces:
  - `struct Scrub: Equatable, Sendable { var originMs: Int; var targetMs: Int; static let fullSwipeMs = 300_000; func moved(byFraction dx: Double, durationMs: Int?) -> Scrub }` (pur) ;
  - `PlayerModel.scrub: Scrub?`, `func beginScrub()`, `func moveScrub(dx: Double)`, `func commitScrub()` (→ `seek(to:)`), `func cancelScrub()` ;
  - `PlayerModel.infoPanelOpen: Bool` (tvOS ; Retour le ferme avant tout, comme `menuOpen`) ;
  - `final class RemoteTouchSurface` (tvOS) : observe `GCController.current?.microGamepad` avec `reportsAbsoluteDpadValues = true`, appelle `onSwipe(dx: Double)` (delta de `dpad.xAxis` entre deux lectures, ∈ −2…2 pour un aller pleine largeur) seulement quand le doigt est posé (`dpad` ≠ 0) ; arrêt au relâchement.

- [ ] **Step 1: tests** `ScrubTests` :

```swift
@Test func aFullSwipeIsFiveMinutes() {
    let s = Scrub(originMs: 600_000, targetMs: 600_000).moved(byFraction: 1, durationMs: 3_600_000)
    #expect(s.targetMs == 900_000)
}
@Test func scrubStopsAtTheEnds() {
    #expect(Scrub(originMs: 60_000, targetMs: 60_000).moved(byFraction: -1, durationMs: 3_600_000).targetMs == 0)
    #expect(Scrub(originMs: 3_590_000, targetMs: 3_590_000).moved(byFraction: 1, durationMs: 3_600_000).targetMs == 3_600_000)
}
@Test func noDurationNoScrub() {
    let s = Scrub(originMs: 0, targetMs: 0)
    #expect(s.moved(byFraction: 1, durationMs: nil) == s)
}
@MainActor @Test func backCancelsWithoutSeeking() { /* PlayerModel de démo : beginScrub, moveScrub(dx: 0.5), handle(.back) → scrub == nil et positionMs inchangé */ }
```

- [ ] **Step 2:** `Scrub` et l'état dans `PlayerModel` ; `handle(_:onTimeline:)` : avec un `scrub` en cours, `.activate` → `commitScrub()`, `.back` → `cancelScrub()` (avant toute autre règle).
- [ ] **Step 3:** `RemoteTouchSurface` démarré par `PlayerScreen` sous tvOS quand la barre a le focus et les contrôles sont visibles ; `PlayerBottomBar` montre la bulle « temps cible » au-dessus de la tête quand `scrub != nil`.
- [ ] **Step 4:** `PlayerInfoPanelTV` : panneau de verre en haut, 40 % de la hauteur, onglets Info / Audio / Subtitles / Playback (`L(...)`) ; Info = titre, épisode, résumé, « Ends at » ; les trois autres réutilisent les pages de `PlayerMenuPages` (pistes audio, sous-titres, vitesse / qualité / Playback Info). « bas » sur la barre (contrôles visibles) l'ouvre ; Retour ou « haut » depuis les onglets le ferme. Le menu en bas à droite n'existe plus sur tvOS.
- [ ] **Step 5: test d'interface** `testInfoPanelOpensFromTheTimeline` (`-FlickDemoPlayer`, en pause) : « bas » ouvre le panneau, les quatre onglets sont atteints, Retour rend le focus à la barre. Salon : `RoomPanel` en panneau latéral droit sous tvOS (largeur `480.ui`, pleine hauteur).
- [ ] **Step 6:** tests verts ; captures : contrôles, balayage (bulle), panneau d'infos, salon.
- [ ] **Step 7:** Commit `feat(tvos): swipe to scrub, info panel from the top, side room panel`.

### Task 5: Réglages à listes

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Components/OptionListTV.swift`
- Modify: `Components/SettingsList.swift` (`SelectRow`, `SliderRow`, `RowShell` : branches tvOS), `Features/Settings/SettingsView.swift` (symbole de la section en tête de colonne, tvOS), `Features/Settings/SettingsSections.swift` (`var symbol: String` par section)
- Test: `Packages/FlickKit/Tests/FlickUITests/OptionListTests.swift`, `FlickTVUITests/RemoteNavigationTests.swift`

**Interfaces:**
- Produces: `enum OptionList { static let inlineLimit = 3; static func opensList(optionCount: Int) -> Bool }` ; `struct OptionListTV<T: Hashable>: View { var title: String; var options: [Choice<T>]; @Binding var selection: T; var close: () -> Void }` (présenté par `FlickDialog`) ; `SettingsSection.symbol` (SF Symbols : general `gearshape`, appearance `paintbrush`, playback `play.rectangle`, audio `speaker.wave.2`, video `sparkles.tv`, subtitles `captions.bubble`, servers `server.rack`, metadata `text.magnifyingglass`, flickserver `person.2.wave.2`, profiles `person.crop.circle`, network `network`, controls `gamecontroller`, privacy `hand.raised`, advanced `wrench.and.screwdriver`).

- [ ] **Step 1: tests** : `threeOptionsCycleInPlace` (`!opensList(optionCount: 3)`), `fourOptionsOpenAList` (`opensList(optionCount: 4)`), `everySectionHasASymbol` (`SettingsSection.allCases.allSatisfy { !$0.symbol.isEmpty }`).
- [ ] **Step 2:** `SelectRow` sous tvOS : si `opensList`, Select présente `OptionListTV` (lignes pleine largeur, coche sur l'option courante, focus initial sur elle, choix = enregistre et ferme) ; sinon cycle actuel. `SliderRow` sous tvOS : « ‹ valeur › » visible au focus (chevrons `.ui`).
- [ ] **Step 3: test d'interface** `testLongSelectOpensAList` : Settings › Subtitles › une ligne à plus de 3 choix (taille, police…) → Select ouvre la liste, focus sur l'option cochée, choisir une autre la coche et ferme, la ligne affiche la nouvelle valeur.
- [ ] **Step 4:** captures Settings (colonne avec symbole, liste de choix) ; Commit `feat(tvos): settings lists — a choice list past three options, section symbols`.

### Task 6: Recherche au clavier intégré

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Search/SearchTV.swift`
- Modify: `Features/Search/SearchView.swift` (`SearchTV` sous tvOS), `FlickTVUITests/RemoteNavigationTests.swift`

**Interfaces:**
- Consumes: `SearchModel` (`term`, résultats, genres ; attente 280 ms et 2 lettres minimum inchangées).

- [ ] **Step 1: vérification** : `NavigationStack { results }.searchable(text: $model.term)` sous tvOS ; capture. Le clavier en grille doit apparaître en haut, résultats dessous. Sinon : abandon de la tâche, champ actuel gardé, note au journal et au registre.
- [ ] **Step 2:** `SearchTV` : la grille de résultats (cartes de la tâche 1) sous le clavier ; sans saisie, les genres (`GenreTile`) ; le `NavigationStack` n'a aucune destination (le `Router` garde la navigation : une carte appelle `router.go(.item…)`).
- [ ] **Step 3: test d'interface** `testSearchTypesAndReachesResults` (`-FlickDemo -FlickDemoSearchResults`) : taper deux lettres au clavier, « bas » atteint un résultat, Select ouvre sa fiche, Retour revient à la recherche avec le texte gardé.
- [ ] **Step 4:** capture ; Commit `feat(tvos): search with the system's inline keyboard`.

### Task 7: Top Shelf

**Files:**
- Create: `Packages/FlickKit/Sources/FlickShelf/{ShelfSnapshot,ShelfLink,ShelfStore}.swift`, `Packages/FlickKit/Tests/FlickShelfTests/{ShelfSnapshotTests,ShelfLinkTests}.swift`, `FlickTopShelf/{ContentProvider.swift,Info.plist,FlickTopShelf.entitlements}` (cible d'extension créée **dans Xcode** : File › New › Target › TV Top Shelf Extension, nom `FlickTopShelf`, bundle `com.seoloon.flick.TopShelf`), `Packages/FlickKit/Sources/FlickUI/Shell/TopShelfWriter.swift`
- Modify: `Packages/FlickKit/Package.swift` (bibliothèque et cible `FlickShelf`, dépendance de `FlickUI`), `FlickSwift/Info.plist` (schéma `flick` à côté de `flickserver`), `FlickSwift/Flick.entitlements` (App Group, tvOS), `Shell/RootView.swift` (`onOpenURL` : `flick://`), `Shell/AppModel.swift` (écrit l'instantané après Home, le vide au changement de profil / retrait du dernier serveur / hors ligne), `scripts/ExportOptions-tvos.plist` (profil de l'extension)

**Interfaces:**
- Produces (module `FlickShelf`, Foundation seul) :
  - `struct ShelfSnapshot: Codable, Equatable, Sendable { var sections: [Section]; struct Section: Codable, Equatable, Sendable { var title: String; var items: [Item] }; struct Item: Codable, Equatable, Sendable { var id: String; var title: String; var subtitle: String?; var image: String /* nom de fichier */; var progress: Double?; var open: URL; var play: URL }; static let empty }` ;
  - `enum ShelfLink: Equatable { case item(server: UUID, key: String), play(server: UUID, key: String); init?(url: URL); var url: URL }` (`flick://item?server=…&key=…`, `flick://play?…`) ;
  - `struct ShelfStore { init(container: URL); func write(_ s: ShelfSnapshot, images: [String: Data]) throws; func read() -> ShelfSnapshot }` (écriture atomique, efface les images orphelines) ; `static let appGroup = "group.com.seoloon.flick"`.
- Consumes (app) : `HomeModel.rows`, `HomeModel.isResume`, `ImageCache`, `ProfileService` (profil actif, PIN), `Router.go(.item…)`, `Router.play(_:)`, `DetailView.playButtons` (reprise selon *Resume*).

- [ ] **Step 1: tests** : `ShelfLinkTests` : aller-retour `ShelfLink(url: link.url) == link` pour `item` et `play` ; `rejectsOtherSchemes` (`https://…` → nil), `rejectsAMissingKey`, `rejectsABadServerID` ; une clé avec `/`, `?` ou `&` survit à l'aller-retour (encodage des paramètres). `ShelfSnapshotTests` : `keepsAtMostTenItemsPerSection` (le constructeur `ShelfSnapshot.make(sections:)` tronque à 10), `snapshotHoldsNoSecret` (le JSON encodé ne contient ni `token`, ni `X-Plex-Token`, ni `api_key`, ni `http`), `storeRemovesOrphanImages`, `readingAMissingFileGivesEmpty`.
- [ ] **Step 2:** module `FlickShelf` + tests (`swift test --filter FlickShelfTests` vert).
- [ ] **Step 3:** `TopShelfWriter` (`@MainActor`) : `func update(rows: [HomeRow], profileProtected: Bool, online: Bool) async` — sections Continue Watching puis Next Up (titres `L(...)`), images 16:9 depuis l'`ImageCache` (`.large`), redimensionnées à 1 280 px, JPEG 0,8 ; `profileProtected || !online || rows.isEmpty` → `ShelfSnapshot.empty`. Test `snapshotIsEmptyForAProtectedProfile` (`FlickUITests`, `ShelfStore` sur un dossier temporaire). Appelé par `AppModel` après chaque `HomeModel.load` réussi et vidé par `resetForProfile()`, le retrait du dernier serveur, `OfflineWatcher` hors ligne. Sous `#if os(tvOS)` pour l'écriture réelle (le type compile partout pour les tests).
- [ ] **Step 4:** liens : `RootView.onOpenURL` : `ShelfLink(url:)` → `router.go(.item(ItemRef(server:key:), section: "home"))` ou `router.play(PlayIntent(…))` avec la position de reprise (`DetailView.playButtons(...).first`) ; serveur absent ou titre introuvable → Home + `app.show(L("This title is no longer available."))`. `flickserver://` inchangé.
- [ ] **Step 5:** cible d'extension dans Xcode ; `ContentProvider.loadTopShelfContent()` lit `ShelfStore(container: FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ShelfStore.appGroup)!)` ; `TVTopShelfSectionedContent`, éléments `TVTopShelfSectionedItem` (`imageShape = .hdtv`, `setImageURL(_:for: .screenScale1x)` et `2x`, `playbackProgress`, `displayAction` = `open`, `playAction` = `play`). Lien `FlickShelf` seulement (jamais `FlickUI`).
- [ ] **Step 6: compte** : **demander l'accord de l'auteur**, puis à l'ami : identifiant `com.seoloon.flick.TopShelf`, App Group `group.com.seoloon.flick` sur l'app et l'extension, profils App Store tvOS régénérés. Tant que ce n'est pas fait : l'extension est exclue de l'archive Release (case « Embed » désactivée dans la configuration Release seulement), et le journal le dit.
- [ ] **Step 7:** au simulateur (Debug, App Group non signé : vérifier la lecture ; sinon tester le `ContentProvider` sur un conteneur temporaire), capture du Top Shelf ; Commit `feat(tvos): Top Shelf — Continue Watching and Next Up, flick:// links`.

### Task 8: Le reste des écrans et les tests manquants

**Files:**
- Modify: `FlickTVUITests/RemoteNavigationTests.swift`, au besoin `Features/{Admin,Debug,Settings}` (focus seulement)

- [ ] **Step 1: tests d'interface** : `testAdminReachesEveryControl` (`-FlickDemoAdmin` s'il existe, sinon le créer dans `AdminView` en DEBUG avec un `AdminProvider` factice), `testDiagnosticsScrollsLineByLine`, `testFlickServerConnectionIsReachable` (`-FlickDemoSettings flickserver` : champ du lien, Connect, Test Connection, onglet Watch Together).
- [ ] **Step 2:** corriger les focus qui échouent (règles HANDOFF §4) ; captures Bibliothèques, Favoris, Personne, Watch Together, Profils.
- [ ] **Step 3:** Commit `test(tvos): every screen is reached with the remote alone`.

### Task 9: Registre, passation, build

- [ ] **Step 1:** `docs/parity.md` : chaque ligne touchée → `adapted (tvOS design, C6)` avec la raison ; nouvelles lignes « Apple » : Top Shelf, liens `flick://`, balayage, panneau d'infos.
- [ ] **Step 2:** `FLICK_MPV_TESTS=1 swift test` ; `scripts/build-all.sh` Debug et Release sans avertissement nouveau ; `FlickTVUITests` verts.
- [ ] **Step 3:** `docs/HANDOFF.md` (§0, §3 « Ce que le chantier 6 ajoute », §4 règles nouvelles) ; journal `docs/superpowers/journals/chantier-6-tvos-progress.md`.
- [ ] **Step 4:** montrer toutes les captures à l'auteur ; avec son accord, fusion dans `main`. Commit `docs: chantier 6 — parity, handoff, journal`.
