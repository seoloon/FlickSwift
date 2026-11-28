# Retour sur le Mac : guide pour Claude

## A. Chantier 6 (design tvOS), écrit sur le PC le 2026-11-28 — À FAIRE EN PREMIER

> Écrit sur le PC (Windows, **sans Xcode ni Swift : rien n'a été compilé, lancé, testé ni capturé**). Tout est sur la branche **`chantier-6-tvos`** (de `main` b743904, jusqu'à `ccd7bfb`, plus le commit de la tâche 9). Relu par lecture seule (une relecture par tâche et une relecture finale de tout le diff : aucune erreur de compilation trouvée, mais attends-toi à quelques-unes). Méthode : comme §2 plus bas (erreurs une par une, sans changer l'intention ; si un test échoue, soupçonner d'abord le test). Contexte : `HANDOFF.md` §0.00 et §3 « Ce que le chantier 6 ajoute » ; détail par tâche : `docs/superpowers/journals/chantier-6-tvos-progress.md`.

### A1. Compiler, tester

```sh
cd /Users/seoloon/Documents/FlickSwift && git fetch && git switch chantier-6-tvos && git pull --ff-only
df -h /                                                         # > 15 Gio libres
swift build --package-path Packages/FlickKit --scratch-path "$SCRATCH/swiftpm"
FLICK_MPV_TESTS=1 swift test --package-path Packages/FlickKit --scratch-path "$SCRATCH/swiftpm"
DERIVED_DATA="$SCRATCH/dd" SPM_DIR="$SCRATCH/spm" scripts/build-all.sh                         # 3 SDK, 0 avertissement nouveau
CONFIGURATION=Release DERIVED_DATA="$SCRATCH/dd" SPM_DIR="$SCRATCH/spm" scripts/build-all.sh
```

Tests attendus en plus : `HomeTVLayoutTests`, `ScrubTests`, `PlayerModelTests` (`backCancelsWithoutSeeking`, `backClosesTheInfoPanelFirst`, `aTinyDriftLeavesTheClicksAlone`), `OptionListTests`, `TopShelfWriterTests`, `FlickShelfTests` (`ShelfLinkTests`, `ShelfSnapshotTests`). `noBareLiteralReachesSwiftUI` et `textComesFromThePackageCatalog` doivent rester verts (clés nouvelles : « Info », « Continue Watching », « Next Up », « This title is no longer available. » ; catalogue : ne garder que les ajouts, HANDOFF §0.00 « Rappels »).

Points à surveiller en premier si ça casse :

- `CardFocusTV` (`Components/CardFocusTV.swift`) : `.hoverEffect(.highlight)` posé dans un `ButtonStyle` maison, utilisé par six vues ; l'interrupteur est `static let native`.
- `onGeometryChange(for:of:action:)` dans l'espace `.scrollView` (`DetailTV.heading`) : si le voile ne bouge jamais, passer à `.global`.
- `RemoteTouchSurface` (`Features/Player/`) : `GameController`, gestionnaire `GCMicroGamepadValueChangedHandler` construit dans une `nonisolated static func`, fermetures `NotificationCenter` (`GCControllerDidConnect`), `controller.handlerQueue = .main` puis `MainActor.assumeIsolated`, et **`isolated deinit`** (Swift 6.2).
- `Task.detached { TopShelfWriter.jpeg(data) }` dans `TopShelfWriter.entry` (Sendable, isolation) et `AppModel.homeLoaded(_:generation:)`.
- `TVTopShelfContentProvider.topShelfContentDidChange()` (`import TVServices`, tvOS seulement) appelé après chaque écriture du cliché et dans le crochet du code PIN (`ProfileActions.of`, `setPIN`).
- `searchable` dans `SearchTV` (`Features/Search/SearchTV.swift`) : clavier en grille du système ; interrupteur `SearchView.inlineKeyboard`.
- `defaultFocus` dans `tvEntersOnFirst` / `tvFocusTag` (`Components/RemoteFocus.swift`) : utilisés par `SettingsView` et `AddJellyfinView`.
- `Packages/FlickKit/Package.swift` : nouveaux produit et cibles `FlickShelf` (bibliothèque), `FlickShelfTests` ; `FlickUI` dépend de `FlickShelf`. Si le paquet ne se résout pas, commencer par là.
- iOS et macOS (compilation seulement) : `DetailView` a été refactoré sans changement de comportement (`DetailHeading`, `DetailActions`, `childrenShelf` statique, `MediaInfo` plus `private`) ; `RowShell` est interne ; `PlayerModel` a gagné `scrub` / `infoPanelOpen`. Rien ne doit changer à l'écran sur ces deux plateformes.

### A2. Tests d'interface tvOS

Commande du §3 plus bas (simulateur réservé « Flick UITest TV »), avec `TEST_RUNNER_FLICK_UITEST_SHOTS=<dossier>` pour les captures et `TEST_RUNNER_FLICK_UITEST_MEDIA=<sdr-h264.mp4>` pour le lecteur.

