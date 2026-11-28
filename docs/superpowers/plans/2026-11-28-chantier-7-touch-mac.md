# Chantier 7 — iPhone et iPad au doigt, conventions macOS : plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** iPhone et iPad deviennent justes au toucher (cibles de 44 pt, choix natifs, feuilles, retour interactif, tirer pour rafraîchir, fiche portrait, gestes du lecteur, haptique, aperçus) et le Mac reçoit ses conventions (⌘,, menus Go / View / Playback, bulles d'aide, À propos, Aide), sans refaire la structure ni toucher l'identité Flick.

**Architecture:**
- Les changements tactiles sont dans les composants partagés, sous `#if os(iOS)` (iPhone et iPad) ; macOS et tvOS ne bougent pas, sauf les menus (macOS **et** iPadOS, qui a une barre de menus en 26).
- Logique pure (seuil du retour interactif, cumul des sauts, fermeture d'une feuille, table des raccourcis) dans des types sans SwiftUI, testés par `swift test`.
- Menus : un `Commands` (`FlickCommands`) déclaré par l'app, qui agit sur la fenêtre active par des `FocusedValues` (`windowRouter`, `playerModel`, `textEditing`) publiées par `RootView`, `PlayerScreen` et `FlickTextField`.
- « Remplir l'écran » : nouvelle commande `PlayerCommand.setFill(Bool)` : mpv `panscan` 1,0 / 0, AVPlayer `videoGravity` `.resizeAspectFill` / `.resizeAspect`.

**Tech Stack:** Swift 6, SwiftUI iOS / iPadOS / macOS 26 (`Menu`, `Picker(.menu)`, `refreshable`, `sensoryFeedback`, `contextMenu(menuItems:preview:)`, `hoverEffect(.lift)`, `scrollDismissesKeyboard`, `Commands`, `FocusedValues`, `help`), AppKit (`orderFrontStandardAboutPanel`), MPVKit (`panscan`), AVFoundation (`AVPlayerLayer.videoGravity`), Swift Testing.

**Spec:** `docs/superpowers/specs/2026-11-28-chantier-7-touch-mac.md`. Lire aussi `docs/HANDOFF.md` §4 et le plan du chantier 6 (mêmes règles d'exécution).

## Global Constraints

- **Exécuté sur le Mac** après le chantier 6 ; branche `chantier-7-touch-mac` depuis `main`. Simulateurs réservés (« Flick Capture iPhone », un clone d'iPad Pro 13″) ; cache unique `$SCRATCH/{dd,spm,swiftpm}`.
- iOS / iPadOS / macOS 26 ; aucune nouvelle dépendance ; aucun nouveau réglage ; tvOS inchangé (tests `FlickTVUITests` toujours verts).
- Cible tactile **44 pt** minimum. Retour interactif : départ à **20 pt** du bord gauche, validé au-delà de **35 %** de la largeur ou à plus de **800 pt/s** ; feuille fermée au-delà de **120 pt** ou **600 pt/s**. Sauts du double toucher : **10 s** (`PlaybackFlow.seekStepMs`) cumulés tant que les touchers arrivent à moins de **600 ms** l'un de l'autre ; tiers gauche / droit de l'écran.
- Raccourcis (macOS et iPadOS) mot pour mot : Home ⌘1, entrées suivantes ⌘2…⌘9 dans l'ordre de `app.navItems` (sans Settings ni Search), Search ⌘F, Back ⌘[, Settings ⌘,, Toggle Sidebar ⌃⌘S, Flick Frame ⇧⌘F, Skip Back ⌘←, Skip Forward ⌘→, Volume Up ⌘↑, Volume Down ⌘↓ (pas de 10), Next Episode ⇧⌘→, Mini Player ⌥⌘P (macOS seulement).
- Textes : `L("…")`, anglais ; libellés des menus : « Go », « Playback », « Home », « Search », « Back », « Toggle Sidebar », « Play/Pause », « Skip Back 10 Seconds », « Skip Forward 10 Seconds », « Volume Up », « Volume Down », « Next Episode », « Mini Player », « Subtitles », « Off », « Diagnostics », « About Flick ».
- Chaque tâche finit par une capture montrée à l'auteur (`.superpowers/screenshots/chantier-7/`).
- Commits en anglais, signés, `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Un raccourci qui vole une saisie** : en tapant dans le chat d'un salon ou dans Search, ⌘← / ⌘→ / ⌘↑ / ⌘↓ déplacent le curseur et ne sautent pas dans la vidéo. Test : tâche 7, `playbackShortcutsAreOffWhileTyping`.
2. **Un retour interactif qui casse la pile** : un glissement abandonné laisse la même page, son défilement et son focus ; un glissement sur la page racine ne fait rien ; deux glissements rapides ne reculent que d'une page chacun. Test : tâche 3, `BackSwipeTests`.
3. **Une feuille qu'on ne doit pas fermer** : un dialogue non fermable (`dismissible == false`, p. ex. PIN obligatoire) ne se ferme jamais en glissant ; il revient en place. Test : tâche 2, `aLockedSheetNeverDismisses`.
4. **Des sauts cumulés qui débordent** : trois doubles touchers à droite à 5 s de la fin s'arrêtent à la fin ; à gauche au début, à 0 ; un toucher après 600 ms repart de 10 s. Test : tâche 5, `TapSeekTests`.
5. **Un rafraîchissement qui ment** : tirer pour rafraîchir une fiche relit le serveur (cache oublié), et une erreur garde l'ancienne fiche avec un message plutôt qu'une page vide. Test : tâche 4, `refreshForgetsTheCachedItem`, `aFailedRefreshKeepsThePage`.

---

### Task 1: Cibles de 44 pt et choix natifs

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Design/TouchTarget.swift`
- Modify: `Components/FlickButton.swift`, `Components/SettingsList.swift` (`SelectRow`, `SelectValue`, `RowShell`), `Components/Segmented.swift`, `Shell/Sidebar.swift` (`SidebarButton`), `Shell/PhoneTabBar.swift`
- Test: `Packages/FlickKit/Tests/FlickUITests/TouchTargetTests.swift`

**Interfaces:**
- Produces: `enum TouchTarget { static let minimum: CGFloat = 44; static func padding(for size: CGFloat) -> CGFloat }` (marge à ajouter de chaque côté pour atteindre 44 ; 0 si déjà ≥ 44) et `extension View { func touchTarget(_ drawn: CGSize) -> some View }` (iOS : `contentShape` agrandi par `padding(for:)` sans changer le dessin ; ailleurs : identité).

- [ ] **Step 1: tests** : `padding(for: 36) == 4`, `padding(for: 24) == 10`, `padding(for: 52) == 0`.
- [ ] **Step 2:** `touchTarget` sur `FlickButton` (`sm`, `iconSmall`), le chevron gauche de `SelectValue`, `Segment`, `SidebarButton`, les entrées de `PhoneTabBar`.
- [ ] **Step 3:** `SelectRow` sous iOS : la valeur devient un `Menu` (`Picker(selection:) { ForEach(options) }.pickerStyle(.menu)`, libellé = valeur courante + `chevron.up.chevron.down`) ; le toucher de la ligne ouvre ce menu ; flèches et cycle inchangés sur macOS / tvOS.
- [ ] **Step 4:** captures iPhone (Settings › Subtitles, menu ouvert) ; Commit `feat(touch): 44 pt targets and native pickers on iPhone and iPad`.

### Task 2: Dialogues en feuilles

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Components/SheetDrag.swift`
- Modify: `Components/FlickDialog.swift` (présentation iOS)
- Test: `Packages/FlickKit/Tests/FlickUITests/SheetDragTests.swift`

**Interfaces:**
- Produces: `enum SheetDrag { static func dismisses(translation: CGFloat, velocity: CGFloat, dismissible: Bool) -> Bool }` (vrai si `dismissible` et `translation > 120 || velocity > 600`) ; `enum DialogPlacement { case centered, bottomSheet }`, choisi par la taille horizontale (compacte → `bottomSheet`).

- [ ] **Step 1: tests** : `aLongDragDismisses` (`dismisses(translation: 130, velocity: 0, dismissible: true)`), `aFlickDismisses` (`translation: 30, velocity: 700`), `aShortSlowDragStays`, `aLockedSheetNeverDismisses` (`translation: 400, velocity: 2000, dismissible: false` → faux).
- [ ] **Step 2:** iPhone (`horizontalSizeClass == .compact`) : le dialogue s'ancre en bas, pleine largeur, coins hauts `radius3XL`, poignée 36 × 5 pt, suit le doigt vers le bas (`DragGesture`), se ferme selon `SheetDrag` sinon revient (`Motion.panel`) ; marge basse = zone de l'indicateur d'accueil. iPad : centré, même glissement. macOS / tvOS inchangés.
- [ ] **Step 3:** captures (ajout d'un serveur, confirmation de suppression, PIN non fermable) ; Commit `feat(touch): dialogs are sheets on iPhone, dismissed with a swipe`.

### Task 3: Retour interactif

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Shell/BackSwipe.swift`
- Modify: `Shell/Shell.swift` (`RouteStack` : décalage de la page du dessus et de la précédente pendant le geste ; suppression d'`EdgeSwipeBack` ; `DesktopShell` sur iPad aussi)
- Test: `Packages/FlickKit/Tests/FlickUITests/BackSwipeTests.swift`

**Interfaces:**
- Produces: `struct BackSwipe: Equatable { static let edge: CGFloat = 20; static func starts(at x: CGFloat, canGoBack: Bool) -> Bool; static func progress(translation: CGFloat, width: CGFloat) -> CGFloat /* 0…1 */; static func commits(translation: CGFloat, velocity: CGFloat, width: CGFloat) -> Bool }` (vrai si `progress > 0.35 || velocity > 800`).

- [ ] **Step 1: tests** `BackSwipeTests` : `startsOnlyNearTheLeftEdge` (`starts(at: 12, canGoBack: true)`, pas à 40), `neverStartsOnTheRoot` (`canGoBack: false` → faux), `commitsPastAThird` (`translation: 0.36 * 390, velocity: 0, width: 390`), `commitsOnAFlick` (`translation: 40, velocity: 900`), `aShortSlowSwipeStays` (`commits(translation: 60, velocity: 100, width: 390) == false`) ; `progressIsClamped` (`progress(translation: -50…)` = 0, au-delà de la largeur = 1).
- [ ] **Step 2:** `RouteStack` (iOS) : pendant le geste, la page du dessus glisse de `translation`, la précédente (déjà vivante dans la pile) passe d'opacité 0 à 1 avec un décalage de −30 % → 0 ; à la fin, `router.back()` si `commits`, sinon retour animé (`Motion.panel`) sans changer la pile. La page racine n'a pas de geste (`router.hasAppHistory`).
- [ ] **Step 3:** captures (milieu du geste) ; Commit `feat(touch): an interactive swipe back on iPhone and iPad`.

### Task 4: Tirer pour rafraîchir

**Files:**
- Modify: `Features/Home/HomeView.swift`, `Features/Library/LibraryGridView.swift` + `LibraryGridModel.swift`, `Features/Favorites/FavoritesView.swift`, `Features/Detail/DetailView.swift` + `DetailModel.swift`
- Test: `Packages/FlickKit/Tests/FlickUITests/RefreshTests.swift`

**Interfaces:**
- Consumes: `HomeModel.load()`, `Catalog.invalidateItem(_:)`.
- Produces: `DetailModel.refresh() async` (oublie la copie en cache par `catalog.invalidateItem(id)` puis `load()` ; en cas d'échec garde `item` et pose `notice`) ; `LibraryGridModel.refresh() async` (repart de la première page) ; `.refreshable` sur les quatre écrans sous iOS.

- [ ] **Step 1: tests** (`FakeProvider`) : `refreshForgetsTheCachedItem` (deux `load()` = un appel au fournisseur ; `refresh()` = un appel de plus) ; `aFailedRefreshKeepsThePage` (le fournisseur échoue au second appel : `item` inchangé, `notice != nil`) ; `gridRefreshStartsOver` (après `loadMore()`, `refresh()` ne garde que la première page).
- [ ] **Step 2:** `.refreshable { await model.refresh() }` (Home : `load()`), sous `#if os(iOS)`.
- [ ] **Step 3:** Commit `feat(touch): pull to refresh on Home, grids, Favourites and a title's page`.

### Task 5: Le lecteur au doigt

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Player/TapSeek.swift`, `Features/Player/SeekRipple.swift`
- Modify: `Sources/FlickPlayer/PlayerCommand.swift` (`setFill(Bool)`), les deux engins (`Sources/FlickPlayer/MPV/*` : `panscan` ; `Sources/FlickPlayer/Native/*` : `videoGravity`), `Features/Player/PlayerModel.swift` (`fill`, `toggleFill()`), `Features/Player/PlayerScreen.swift` (gestes sous iOS), `Features/Player/TransportButtons.swift` (44 pt)
- Test: `Packages/FlickKit/Tests/FlickUITests/TapSeekTests.swift`, `Packages/FlickKit/Tests/FlickPlayerTests/` (commande `setFill` des deux engins, avec les doubles existants)

**Interfaces:**
- Produces: `struct TapSeek: Equatable { static let window: Duration = .milliseconds(600); var side: Side; var totalMs: Int; enum Side { case back, forward }; static func zone(x: CGFloat, width: CGFloat) -> Side? /* tiers gauche / droit, nil au milieu */; func adding(tapAt: ContinuousClock.Instant, last: ContinuousClock.Instant?) -> TapSeek; func target(fromMs: Int, durationMs: Int?) -> Int }` ; `PlayerCommand.setFill(Bool)` ; `PlayerModel.fill: Bool`, `func toggleFill()`.

- [ ] **Step 1: tests** : `thirdsMapToSides` (`zone(x: 50, width: 900) == .back`, `zone(x: 450…) == nil`, `zone(x: 850…) == .forward`) ; `tapsWithin600msAddUp` (trois touchers à 200 ms → `totalMs == 30_000`) ; `aLateTapStartsOver` (le troisième à 700 ms → 10 000) ; `seekStopsAtTheEnds` (`target(fromMs: 3_595_000, durationMs: 3_600_000)` avec 30 000 → 3 600 000 ; recul depuis 4 000 → 0) ; `setFill` : l'engin mpv envoie `panscan` = 1,0 / 0,0, l'engin natif règle `videoGravity`.
- [ ] **Step 2:** gestes sous iOS sur la surface du lecteur : double toucher (`SpatialTapGesture(count: 2)`) → `TapSeek`, saut appliqué après la fenêtre de 600 ms (un seul `seek(by:)` du total), `SeekRipple` (onde blanche 20 %, « −30 s » / « +30 s ») ; simple toucher = afficher / cacher les contrôles (inchangé) ; pincer (`MagnifyGesture`, échelle > 1,1 ou < 0,9) → `toggleFill()`. `sensoryFeedback(.impact(weight: .light), trigger:)` à chaque toucher compté.
- [ ] **Step 3:** captures (onde, mode rempli) ; Commit `feat(touch): double-tap to skip, pinch to fill in the player`.

### Task 6: Fiche portrait, haptique, aperçus, recherche (iPhone)

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailPhone.swift`, `Features/Detail/EpisodeRowsPhone.swift`
- Modify: `Features/Detail/DetailView.swift` (`page(_:)` : `DetailPhone` quand iPhone en portrait, `metrics.gutter < 40`), `Components/MediaCard.swift` (`contextMenu(menuItems:preview:)` sous iOS ; `hoverEffect(.lift)` sur iPad), `Components/SettingsList.swift` (`ToggleRow`, `SelectRow` : `sensoryFeedback(.selection)`), `Components/ItemMenu.swift` (`sensoryFeedback(.success)` sur Favori / Vu), `Features/Search/SearchView.swift` (`scrollDismissesKeyboard(.immediately)`)

**Interfaces:**
- Consumes: `DetailModel`, `DetailView.playButtons`, `DetailView.press`, `watchButton`, `downloadButton`, `EpisodeList` (logique de saisons réutilisée).
- Produces: `struct DetailPhone: View { var model: DetailModel }`, `struct EpisodeRowsPhone: View { var model: DetailModel }` (liste verticale : vignette 16:9 de 128 pt à gauche, « S1 · E3 », titre, durée, barre de progression ; toucher = fiche de l'épisode ; appui long = `ItemMenu`).

- [ ] **Step 1:** `DetailPhone` : image 16:9 pleine largeur en haut (sous la barre d'état), titre / logo, `MetaLine`, bouton principal pleine largeur (`FlickButton(size: .lg)` étiré), rangée de boutons ronds (Start Over, Watch Together, Download, Vu, Favori), résumé replié à 4 lignes (toucher = déplier), sélecteur de saisons, `EpisodeRowsPhone`, distribution, Plus comme ceci, Media Info.
- [ ] **Step 2:** haptique, aperçus des cartes (affiche `.large` en 2:3 dans l'aperçu), clavier rangé au défilement de Search.
- [ ] **Step 3:** captures iPhone (fiche film, fiche série, aperçu d'une carte) ; Commit `feat(touch): a portrait title page on iPhone, haptics and card previews`.

### Task 7: Menus, raccourcis et conventions macOS (et iPadOS)

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Shell/FlickCommands.swift`, `Packages/FlickKit/Sources/FlickUI/Shell/Shortcuts.swift`
- Modify: `Shell/FrameMode.swift` (`FrameCommands` intégré à `FlickCommands`), `Shell/Shell.swift` (`BackCommands` : ⌘[ part dans le menu Go ; Échap reste), `Shell/RootView.swift` (`focusedSceneValue(\.windowRouter, router)`), `Features/Player/PlayerScreen.swift` (`focusedSceneValue(\.playerModel, model)`), `Components/FlickTextField.swift` (`focusedValue(\.textEditing, focused)`), `Components/FlickButton.swift` (`help(label)` sur les boutons d'icône sans titre, macOS), `Shell/Sidebar.swift` (bascule de la barre latérale exposée au menu), `FlickSwift/FlickApp.swift` (`.commands { FlickCommands() }` sur macOS **et** iOS)
- Test: `Packages/FlickKit/Tests/FlickUITests/ShortcutsTests.swift`

**Interfaces:**
- Produces:
  - `enum Shortcuts { static func goItems(_ nav: [NavItem]) -> [(NavItem, KeyEquivalent)] /* Home ⌘1 puis ⌘2…⌘9, sans settings ni search */; static func playbackEnabled(playerOpen: Bool, textEditing: Bool) -> Bool }` ;
  - `extension FocusedValues { @Entry var windowRouter: Router?; @Entry var playerModel: PlayerModel?; @Entry var textEditing: Bool? }` ;
  - `struct FlickCommands: Commands` : `CommandGroup(replacing: .appSettings)` (Settings… ⌘, → `router.go(.settings(section: nil))`) ; `CommandGroup(replacing: .appInfo)` (About Flick → `NSApp.orderFrontStandardAboutPanel(options: [.credits: …])` avec « Developed by Seoloon », « Published by Maxime CHEMIN » ; macOS seulement) ; `CommandMenu("Go")` ; `CommandGroup(after: .sidebar)` Toggle Sidebar + Flick Frame ; `CommandMenu("Playback")` (désactivé si `!Shortcuts.playbackEnabled`) ; `CommandGroup(replacing: .help)` Diagnostics → `router.go(.debug)`.
  - `AppModel.sidebarCollapsed` (la bascule de `DesktopShell` remonte dans `AppModel` pour que le menu l'atteigne ; persistance inchangée).

- [ ] **Step 1: tests** `ShortcutsTests` : `homeIsCommandOne` (`goItems(NavItems.items(...)).first` = Home, `"1"`) ; `settingsAndSearchHaveNoNumber` ; `atMostNineNumbers` (avec 12 bibliothèques : 9 entrées) ; `playbackShortcutsAreOffWhileTyping` (`playbackEnabled(playerOpen: true, textEditing: true) == false`, `(true, false) == true`, `(false, false) == false`).
- [ ] **Step 2:** `FlickCommands` et les `FocusedValues` ; Playback : Play/Pause (`togglePause`), Skip Back / Forward (`seek(by: ∓PlaybackFlow.seekStepMs)`), Volume ±10 (`setVolume`), Next Episode (`playNext`, désactivé sans épisode suivant), Mini Player (`pictureInPicture`, macOS), Subtitles (sous-menu des pistes de `snapshot`, « Off » = `pickSubtitle(streamIndex: nil)`).
- [ ] **Step 3:** `help(label)` sur les boutons d'icône (macOS) ; À propos ; Aide › Diagnostics.
- [ ] **Step 4:** vérifier sur Mac : chaque raccourci de la table ; ⌘← dans le champ du chat déplace le curseur (pas de saut) ; deux fenêtres : le menu agit sur la fenêtre active. Sur iPad (simulateur, clavier matériel) : ⌘ maintenu affiche les raccourcis ; barre de menus d'iPadOS.
- [ ] **Step 5:** captures (menus Go / Playback, À propos, bulle d'aide) ; Commit `feat(macos): Go and Playback menus, Settings ⌘, About Flick, tooltips`.

### Task 8: Registre, passation, build

- [ ] **Step 1:** `docs/parity.md` : lignes touchées → `adapted (touch, C7)` / `adapted (macOS conventions, C7)` ; nouvelles lignes « Apple » : menus, raccourcis, gestes du lecteur, aperçus, haptique.
- [ ] **Step 2:** `FLICK_MPV_TESTS=1 swift test` ; `scripts/build-all.sh` Debug et Release sans avertissement nouveau ; `FlickTVUITests` verts (tvOS inchangé).
- [ ] **Step 3:** `docs/HANDOFF.md` (§0, §3 « Ce que le chantier 7 ajoute », §4) ; journal `docs/superpowers/journals/chantier-7-touch-mac-progress.md`.
- [ ] **Step 4:** captures à l'auteur ; avec son accord, fusion dans `main`, puis TestFlight (feu vert de l'auteur) et la matrice de captures vitrine (`2026-11-28-showcase-media-and-screenshots.md`), refaite après les chantiers 6 et 7.