Nouveaux : `testFocusedCardIsVisiblyLifted` (le cadre XCUITest peut ne pas contenir le soulèvement : si le test échoue alors que la capture le montre, assouplir ou retirer l'assertion), `testDetailActionsAndOverview`, `testSeriesSeasonTabs`, `testInfoPanelOpensFromTheTimeline`, `testLongSelectOpensAList`, `testSearchTypesAndReachesResults`, `testAdminReachesEveryControl`, `testDiagnosticsScrollsLineByLine` (fragile : `Set(lines).count > 3`, ordre `minY`, focus supposé sur un onglet).

Adaptés : `testSeriesSeasonPickerIsReachableFromAnyEpisode` (Haut depuis les onglets de saison arrive sur le synopsis, puis les actions), `testSearchTypesAndOpensAResult` et `testSearchFieldFromTheRight` (clavier du système ; versions « champ » : `git show f72d2d8:FlickTVUITests/RemoteNavigationTests.swift`), `testPlaybackInfoScrollsWithTheRemote` (commentaire seulement), `testInvitationLinkOpensConnection` (le focus arrive sur « Flick Server » ou dans Connection, pas sur « Appearance »), `testFlickServerConnectionIsReachable` (finit sur l'onglet Watch Together), `testServersAddFlowIsReachable` (Bas depuis Password arrive **directement** sur « Use Quick Connect »).

Doivent rester verts : `testDetailRowsLeadUpFromTheRight`, `testMarkAsWatchedKeepsTheFocus`, `testHomeDetailAndPlayerAreReachable`, `testPersonPageFromCast`, `testSettingsSidebarReachesEveryControl`, `testSettingsAreReachableFromTheirTab`.

### A3. Interrupteurs et vérifications (toutes les lignes de `mac-steps.md`, par tâche)

Captures à nommer `chantier6-…` et à montrer à l'auteur. Aucune de ces vérifications n'a pu être faite sur le PC.

| Tâche | Quoi | Comment | Attendu | Repli si ça ne marche pas |
|---|---|---|---|---|
| T1 | Focus natif des cartes | Simulateur tvOS, `-FlickDemo`, carte de Home qui a le focus ; puis avatar de profil, portraits de distribution, tuiles de genre / de bibliothèque | la carte se soulève avec parallaxe et éclat (`.hoverEffect(.highlight)` dans `CardFocusTV.tvCardFocus`) | `static let native = false` dans la branche tvOS de `Components/CardFocusTV.swift` : le focus dessiné (échelle 1,1, ombre, `Sheen`, anneau) revient dans les six vues |
| T1 | `testFocusedCardIsVisiblyLifted` | A2 | vert ; captures Home, page d'un titre (Cast & Crew), grille d'une bibliothèque, choix du profil | assouplir ou retirer l'assertion si la capture montre le soulèvement |
| T2 | Home tvOS | `swift test --filter HomeTVLayoutTests` (2 tests) ; `-FlickDemo` | héros plein écran, seul le titre de la première rangée affleure (96 pt) ; après un Bas les rangées montent ; cartes Continue Watching 25 % plus larges (455 pt) ; hauteur du héros ≈ 1080 | si le héros n'a pas la hauteur de l'écran, vérifier le `GeometryReader` + `ignoresSafeArea(edges: .top)` de `HomeTV` ; compilation : `HomeView.shape(of:)` interne, `Shelf(thumbWidth:)` |
| T3 | Compilation iOS / macOS / tvOS de la fiche | build des trois SDK ; `swift test` (`DetailModelTests`, `noBareLiteralReachesSwiftUI`) | sur iOS et macOS la fiche est **identique** à avant (Play prend le focus, bouton de téléchargement, pastille Watch Together) | corriger sans changer le comportement |
| T3 | Fond fixe et voile | `-FlickDemo -FlickDemoDetail` | le fond ne bouge pas pendant le défilement ; un voile noir passe de 0 à 0,85 quand le bloc titre sort | `frame(in: .scrollView)` → `.global` dans `DetailTV.heading` |
| T3 | Sélection sur le synopsis | Select sur le synopsis qui a le focus ; Retour | le dialogue s'ouvre ; au Retour le focus revient sur le synopsis | remplacer `.onTapGesture { readingOverview = true }` de `DetailTV.overviewLine` par un `Button` (retirer `readableLine()` / `remembersRemoteFocus()`, lui donner le fond blanc 14 % au focus) |
| T3 | Saisons | `-FlickDemo -FlickDemoSeries` | onglets de texte, l'ouvert souligné (3 pt), le focalisé en pastille blanche à texte noir ; cartes « S2 E1 » puis « Good News About Hell · 47 min » ; deux lignes du résumé de l'épisode ayant le focus (lues dans `AmbientState.item`, posé par `MediaCard`) | résumé toujours vide : le focus natif ne signale pas `lifted`, regarder `CardFocusTV` |
| T3 | Synopsis très long | passer temporairement le synopsis du film de démo (`DetailDemo.film()`) à ~30 lignes, 4-5 paragraphes ; `-FlickDemoDetail`, Bas jusqu'au synopsis, Select | le dialogue reste dans sa carte de verre, 640 pt de texte, Bas descend paragraphe par paragraphe ; un synopsis court donne un dialogue à sa hauteur ; **remettre la démo ensuite** | — |
| T3 | Captures | A2 | `chantier6-detail-film`, `chantier6-detail-overview`, `chantier6-detail-series` | — |
| T4 | Panneau d'infos | `swift test --filter ScrubTests` (3) et `PlayerModelTests` ; compilation tvOS Swift 6 (voir A1) ; `-FlickDemoPlayer <fichier>` | commandes **au-dessus** de la barre (Bas sur la barre ouvre le panneau) ; panneau de verre sur ~40 % de la hauteur, onglets Info / Audio / Subtitles / Playback ; l'engrenage l'ouvre ; Select sur Audio liste les pistes puis Volume Boost, Subtitles les flux | — |
| T4 | Sens de `onMoveCommand` | simulateur ou vrai Apple TV | Haut depuis un onglet ferme le panneau ; Bas vers une liste puis Haut vers les onglets ne le ferme **pas** ; Retour sur une page Playback revient à la liste Playback, Retour encore ferme le panneau, focus sur la barre | si monter vers les onglets ferme le panneau : `onMoveCommand` voit le **nouveau** focus, retirer le bloc `#if os(tvOS)` en tête de `PlayerKeys.press` (`PlayerScreen.swift`) ; Retour le ferme toujours |
| T4 | Balayage (vraie Siri Remote seulement) | commandes ouvertes, focus sur la barre, poser le doigt et glisser | bulle d'heure au-dessus de la barre à la cible, remplissage qui suit ; largeur du pavé = 5 min ; butée à 0 et à la fin ; clic = va à l'heure ; Retour = abandon sans mouvement, lecteur ouvert ; clic sans glisser = pause ; clics de bord ±10 s. Capture `chantier6-player-scrub` | rien ne se déclenche : journaliser `GCController.current` / `controllers()` dans `RemoteTouchSurface.start` (il faut une manette `microGamepad` sans `extendedGamepad`) ; ajuster `RemoteTouchSurface.slop` (0,08) |
| T4 | Salle Watch Together tvOS | vraie salle avec un Flick Server (aucun drapeau de démo) | les boutons salle et discussion ouvrent `RoomPanel` à droite, 480 pt, toute la hauteur ; Retour ferme ; un balayage validé cherche dans la salle comme ±10 s. Capture `chantier6-player-room` | — |
| T4 fix | Aperçu jamais cherché seul | télécommande réelle : plusieurs balayages **sans** clic ; puis balayage, Haut vers les commandes, retour sur la barre, clic | aucune recherche de 10 s par balayage ; le clic met en pause (aperçu abandonné quand la barre perd le focus ou qu'un panneau s'ouvre) ; balayage puis clic Bas : le panneau s'ouvre sans aperçu, premier Retour le ferme | — |
| T4 fix | Bandeau de discussion | message d'un autre dans une salle | en haut **à droite** sur tvOS (64 pt du haut, 32 pt de la droite), jamais sur les onglets ; à gauche sur iOS / macOS ; télécommande éteinte au lancement puis allumée : les balayages marchent (`GCControllerDidConnect`) | — |
| T4 | Captures | A2 | `chantier6-player-controls`, `chantier6-player-info-panel` | — |
| T5 | Listes de réglages | `swift test --filter OptionListTests` (3) ; compilation iOS / macOS (`RowShell` interne, `OptionList` et `SettingsSection.symbol` partagés) ; compilation tvOS (`OptionListTV`, `SelectRow` + `.flickDialog`, `@Namespace focusScope`, `resetFocus`, `scenePhase`) | iOS / macOS : un clic fait défiler comme avant, aucun chevron ajouté ; tvOS : Settings › Subtitles › Font (5 choix) ouvre un dialogue « Font » à lignes pleine largeur, focus sur le choix coché ; Select sur un autre le coche, ferme, focus sur la ligne Font ; Retour ferme sans changement ; ≤ 3 options défilent encore (vérifier Audio / Video / Playback) | si la liste ne s'ouvre pas sur le choix coché : `takesRemoteFocusOnAppear` a perdu contre la première ligne du dialogue, le dire |
| T5 | Symboles et curseurs | Settings › Subtitles ; Subtitles › Size | colonne coiffée du symbole `captions.bubble` (64 pt) ; chaque section rend le sien (`sparkles.tv`, `person.2.wave.2`, `server.rack`, `text.magnifyingglass` sont les inhabituels) ; curseur focalisé « ‹ 100 % ›», chevrons seulement au focus. Capture `chantier6-settings-option-list` | — |
| T5 | Lien `flickserver://` | `testInvitationLinkOpensConnection` ; ouvrir le lien, puis dans la seconde appuyer à droite vers Connection | le focus arrive sur « Flick Server » ou dans Connection, pas sur « Appearance » ; il **reste** dans Connection (aucun saut vers la colonne) | focus encore sur Appearance : journaliser `scenePhase` et `sectionFocus` dans `landOnFlickServer` ; si `.active` arrive avant la restitution du focus par tvOS, augmenter la pause d'1 s (un nombre) ; si `resetFocus` atterrit ailleurs, retirer ce repli et retenter `sectionFocus = .flickserver` après 300 ms ; si le focus revient à « rien », dire où il atterrit |
| T6 | Recherche au clavier du système | `-FlickDemo -FlickDemoSearch` (jamais lancé) | le clavier en grille en haut, résultats dessous (genres et recommandations avant de taper) ; Haut depuis le clavier atteint la barre ; Retour d'une page de résultat revient à Search, texte gardé ; les tuiles de genre ouvrent encore leurs pages ; marge du haut (`metrics.pageTop` dans `SearchView.page`) : régler d'après la capture | `SearchView.inlineKeyboard = false` (une ligne) ; **puis** rétablir `testSearchTypesAndOpensAResult` et `testSearchFieldFromTheRight` (version `git show f72d2d8:FlickTVUITests/RemoteNavigationTests.swift`) et supprimer `testSearchTypesAndReachesResults` et `goToSearchField` |
| T6 | Tests de recherche | A2 | verts ; hypothèses : `app.searchFields.firstMatch` existe et prend le focus par Bas depuis la barre, `typeText` tape, la valeur du champ est le texte ; seul `searchFields.firstMatch.hasFocus` sert de signe de focus (si `app.keyboards.buttons` ne voit pas les touches, trouver un autre signe pour « focus dans le clavier ») ; captures `chantier6-search-results` et l'état vide (clavier sur les genres) | — |
| T7 | Compilation et tests du Top Shelf | `swift test --filter FlickShelfTests`, `--filter TopShelfWriterTests` (dont `anEmptyShelfThatCannotBeWrittenFailsClosed`, `snapshotIsEmptyForAProtectedProfile`, PNG 40×30 → JPEG 1280×720) ; compilation iOS / macOS / tvOS | `FlickShelf` est un produit nouveau ; `RootView.onOpenURL` prend `flick://` sur **toutes** les plateformes (R-C6-5) ; `flickserver://` inchangé | — |
| T7 | Cliché sur le simulateur (Debug) | après A4 (cible et App Group) ; vrai serveur Jellyfin / Plex, profil sans PIN ; `xcrun simctl get_app_container booted com.seoloon.flick group.com.seoloon.flick` | `TopShelf/shelf.json` + `TopShelf/Images/*.jpg` écrits ; ne contient que des titres, `S… E…`, `<hash>.jpg`, liens `flick://` et ids `<uuid>:<key>` : **aucun** `http`, jeton ni adresse de serveur | conteneur `nil` sur simulateur sans groupe signé : rien n'est écrit, image statique, pas de plantage ; sinon tester `ContentProvider` en pointant un `ShelfStore` sur un dossier temporaire |
| T7 | Top Shelf à l'écran | Home, puis écran d'accueil de l'Apple TV, Flick en rangée du haut | sections « Continue Watching » puis « Next Up », tuiles 16:9, 10 au plus, barre de progression sur les titres commencés, titre « Série · S2 E1 · Épisode » ; Select ouvre la page du titre ; Play ouvre le lecteur au point de reprise (*Resume* : Always resume / Ask → premier bouton Reprendre ; Always start over → depuis 0). Capture `chantier6-top-shelf` | — |
| T7 | Échec fermé | profil à PIN (ou Plex Home avec PIN) ; retirer le dernier serveur ; mettre tous les serveurs hors service ; donner un PIN au profil actif dans Settings › Profiles | Top Shelf **vide aussitôt** (image statique), pas les titres d'avant ; vide aussi après rechargement de Home pour les serveurs coupés | tvOS garde les anciennes sections : `topShelfContentDidChange()` n'arrive pas, le dire |
| T7 | Liens `flick://` | `xcrun simctl openurl booted "flick://play?server=00000000-0000-0000-0000-000000000000&key=x"` et `flick://item?key=x` ; lancement à froid par un bon lien | les deux premiers atterrissent sur Home avec « This title is no longer available. », sans plantage ; le bon lien attend les serveurs (10 s au plus) avant d'ouvrir | — |
| T8 | Écrans restants | A2 : `testAdminReachesEveryControl` (`-FlickDemoAdmin`), `testDiagnosticsScrollsLineByLine` (`-FlickDemoDiagnostics`), `testFlickServerConnectionIsReachable`, `testServersAddFlowIsReachable` | tous verts ; Bas depuis Password arrive directement sur « Use Quick Connect » | `defaultFocus(priority: .userInitiated)` de `tvEntersOnFirst` n'a pas pris : `.prefersDefaultFocus` + `focusScope`, ou faire que « Change Server » ne soit plus le plus proche |
| T8 | Captures | `TEST_RUNNER_FLICK_UITEST_SHOTS` | Libraries (`-FlickDemo -FlickDemoLibraries`), Favourites (`-FlickDemoFavorites`), Person (`-FlickDemoPerson`), Watch Together (`-FlickDemoWatch`), Profiles (`-FlickDemoSettings profiles`) ; plus `admin-last-control`, `diagnostics-lines`, `flickserver-watch-together` écrites par les tests ; chercher les contrôles rognés ou inaccessibles | — |
| Final 1 | Clics de bord de la télécommande | vraie Siri Remote : cliquer bord gauche, droit et centre en glissant un peu | chaque clic cherche ±10 s ou met en pause (un aperçu de moins de 10 s est abandonné, `PlayerInput`) ; un vrai balayage prévisualise encore ; `swift test --filter aTinyDriftLeavesTheClicksAlone` vert | ajuster `RemoteTouchSurface.slop` (0,08) |
| Final 2 | Settings, entrée par la barre | Bas depuis la barre, Gauche depuis le contenu | le focus arrive sur la section ouverte (`tvEntersOnFirst` / `tvFocusTag`, même comportement que les modificateurs privés retirés) | — |
| Final 3 | Onglet Info du panneau | synopsis long | Bas / Haut avance ligne par ligne par ses paragraphes (pastille de focus) et le panneau défile ; la ligne « Ends at » est atteignable ; VoiceOver lit les paragraphes | — |
| Final 4 | VoiceOver, saisons | fiche de série | lit « Seasons » sur le groupe d'onglets de saison | — |
| Final 5 | Siri Remote vue comme `microGamepad` | `FlickSwift/Info.plist` ne liste que `ExtendedGamepad` sous `GCSupportedGameControllers` | `RemoteTouchSurface` trouve la télécommande | sinon **décider avec l'auteur** avant d'ajouter `MicroGamepad` (règle de l'App Store sur les manettes) |
| R-C6-3 | Grille | `-FlickDemo`, grille d'une bibliothèque | 7 affiches par rangée (200 pt / 32 pt, valeurs de l'auteur) ; 8 si l'auteur le demande : une ligne de `Metrics` | — |

### A4. Cible Top Shelf dans Xcode et démarches de compte

Jamais de `project.pbxproj` modifié à la main depuis le PC. **Accord de l'auteur d'abord**, puis l'ami (compte développeur).

1. Xcode : File › New › Target › tvOS › TV Top Shelf Extension, produit `FlickTopShelf`, identifiant `com.seoloon.flick.TopShelf`, embarquée dans l'app tvOS `Flick`. Supprimer les fichiers générés par Xcode (son `ContentProvider.swift`, `Info.plist`, entitlements) et pointer la cible sur ceux de `FlickTopShelf/` : `INFOPLIST_FILE = FlickTopShelf/Info.plist` (garder `GENERATE_INFOPLIST_FILE = YES` : le fichier porte `NSExtension` › `com.apple.tv-top-shelf` et `$(PRODUCT_MODULE_NAME).ContentProvider`), `CODE_SIGN_ENTITLEMENTS = FlickTopShelf/FlickTopShelf.entitlements` en Debug seulement pour l'instant, cible de déploiement tvOS 26, mode Swift 6, équipe `G7UL7XV2ZF`. Frameworks : **uniquement** le produit `FlickShelf` du paquet local (jamais `FlickUI`).
2. Dans la phase « Embed Foundation Extensions » de l'app : l'extension n'est embarquée **qu'en Debug** tant que l'étape suivante n'est pas faite (cocher Debug seulement). Vérifier que `scripts/archive-*` et l'archive tvOS s'exportent toujours.
3. Compte : enregistrer `com.seoloon.flick.TopShelf`, créer l'App Group `group.com.seoloon.flick`, l'activer sur `com.seoloon.flick` (tvOS) et sur `com.seoloon.flick.TopShelf`, régénérer les profils tvOS App Store (app et extension). **Alors seulement** : ajouter `com.apple.security.application-groups` = [`group.com.seoloon.flick`] aux entitlements de l'app tvOS (**pas** à `FlickSwift/Flick.entitlements` tant qu'il est partagé avec iOS / macOS dont les profils n'ont pas le groupe : fichier réservé à tvOS ou surcharge `CODE_SIGN_ENTITLEMENTS[sdk=appletvos*]`), régler les entitlements de l'extension aussi en Release, l'embarquer en Release et ajouter `<key>com.seoloon.flick.TopShelf</key><string>…</string>` (nom réel du profil, par exemple « Flick TopShelf tvOS App Store ») à `provisioningProfiles` de `scripts/ExportOptions-tvos.plist`.
4. Tant que l'étape 3 n'est pas faite : le Top Shelf n'existe qu'en Debug, le journal le dit.

### A5. Ensuite

1. Commits de correction de build (`fix(build): …`) sur `chantier-6-tvos`, poussés.
2. **Montrer toutes les captures `chantier6-…` à l'auteur** ; selon ses retours, ajuster les interrupteurs de A3.
3. **Avec son accord**, fusion de `chantier-6-tvos` dans `main` (fast-forward si possible ; commits signés ou non : voir §7), puis `HANDOFF.md` §0.00 mis à jour (« compilé et fusionné »).
4. TestFlight **0.1.x** **avec le feu vert de l'auteur** : `CURRENT_PROJECT_VERSION` = 6 (et `MARKETING_VERSION` 0.1.1 s'il le veut), tag `v0.1.x` sur le commit envoyé. Jamais de 1.0 sans décision de l'auteur.
5. Chantier 7 ensuite (HANDOFF §6), puis étape 2 de la vitrine et les captures.


## B. Passage PC du 2026-11-28 au soir (finitions avant sortie)

> **Fait le 2026-11-28 au soir sur le Mac** (détail : `HANDOFF.md` §0.0, « Sur le Mac ») :
> B1 entier (le paquet et les trois SDK ont compilé **du premier coup**, 1 112 tests verts, Debug et Release sans avertissement nouveau, catalogue de textes complété à la main : `xcstringstool sync` depuis une compilation macOS **supprime** les textes propres à iOS / tvOS, ne garder que les ajouts) ;
> B2 entier (23 tests d'interface tvOS verts) ; B3 en partie (voir HANDOFF) ; version passée à **0.1.0 (5)** à la demande de l'auteur.
> TestFlight 0.1.0 (5) envoyé avec le feu vert de l'auteur, tag `v0.1.0` posé. Reste : B3 #4 à #10 interactifs, confiés à l'auteur sur ses appareils (`HANDOFF.md` §0.00). **Partie B terminée** : le prochain retour du PC écrira sa propre partie en tête de ce fichier.

> Écrit sur le PC (Windows, **sans Xcode : rien n'a été compilé ni lancé**). Tout est sur `main`.
> Relu par lecture seule (deux audits et une relecture du diff), mais attends-toi à quelques
> erreurs de compilation. Méthode : comme §2 plus bas (erreurs une par une, sans changer
> l'intention ; si un test échoue, soupçonner d'abord le test). Contexte : `HANDOFF.md` §0.

### B1. Compiler, tester

```sh
cd /Users/seoloon/Documents/FlickSwift && git pull --ff-only
df -h /                                                         # > 15 Gio libres
swift build --package-path Packages/FlickKit --scratch-path "$SCRATCH/swiftpm"
FLICK_MPV_TESTS=1 swift test --package-path Packages/FlickKit --scratch-path "$SCRATCH/swiftpm"
DERIVED_DATA="$SCRATCH/dd" SPM_DIR="$SCRATCH/spm" scripts/build-all.sh                         # 3 SDK, 0 avertissement nouveau
CONFIGURATION=Release DERIVED_DATA="$SCRATCH/dd" SPM_DIR="$SCRATCH/spm" scripts/build-all.sh
```

Points à surveiller en premier si ça casse :

- `.ui` (`@MainActor`) ajouté dans ~30 vues (`GeometryReader` de `Hero.swift` et du curseur de `SettingsList.swift`, `NextUpCard.width` devenu `@MainActor static var`) ; `Font.legible` est `nonisolated static` dans une extension `@MainActor` (`FrameScale.swift`).
- `Shell/TitleIsland.swift` (nouveau, macOS) : `@Environment(\.appearsActive)`, `NSViewRepresentable` + observateurs `NotificationCenter` (`MainActor.assumeIsolated`).
- `FlickServerService.clear()` lève maintenant `throws(FlickError)` ; `invitation` est observé ; nouveau `revision`.
- `Components/ReadableLine.swift` (déplacé depuis `PlaybackInfoPage.swift`, devenu interne).
- `ScreenScroll` : `.scrollEdgeEffectHidden(true, for: .all)` sur tvOS ; `bottomVeil` statique calculé dans un type générique.
- Le catalogue de textes : nouvelles clés `L("…")` (Close, Minimize, Full Screen, Exit Full Screen, le message « this link points at … »). Lancer `xcstringstool sync` (HANDOFF §4).
- Nouveau test `InvitationTests.aLinkToThisMachineIsRecognised` (vérifie qu'`Invitation.parse` accepte bien `0.0.0.0:8080` et `[::1]:8080` ; sinon corriger le test, pas le parseur).

### B2. Tests d'interface tvOS

Commande du §3 plus bas. `testSettingsAreReachableFromTheirTab` est **durci** : « bas » depuis la roue crantée doit maintenant arriver **sur la section ouverte de la colonne** (« Appearance »). S'il échoue, la correction de `SettingsView.swift` (`SectionListFocus` posé aussi sur tout l'écran) ne suffit pas : essayer `.prefersDefaultFocus` sur la section ouverte dans un `focusScope`, ou revenir à l'ancienne assertion et le noter.
Ajouter un test pour Settings › Flick Server › Connection (champ du lien, Connect, Test Connection atteints à la télécommande) : c'était l'écran vide.

### B3. Vérifier à l'œil (simulateurs réservés, captures à montrer à l'auteur)

| # | Quoi | Comment | Attendu |
|---|---|---|---|
| 1 | **Settings › Flick Server › Connection** (iOS, tvOS, macOS) | `-FlickDemoSettings flickserver` | le champ « Invitation link », Connect, Test Connection ; un lien `flickserver://localhost:8080/?v=1&tls=0#k=…` refusé avec le message « points at localhost… » |
| 2 | Lien `flickserver://` ouvert alors qu'une autre section de Settings est affichée | `xcrun simctl openurl <sim> 'flickserver://…'` | Settings passe sur Flick Server › Connection, champ rempli ; sur Mac **pas de nouvelle fenêtre** |
| 3 | **tvOS, Home** | `-FlickNoIntro -FlickDemo`, puis défiler | plus aucune bande à bord dur en haut (60 pt) ni en bas ; la dernière rangée se fond dans le fond (voile de 180 pt) ; le hero va jusqu'aux bords |
| 3b | **tvOS, marges** (toutes les pages) | Home, fiche, grille, Search, Settings, Watch Together | 60 pt sur les côtés, barre à 40 pt du haut, titres de page vers 140 pt ; ≈ 8 affiches par rangée ; rien ne passe sous la barre ; aucun texte rogné en bas d'une page qui défile ; panneau de l'avatar : pastilles de serveur lisibles (noires) sur la ligne qui a le focus |
| 4 | **tvOS, fiche** : distribution | `-FlickDemoDetail` (+ une démo avec distribution) | portraits plus grands (×1,275), nets ; celui qui a le focus grossit, anneau blanc, nom en blanc |
| 5 | **tvOS, lecteur** | `-FlickDemoPlayer`, durée > 1 h si possible | les deux temps de part et d'autre de la barre sur **une ligne**, sans saut (« −2:30:00 ») |
| 6 | **tvOS, boutons** | Home (Play / Details), fiche | au repos, Play est en verre clair (plus blanc) ; seul le bouton qui a le focus est blanc |
| 7 | **tvOS, tailles** | partout | rien sous ~18 pt à l'écran (plancher `Font.legible` = 14 de base sur tvOS) ; panneaux du lecteur, dialogues, Watch Together, profils, Settings à l'échelle sans retour à la ligne bizarre |
| 8 | **tvOS, Licences et Media Info** | Settings › Advanced › Licences ; bas d'une fiche | la télécommande descend paragraphe par paragraphe / ligne par ligne |
| 9 | **macOS, îlot des feux** | `scripts/run.sh mac` | plus de feux natifs en haut à gauche ; capsule de verre en haut à droite (rouge / jaune / vert, gris quand la fenêtre est inactive, symboles au survol) ; fermer, réduire, plein écran (⌥ = zoom) marchent ; en plein écran un seul bouton « Exit Full Screen » ; caché dans Flick Frame ; dans le lecteur il disparaît avec les contrôles ; absent du mini-lecteur ; présent par-dessus « Who's watching? » (`-FlickDemoProfiles`, second îlot posé dans `RootView`) ; à 10 pt du haut de la fenêtre (pas sous la bande de 28 pt de la barre de titre) ; ne masque aucun bouton en haut à droite d'une page ; ⌘W / ⌘M marchent ; la barre latérale commence en haut (plus de marge pour les feux) |
| 10 | macOS : plein écran ↔ fenêtre, mini-lecteur aller-retour | | les feux natifs **ne réapparaissent jamais** |

### B4. Ensuite

1. Commits de correction de build (`fix(build): …`), push.
2. TestFlight **0.1.0 (5)** **avec le feu vert de l'auteur** (`MARKETING_VERSION` = 0.1.0, `CURRENT_PROJECT_VERSION` = 5 : faits), puis tag `v0.1.0` sur le commit envoyé, pour qu'il voie ce passage sur ses appareils.
3. **Chantier 6** (design tvOS dédié) puis **chantier 7** (iPhone / iPad au doigt, conventions macOS) : specs et plans dans `docs/superpowers/{specs,plans}/2026-11-28-chantier-{6-tvos,7-touch-mac}.md`. Décidés par l'auteur **avant la v1**. Exécution sur le Mac, captures à chaque tâche.
4. **Captures pour la vitrine**, après les chantiers 6 et 7 (sinon elles seraient à refaire) : `docs/superpowers/specs/2026-11-28-showcase-media-and-screenshots.md`. Montrer les captures à l'auteur avant de les donner à Claude Design.

---

## C. Guide précédent (chantiers 4 et 5, fait le 2026-11-28 sur le Mac)

> **Fait le 2026-11-28 sur le Mac** : §1 à §3, §7 (fusion sans re-signature : aucune clé GPG sur ce Mac) et §8 (TestFlight 1.0 (3), puis 1.0 (4)). §4 (captures) remplacé par les tests de l'auteur sur ses appareils ; §5 reste à faire par l'auteur. §6 tranché par l'auteur (voir `HANDOFF.md` §2). Ce guide reste comme méthode pour le prochain retour du PC.

> Écrit le 2026-11-28 sur le PC de l'auteur, à la fin des chantiers 4 et 5.
> **Rien de ces deux chantiers n'a été compilé ni exécuté** (pas de Xcode sur le PC).
> Les relectures ont seulement lu le code : attends-toi à des erreurs de compilation.
> Ton travail : compiler, corriger, tester, puis préparer la fusion. Suis ce guide dans l'ordre.
> Pour le contexte complet : `docs/HANDOFF.md` (§0 à §7).

## 1. Récupérer le travail

```sh
cd /Users/seoloon/Documents/FlickSwift
git status                      # doit être propre
git fetch origin
git checkout chantier-5-server  # contient aussi tout le chantier 4
git log --oneline main..HEAD    # ~50 commits : chantier 4 puis chantier 5
```

- `chantier-4-frame` : Flick Frame (échelle tvOS, barre d'onglets, intro, manettes, focus spatial, écran qui reste allumé pendant la lecture, Plex sur tvOS).
- `chantier-5-server` : construit **sur** `chantier-4-frame`. Watch Together, téléchargements FlickDD, hors ligne, Admin, Diagnostics, Settings › Flick Server.
- Vérifie que `.env.local` et `AppleDev/` sont toujours là (hors git).
- Le disque est petit : `df -h /` avant de compiler, un seul jeu de caches `$SCRATCH/{dd,spm,swiftpm}` (HANDOFF §4).

## 2. Compiler et corriger (le gros du travail)

```sh
swift build --package-path Packages/FlickKit --scratch-path "$SCRATCH/swiftpm"
```

Corrige les erreurs une par une, **sans changer le comportement**. Pour chaque correction, garde la même intention que le code (les commentaires et les journaux expliquent le pourquoi). Ensuite :

```sh
swift test --package-path Packages/FlickKit --scratch-path "$SCRATCH/swiftpm"   # FLICK_MPV_TESTS=1 pour la passe complète
DERIVED_DATA="$SCRATCH/dd" SPM_DIR="$SCRATCH/spm" scripts/build-all.sh          # iOS, tvOS, macOS, sans avertissement
CONFIGURATION=Release DERIVED_DATA="$SCRATCH/dd" SPM_DIR="$SCRATCH/spm" scripts/build-all.sh
```

Points de compilation déjà repérés par les relectures (à regarder en premier si ça casse) :

- **Typed throws** : un `do { … } catch { error.code }` sans `do throws(X)` ne compile pas (l'inférence n'est pas activée). Plusieurs ont été corrigés ; s'il en reste, ajoute `do throws(LeType)`.
- Chantier 4 : `private static let` de type `GraphicsContext.Shading` (intro ; sinon propriétés statiques calculées) ; closure `Canvas` ; `full()` dans `withTaskGroup` ; chaînage `NSApp?` ; `CommandGroup(after: .toolbar)` ; `isolated deinit` du `Token` de l'`InputRouter` ; `SettingsGroup` avec `Content.self != EmptyView.self` ; `onPreferenceChange` qui capture `self` dans `FrameTabBar` / `FrameShell` (closure `@Sendable` : sinon passer par un petit `ViewModifier`) ; tests du mini-lecteur non enveloppés dans `#if os(macOS)`.
- Chantier 5 : `next(isolation: #isolation)` sur un itérateur `inout` (FlickSyncClient) ; `@Observable` avec un type imbriqué privé ; `Mutex` en `static let` ; `any Clock<Duration>` passé à une fonction générique ; `Duration / Duration` ; motifs `guard case let (a, b)? =` et `case "1"?:` ; `#expect(throws:)` dans des suites `@MainActor` ; `Identity` ambigu (FlickStorage et FlickServer en ont chacun un : qualifier `FlickServer.Identity`).
- Si un test échoue, regarde d'abord si **le test** a une valeur fausse (ils ont été écrits sans pouvoir tourner) avant de toucher au code ; le desktop (`flick_desktop`) fait foi pour les nombres et les textes.

Commits : petits, en anglais, un par sujet (`fix(build): …`), signés.

## 3. Tests d'interface tvOS

Sur le simulateur réservé « Flick UITest TV » (jamais celui de l'auteur, R-C3-6) :

```sh
xcodebuild test -project FlickSwift.xcodeproj -scheme FlickTVUITests \
  -destination 'platform=tvOS Simulator,name=Flick UITest TV' \
  -derivedDataPath "$SCRATCH/dd" -clonedSourcePackagesDirPath "$SCRATCH/spm" CODE_SIGNING_ALLOWED=NO
```

`RemoteNavigationTests` a été réécrit pour la nouvelle barre Flick Frame et lance tout avec `-FlickNoIntro`. Corrige les identifiants si besoin.

## 4. Vérifications à l'œil (captures, simulateurs)

Prends des captures (démos `-FlickDemo*`, `-FlickSnapshot` sur macOS) et montre-les à l'auteur :

- **H2** (macOS / iPad) : fond continu derrière la barre latérale, ouverte et repliée, au repos et défilé. Si une coupure pleine hauteur reste à `contentLeft`, c'est l'effet de bord de défilement système ou le bord du verre.
- **H3** (tvOS) : texte à la bonne taille (échelle 1,275), rien de rogné en haut, barre d'onglets Flick Frame en verre.
- **Intro** : l'animation F·lick au lancement (pas de flou bizarre ; le rayon du flou est une hypothèse), une seule fois par lancement, pas à chaque nouvelle fenêtre.
- **Flick Frame sur Mac** : bouton de la barre latérale, ⇧⌘F, plein écran, « Exit Flick Frame », lecteur dans Flick Frame, mini-lecteur.
- **tvOS** : focus d'une page poussée (sinon : `takesRemoteFocusOnAppear` sur le premier contrôle de chaque page), retour du lecteur sur Lecture, Plex par code court + QR, Settings › Controls.
- **Watch Together** (`-FlickDemoWatch`), **Downloads** (`-FlickDemoDownloads`), Admin, Diagnostics, Settings › Flick Server.

## 5. Ce que seul l'auteur peut vérifier (sur ses appareils)

Liste détaillée : HANDOFF §5. En bref :

- **Bug signalé par l'auteur, corrigé (tâche 7b du chantier 4)** : l'Apple TV ne doit plus passer en économiseur d'écran pendant une lecture (ni l'iPhone, ni le Mac), y compris après un tamponnage ou un changement d'épisode ; en pause, l'économiseur revient normalement.
- Manette (Xbox / DualSense) et clavier sur Mac et iPad : déplacement du focus, A / B, gâchettes (onglets / ±10 s), View (Flick Frame). Bips des flèches sur macOS ? Double activation avec Full Keyboard Access ?
- Watch Together avec deux appareils sur un vrai Flick Server : salon, chat, hôte, coupure réseau et reconnexion, Remplacement de place (code 4001 : vérifier qu'il n'est pas lu comme 1006).
- FlickDD : téléchargement en arrière-plan sur iPhone, app tuée puis relancée (reprise sans perte), Wi-Fi seulement, Low Power Mode, mode hors ligne.

## 6. Décisions prises la nuit sans l'auteur (à lui soumettre)

Toutes sont dans les journaux (`docs/superpowers/journals/chantier-{4-frame,5-server}-progress.md`, lignes `Ruling`). Les plus visibles :

- **Téléchargements absents de tvOS** (D-C5-2 : tvOS ne garantit aucun stockage persistant).
- **Chiffrement des fichiers téléchargés (« seal ») et relais local abandonnés** (D-C5-5 : bac à sable + Protection des données à la place ; une copie sortie du conteneur macOS reste lisible).
- **Défilement au stick droit non porté** (R-C4-5) ; la note des réglages ne le promet plus.
- **Une pause venue du système dans un salon est annulée par le salon** (bouton PiP système, casque débranché, interruption audio) : le desktop n'a pas ce cas. Correctif possible : traiter une pause externe comme une pause de la personne (`userPause`). **À trancher par l'auteur.**
- **Serveurs en HTTPS auto-signé sur le réseau local** : le réglage « certificats invalides » ne s'applique pas encore aux téléchargements ni au WebSocket de Watch Together (ils échoueraient). Correctif possible : un délégué de session qui honore ce réglage.
- **Fichier changé pendant un téléchargement** : il est retéléchargé en entier avant d'être détecté (jusqu'à 3 fois). Correctif possible : comparer l'ETag de la réponse 206 au lieu d'`If-Range`.
- Les messages de l'auteur pendant la nuit : « continue jusqu'au bout », commits non signés autorisés si GPG échoue.

## 7. Commits non signés

GPG a expiré pendant la nuit : beaucoup de commits des deux branches sont **non signés** (`N`), avec l'accord de l'auteur. Pour les voir : `git log --format='%h %G? %s' main..chantier-5-server`.

Le plus simple, **au moment de fusionner et avec l'accord de l'auteur** : `chantier-5-server` contient déjà tout `chantier-4-frame`, dans l'ordre. On re-signe toute la branche d'un coup, puis `main` avance jusqu'à elle (les deux chantiers entrent dans l'ordre) :

```sh
git checkout chantier-5-server
git rebase --exec 'git commit --amend --no-edit -S' main   # re-signe chaque commit (nouveaux SHA)
git checkout main && git merge --ff-only chantier-5-server
git push origin main
```

Les branches `chantier-4-frame` / `chantier-5-server` d'`origin` gardent alors les anciens SHA non signés : les supprimer ensuite (`git push origin --delete …`, avec l'accord de l'auteur).

## 8. Fusion et TestFlight

1. Tout compile sur les trois SDK sans avertissement, tous les tests passent, l'auteur a vu les captures.
2. Avec son accord : fusionner (re-signature et avance rapide de `main`, §7).
3. Registre : `grep -c "| todo" docs/parity.md` doit donner 0 (c'est le cas sur les branches).
4. TestFlight build 3 : augmenter `CURRENT_PROJECT_VERSION`, **feu vert de l'auteur avant chaque envoi** (HANDOFF §3 « Signature App Store »). Rappel App Store : justifier `NSAllowsArbitraryLoads` ; vérifier l'avertissement ITMS-91061 (manifestes de confidentialité de MPVKit).
5. Une fois les builds validées par l'auteur : supprimer sur le Mac `.superpowers/sdd/2026-11-15-chantier-2-lecteur/` et `.superpowers/sdd/2026-11-20-chantier-3-profils/` (les dossiers des chantiers 4 et 5 sont restés sur le PC ; leurs journaux sont dans `docs/superpowers/journals/`).
