# Retour sur le Mac : guide pour Claude

## A. Chantier 6 (design tvOS), écrit sur le PC le 2026-11-28 — À FAIRE EN PREMIER

> Écrit sur le PC (Windows, **sans Xcode ni Swift : rien n'a été compilé, lancé, testé ni capturé**). Tout est sur la branche **`chantier-6-tvos`** (de `main` b743904, jusqu'à `ccd7bfb`, plus le commit de la tâche 9). Relu par lecture seule (une relecture par tâche et une relecture finale de tout le diff : aucune erreur de compilation trouvée, mais attends-toi à quelques-unes). Méthode : comme §2 plus bas (erreurs une par une, sans changer l'intention ; si un test échoue, soupçonner d'abord le test). Contexte : `HANDOFF.md` §0.00 et §3 « Ce que le chantier 6 ajoute » ; détail par tâche : `docs/superpowers/journals/chantier-6-tvos-progress.md`.

> **Mac, 2026-11-29 (nuit), sur `showcase-catalog`** : A1 fait (un seul correctif de compilation) ; A2 fait (29/29, trois bugs corrigés, quatre tests assouplis : `HANDOFF.md` §0.000) ; A3 T1 (focus natif : il marche, `native = true` gardé), T3 synopsis (repli `Button` appliqué), T5 lien (corrigé) et T6 (**repli appliqué** : `inlineKeyboard = false`, tests « champ » rétablis). B1 fait (compilation et tests). B4 S2-1 à S2-4 vus sur TV. Le reste de A3, B2 et A4 reste à faire.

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
5. Chantier 7 ensuite : partie B ci-dessous (même branche, qui contient déjà le chantier 6), puis étape 2 de la vitrine et les captures.

## B. Chantier 7 (toucher, conventions macOS), écrit sur le PC le 2026-11-29 — après la partie A

> Écrit sur le PC (Windows, **sans Xcode ni Swift : rien n'a été compilé, lancé, testé ni capturé**). Tout est sur la branche **`chantier-7-touch-mac`**, qui **contient le chantier 6** (R-C7-1 : elle part de `chantier-6-tvos` 7c14cfc, de `main` b743904, jusqu'à `9358d7d`, plus le commit de documentation). La fusionner dans `main` apporte donc les deux chantiers. Faire la **partie A d'abord** (compiler et vérifier le chantier 6), puis cette partie sur la même branche : A et B se compilent ensemble, mais un échec se range plus vite en sachant de quel chantier il vient. Relu par lecture seule (une relecture par tâche, une relecture finale, une vague de correctifs `9358d7d`) : aucune erreur de compilation trouvée, mais attends-toi à quelques-unes. Méthode : comme §2 plus bas (erreurs une par une, sans changer l'intention ; si un test échoue, soupçonner d'abord le test). Contexte : `HANDOFF.md` §0.00 et §3 « Ce que le chantier 7 ajoute » ; détail par tâche : `docs/superpowers/journals/chantier-7-touch-mac-progress.md`.

### B1. Compiler, tester

```sh
cd /Users/seoloon/Documents/FlickSwift && git fetch && git switch chantier-7-touch-mac && git pull --ff-only
df -h /                                                         # > 15 Gio libres
swift build --package-path Packages/FlickKit --scratch-path "$SCRATCH/swiftpm"
FLICK_MPV_TESTS=1 swift test --package-path Packages/FlickKit --scratch-path "$SCRATCH/swiftpm"
DERIVED_DATA="$SCRATCH/dd" SPM_DIR="$SCRATCH/spm" scripts/build-all.sh                         # 3 SDK, 0 avertissement nouveau
CONFIGURATION=Release DERIVED_DATA="$SCRATCH/dd" SPM_DIR="$SCRATCH/spm" scripts/build-all.sh
```

Tests attendus en plus : `TouchTargetTests`, `SheetDragTests` (5), `BackSwipeTests` (7), `RefreshTests` (dont `aFailedHomeRefreshKeepsTheRows`), `TapSeekTests` (4), `ShortcutsTests` (4), `PlayerModelTests` (dont `fillIsSentAgainAfterAReload`), `MPVEngineTests.setFillSetsPanscan`, `AVPlayerEngineTests` (gravité de la vidéo). `noBareLiteralReachesSwiftUI` et `textComesFromThePackageCatalog` doivent rester verts (39 lignes ajoutées à `Localizable.xcstrings` : ne garder que les ajouts, HANDOFF §0.00 « Rappels »). `FlickTVUITests` (23 + ceux du chantier 6) doivent rester verts : tvOS n'a pas changé (B2).

Points à surveiller en premier si ça casse :

- `FocusedValues` avec `@Entry` (`Shell/FlickCommands.swift` : valeurs `router`, `playerModel`, `appModel`, etc.) : si `@Entry` ne convient pas à la version du SDK ou à l'isolation, écrire les clés à la main (`FocusedValueKey`).
- `FlickCommands : Commands` et `@FocusedValue` (`FlickSwift/FlickApp.swift`, `.commands { FlickCommands() }`) : le corps d'un `Commands` ne suit pas l'observation d'`AppModel` ; si un élément de menu reste périmé, lire `app.frame` / `player.next` par un `@FocusedValue`. tvOS n'a pas `.commands` : l'appel est entouré de `#if`.
- `NSApp.orderFrontStandardAboutPanel(options:)` (À propos, macOS) : crédits en `NSAttributedString` centrée, noms et version dans les options.
- `contextMenu(menuItems:preview:)` de `MediaCard` / `ItemMenu` (iOS) : l'aperçu perd l'environnement `imageLoader` (affiche vide) : le repasser dans `CardPreview`.
- `ExclusiveGesture`, `SpatialTapGesture`, `MagnifyGesture` du lecteur (`PlayerScreen.swift`, `TapSeek.swift`) : types de retour, `Value` du `ExclusiveGesture`, `updating` d'un `@GestureState`.
- `UnevenRoundedRectangle` (poignée et coins de la feuille, `FlickDialog.swift`, `DetailPhone.swift`) : disponible depuis iOS 17.
- `PlayerCommand.setFill` : cas ajouté dans **les deux** moteurs (`MPVEngine`, `AVPlayerEngine`) ; un `switch` non exhaustif ailleurs (tests, PiP, doublures) casse la compilation.
- `Haptic` (`Components/Feedback.swift`) : `UIKit` seulement sous `#if os(iOS)` ; l'appel doit rester sans effet sur macOS et tvOS.
- `.refreshable` sur la vue externe (`HomeView`, `LibraryGridView`, `FavoritesView`, `DetailView`) : voir la ligne T4 de B2.
- `Shell.swift` : `RouteStack` porte désormais le geste de retour (`simultaneousGesture`) et `BackCommands` ; si la pile n'avance plus ou ne revient plus, partir de là.

### B2. Vérifications (toutes les lignes de `mac-steps.md`, par tâche)

Captures à nommer `chantier7-…` et à montrer à l'auteur. Aucune de ces vérifications n'a pu être faite sur le PC. Les simulateurs sont des clones réservés (« Flick Capture iPhone », un iPad), jamais ceux de l'auteur.

| Tâche | Quoi | Comment | Attendu | Repli si ça ne marche pas |
|---|---|---|---|---|
| T1 | Zones de toucher et choix natifs | `swift test` (`TouchTargetTests`) ; build iOS ; simulateur iPhone, Settings › Subtitles, toucher une `SelectRow` ; comparer `FlickButton` `.sm` / `.iconSmall`, `Segmented`, rangées de la barre latérale | le menu système s'ouvre, valeur courante cochée, un choix la change ; mise en page identique à avant, mais le toucher répond à ~4 pt hors du dessin ; capture du menu ouvert | si la surcouche `Menu` avale le comportement VoiceOver / flèches de la rangée : retirer `.overlay` et mettre `Picker(...).pickerStyle(.menu)` en vue de fin. Segments de moins de 44 pt : le dernier voisin gagne (mineur reporté) |
| T2 | Boîtes de dialogue en feuille (iPhone) | `swift test` (`SheetDragTests`, 5) ; iPhone : Add a server, confirmation de suppression, code PIN ; iPad ; macOS et tvOS | feuille en bas pleine largeur, poignée 36×5, le verre passe sous l'indicateur d'accueil ; glisser la poignée de plus de 120 pt ou lancer à plus de 600 pt/s ferme, un court glissement revient ; **PIN (non fermable) suit ~15 % puis revient toujours** ; iPad : carte centrée, fermeture par le haut de 28 pt ; champ de texte normal ; macOS et tvOS inchangés ; trois captures | la feuille reprend la transition d'échelle et de flou de l'hôte : si elle fait étrange, lui donner `.move(edge: .bottom)` dans `DialogHost` |
| T3 | Retour par balayage | `swift test` (`BackSwipeTests`, 7) ; build iOS + macOS + tvOS ; iPhone : Home › un titre › une personne ou un genre, glisser depuis les 20 pt de gauche | la page suit le doigt, la précédente apparaît depuis −30 % (capture en plein geste) ; au-delà de ~35 % ou geste rapide : une seule page en arrière ; court et lent : revient (`Motion.panel`), même page, même défilement ; deux balayages rapides : deux pages, jamais plus ; page racine, dialogue ou lecteur ouverts : rien ; rangées horizontales défilent au-delà de 20 pt ; geste interrompu (Control Center) : revient ; Réduire les animations : retour immédiat ; iPad (barre latérale) : bande au bord gauche de la page, capture ; Flick Frame iPad pareil ; macOS (Échap, ⌘[, trackpad) et tvOS (Menu) inchangés | bande qui avale un toucher, geste qui ne suit pas, défilement vertical gêné : un toucher dans les 20 pt (bouton Back, première carte) doit répondre ; un défilement vertical ou une diagonale rapide dans la bande ne bouge ni ne ramène ; si le `ScrollView` de la page avale le glissement (aucun suivi) : dans `RouteStack`, `.simultaneousGesture(backGesture, …)` → `.highPriorityGesture(backGesture, including: canGoBack ? .all : .subviews)` puis revérifier tous les défilements verticaux ; sinon rétablir la bande de 20 pt en surcouche (perd la traversée des touchers). Un glissement vers la droite commencé dans la bande sur une rangée fait aussi défiler la rangée : juger |
| T4 | Tirer pour recharger | iPhone : tirer sur Home, une grille de bibliothèque, Favourites, la page d'un titre ; serveur éteint | le spinner apparaît, le contenu se recharge ; serveur éteint : la page garde son contenu et affiche un avis (titre : Notice rouge ; grille : Notice d'erreur ; Home et Favourites : Notice d'avertissement, rangées gardées) | `.refreshable` posé sur la vue externe doit atteindre le `ScrollView` de `ScreenScroll` par l'environnement ; sinon le poser dans `ScreenScroll`, sur son `ScrollView` (iOS seulement). Reporté : `refresh()` invalide le cache avant de lire, donc une visite hors ligne après un échec montre la page d'erreur |
| T5 | Lecteur au doigt | `swift test` (`TapSeekTests` 4, `MPVEngineTests.setFillSetsPanscan`, `AVPlayerEngineTests`) ; build iOS + macOS + tvOS (`FlickTVUITests` verts) ; iPhone, un titre en lecture | un toucher montre les commandes (~0,3 s : l'attente du double toucher) ; double toucher à droite : ondulation « +10 s » (vague blanche à 20 % sur le tiers), puis à nouveau à droite sous 600 ms : « +20 s », « +30 s » (un toucher seul montre seulement les commandes), puis **un seul** saut du total quand les touchers cessent (capture à « +30 s ») ; gauche : « −10 s » ; milieu : commandes seulement ; trois doubles touchers à droite 5 s avant la fin : s'arrête à la fin ; gauche vers 0:04 : arrive à 0 ; plus de 600 ms après : repart à 10 s ; tic léger par toucher compté (appareil) ; pincer vers l'extérieur sur un 2,39:1 (mpv et lecteur système) : remplit, bandes rognées (capture), vers l'intérieur : image entière ; Next Episode garde le remplissage ; salle Watch Together : une série +30 s envoie un seul saut ; boutons de transport sur 44 pt sans voler le toucher d'un voisin ; barre de lecture garde ses glissements et touchers (la couche tactile est sous les commandes) | — (cible : la couche tactile est sous les commandes ; si la barre ne répond plus, regarder l'ordre des couches de `PlayerScreen`). Reporté : l'ondulation affiche le total demandé même s'il est borné |
| T5 fix | Saut en attente à l'épisode suivant | lancer Next Episode (ou l'enchaînement automatique) juste après un double toucher à droite | le nouveau titre démarre où il doit, aucun +10 s ne le rattrape ; `PlayerModelTests.fillIsSentAgainAfterAReload` vert | — |
| T6 | Page d'un titre sur iPhone, aperçus, haptique | build iOS + macOS + tvOS (`FlickTVUITests` verts, `L10nTests` verts) ; iPhone portrait : un film, puis une série ; paysage ; iPad plein écran et en tiers d'écran | film : fond 16:9 sous la barre d'état fondu en bas ; titre ou logo, faits, serveurs ; Play / Resume pleine largeur ; rangée de boutons ronds (Start Over si *Resume = Ask* et commencé, Watch Together si disponible, Download si Flick Server lié, Watched, Favourite) ; synopsis sur 4 lignes, un toucher (ou More) l'ouvre ; distribution, More Like This, Media Info dessous ; tirer recharge encore (capture « fiche film ») ; série : sélecteur de saison, épisodes **en liste verticale** (vignette 16:9 de 128 pt avec la progression en bas, « S1 E3 », titre sur 2 lignes, durée, coche), toucher : page de l'épisode, appui long : `ItemMenu` (capture « fiche série ») ; paysage : page large (`DetailView` `wide`) ; iPad plein écran : page large ; iPad en tiers : `DetailPhone` ; appui long sur une carte d'affiche de Home : grand aperçu 2:3 au-dessus du menu (capture « aperçu d'une carte ») ; sur appareil : tic à un changement de valeur d'une `SelectRow` ou d'un `ToggleRow`, tap de réussite sur Favourite / Watched (boutons de la page, menu de carte et d'épisode) et à un téléchargement ajouté, **seulement si le résultat est bon** ; iPad + trackpad : la carte se soulève sous le pointeur ; Search sur iPhone : le clavier part dès qu'on fait défiler ; titres macOS et tvOS inchangés | aperçu vide : passer `.environment(\.imageLoader, loader)` à `CardPreview` ; soulèvement double (échelle de survol dessinée 1,04 + inclinaison + `.lift` du système) : retirer l'un des deux (reporté : mineur). Un épisode ne s'écrit pas « S1 · E3 » mais « S1 E3 » comme les cartes (voulu) |
| T7 | Menus, raccourcis, À propos, bulles d'aide (macOS) | `swift test` (`ShortcutsTests` 4, `L10nTests`) ; build macOS + iOS + tvOS (`FlickTVUITests` verts : tvOS n'a pas `.commands`) ; macOS, chaque touche du tableau : **⌘1** Home, **⌘2…⌘n** les entrées de la barre dans l'ordre (ni Settings ni Search), **⌘F** Search, **⌘[** Back, **Échap** inchangé, **⌘,** Settings (dans l'app, fenêtre active), **⌃⌘S** Toggle Sidebar, **⇧⌘F** Flick Frame, **Playback** avec un titre en lecture : Play/Pause (sans touche affichée), **⌘←** / **⌘→** ∓10 s, **⌘↑** / **⌘↓** volume ±10, **⇧⌘→** Next Episode, **⌥⌘P** Mini Player, sous-titres | ⌘1 : Home ; ⌘[ revient d'**une** page, grisé en haut de la pile et avec le lecteur ouvert (où le ⌘[ du lecteur le quitte encore) ; ⌘, ouvre Settings dans l'app ; ⌃⌘S replie la barre comme son bouton (animation, état conservé au relancement, grisé en Flick Frame) ; ⇧⌘F est sous View après le groupe de la barre ; ⌘↑ depuis le muet donne 10, la barre suit ; Next Episode grisé sans épisode suivant et pour un invité d'une salle ; sous-menu Subtitles : Off puis les flux, le courant coché, choisir change ; **Plan Review Focus 1** : dans une salle, ouvrir le chat dans le lecteur et taper : ⌘← / ⌘→ / ⌘↑ / ⌘↓ / ⇧⌘→ bougent le curseur du champ, la vidéo ne saute pas (Playback grisé pendant la saisie) ; pareil dans Search ; deux fenêtres : chaque entrée n'agit que sur la fenêtre de devant ; sous « Who's watching? » et au-dessus de la boîte de PIN : Go, Settings et Diagnostics grisés ; sous le lecteur : les entrées de Go grisées, ⌘F dans le chat d'une salle ne ferme pas la lecture ; App › About Flick : panneau standard, version, « Developed by Seoloon », « Published by Maxime CHEMIN », « Licences: Settings › Advanced » centré ; Help › Diagnostics ouvre Diagnostics ; survol d'un `FlickButton` à icône seule (barre du lecteur, Send du chat, boutons ronds de page) : bulle = son libellé, aucune bulle sur les boutons titrés ; l'état des menus suit en direct (Next Episode qui apparaît, lecteur qui s'ouvre ou se ferme, Flick Frame) ; captures : menu Go, menu Playback avec Subtitles ouvert, À propos, une bulle | un élément reste périmé : le corps de `Commands` ne suit pas l'observation d'`AppModel` : lire `app.frame` / `player.next` par un `@FocusedValue`. iPad avec clavier matériel : maintenir ⌘ montre Go / View / Playback (ni Mini Player ni About) ; la barre de menus d'iPadOS 26 montre les mêmes ; **⌘[ dans le lecteur le quitte encore** (si le Go › Back grisé l'avale : l'activer avec le lecteur ouvert et appeler `router.back()`) ; les touches de lecture agissent sur le lecteur plein écran (si elles restent grisées : `focusedSceneValue(\.playerModel)` du plein écran n'atteint pas la scène, le publier depuis `PlayerContent`) ; capture de la liste ⌘. Reportés : tenir ⌘↑ part de `snapshot.volume` et peut ne pas s'accumuler avant le rapport du moteur ; la ligne des licences est du texte simple (pas de lien, `adapted` dans `parity.md`) |
| Vague finale | Correctifs de `9358d7d` | Home et Favourites, serveur éteint ; page d'une série iPhone portrait ; macOS lecteur ouvert ; boutons titrés ; feuille | tirer sur Home / Favourites serveur éteint : rangées gardées et avis d'avertissement ; la page d'une série iPhone portrait liste ses épisodes en lignes (spinner pendant le chargement) ; macOS, lecteur ouvert : les entrées de Go sont grisées (⌘F compris) et ⌘F dans le chat d'une salle ne ferme pas la lecture ; tap de réussite seulement quand la bascule Favourite / Watched réussit ; macOS : un `FlickButton` titré n'a pas de bulle vide, un bouton à icône garde la sienne ; feuille : un glissement annulé (appel entrant, geste de bord) revient au repos | la feuille glissée sur `@GestureState` peut revenir en arrière **avant** de finir de se fermer sur un glissement qui ferme : si c'est visible, rétablir `@State drag` + `@GestureState dragging` qui remet à zéro dans `onChange` (modèle de `RouteStack`) |

### B3. Ensuite

1. Commits de correction de build (`fix(build): …`) sur `chantier-7-touch-mac`, poussés.
2. **Montrer toutes les captures `chantier7-…` à l'auteur** (menu ouvert, feuille, balayage de retour, ondulation « +30 s », remplissage, fiche film et série, aperçu de carte, menus Go et Playback, À propos, bulle, liste ⌘ de l'iPad) ; selon ses retours, ajuster les replis de B2.
3. **Avec son accord**, fusion dans `main` : la branche `chantier-7-touch-mac` contient le chantier 6, donc fusionner le chantier 6 puis le 7, ou le 7 seul (même résultat, fast-forward si possible ; commits signés ou non : voir §7). Puis `HANDOFF.md` §0.00 mis à jour (« compilé et fusionné »).
4. TestFlight **0.1.x** (build 6) **avec le feu vert de l'auteur** : `CURRENT_PROJECT_VERSION` = 6 (et `MARKETING_VERSION` 0.1.1 s'il le veut), tag `v0.1.x` sur le commit envoyé. Jamais de 1.0 sans décision de l'auteur.
5. **Ensuite seulement** : l'étape 2 de la vitrine (`-FlickShowcase`, B4) puis ses captures, refaites après les chantiers 6 et 7 : `docs/superpowers/specs/2026-11-28-showcase-media-and-screenshots.md`.

### B4. Vitrine, étape 2 : `-FlickShowcase <dossier>` (écrit sur le PC le 2026-11-29, non compilé)

Branche **`showcase-catalog`**, partie de `chantier-7-touch-mac` (`94fe4a9`) : `2905b98` puis le correctif de relecture `95f1825`. Tout est `#if DEBUG`. Sans le drapeau, chaque démo garde exactement ses données (les tests d'interface tvOS en dépendent).

| # | Quoi | Comment | Attendu | Repli |
|---|---|---|---|---|
| S2-1 | Tests | `swift test --filter ShowcaseCatalogTests` (7), puis tout `swift test` et les trois SDK en Debug et Release | verts ; la Release ne voit pas `ShowcaseCatalog` | — |
| S2-2 | tvOS inchangé | `FlickTVUITests` sans le drapeau | verts | — |
| S2-3 | Chemin du dossier | simulateurs : chemin **absolu** (`$PWD/.superpowers/showcase`) ; macOS : relatif depuis la racine du dépôt | un mauvais dossier écrit `showcase … unusable, the demos keep their sample` (catégorie `demo`) et montre la démo habituelle | sandbox macOS qui refuse le dossier : copier `.superpowers/showcase` dans le conteneur de l'app |
| S2-4 | Chaque écran, `-FlickNoIntro -FlickShowcase <abs>` | `-FlickDemo` (Home : 4 rangées, carrousel Sintel / Tears of Steel / Wing It! / Cosmos Laundromat, **fonds et vignettes ≠ affiches**) ; `-FlickDemoDetail` (Tears of Steel, Resume, Ian Hubert réalisateur, serveur « Studio ») ; `-FlickDemoSeries` (Caminandes, 3 épisodes **avec images**, repli sur celles de la série) ; `-FlickDemoLibraries` / `-FlickDemoMovies` / `-FlickDemoGrid` ; `-FlickDemoSearch` / `-FlickDemoSearchResults` / `-FlickDemoGenre` ; `-FlickDemoFavorites` ; `-FlickDemoPlayer -FlickDemoPlayerAt 300` (joue `video/sintel.mkv` sous le nom « Sintel ») ; `-FlickDemoWatch` (salle sur Tears of Steel, Alex / Sam / Kids) ; `-FlickDemoDownloads` (pas sur TV) ; `-FlickDemoProfiles`, `-FlickDemoPin` | les films Blender et leurs vraies images partout ; aucun « Arrival », « Seoflix » ou nom de la démo d'origine | lecteur : la sonde AVFoundation ne lit pas le MKV ; la démo décrit alors le film d'après le catalogue (sans flux) et mpv l'ouvre. Si le menu Audio / Subtitles n'affiche que « Off » : `ffmpeg -i video/sintel.mkv -map 0:v -map 0:a -map 0:s -c:v copy -c:a copy -c:s mov_text -tag:v hvc1 video/sintel.mp4`, puis `"video": "video/sintel.mp4"` dans `catalog.json` |
| S2-5 | Restent sur la démo d'origine (hors matrice) | page d'une personne, `-FlickDemoPerson`, `-FlickDemoAdmin`, `-FlickDemoPlayerSeries`, `-FlickDemoComponents` | ne pas les capturer pour la vitrine | — |

Détail : `.superpowers/sdd/showcase-step-2/mac-steps.md` n'existe que sur le PC ; tout ce qu'il dit est ici. Ensuite : étape 3 de la spec (captures), sur les simulateurs réservés.

### B5. Retours de l'auteur sur tvOS / Mac (écrit sur le PC le 2026-11-29, non compilé)

Sur `main`, après `6dcdf2d` (le même correctif est aussi sur `showcase-catalog`, `1ecf002`, branche déjà fusionnée : ne plus y travailler). L'auteur ne pouvait pas ajouter de serveur ; il fera le retour sur le lecteur ensuite.

| # | Retour | Correctif | Vérifier |
|---|---|---|---|
| R1 | macOS : un clic à 1 mm d'un champ ferme le dialogue | `FlickDialog` : `contentShape` sur la carte (et la feuille iPhone) ; le fond n'attrape plus les clics tombés entre deux champs | clic partout dans la carte : reste ouverte ; clic hors de la carte : se ferme |
| R2 | tvOS : la croix du dialogue Plex est inatteignable | la rangée titre + croix est une `focusSection` pleine largeur : « haut » depuis « Get a new code » y arrive | Plex (code + QR) et Jellyfin : haut → croix |
| R3 | champ de texte doublé d'une bulle blanche interne | tvOS : le champ système seul (plus de fond ni de bordure à nous) ; ailleurs `.focusEffectDisabled()` | tvOS : une seule bulle, au repos et au focus ; macOS : plus d'anneau bleu dans la bordure blanche |
| R4 | Réglages tvOS : « gauche » sur une ligne à choix (< Forced only >) part dans la colonne des sections | `ArrowsHeldKey` : tant qu'une ligne à flèches (choix, curseur) a le focus, la colonne est `.disabled` ; gauche change la valeur. On sort par haut / bas vers une autre ligne, ou Menu | gauche et droite changent la valeur ; depuis une ligne interrupteur, gauche va bien à la colonne. Si `transformPreference` dans le `ButtonStyle` ne remonte pas, la poser sur `RowShell` avec `@FocusState` |
| R5 | boutons coupés sur les côtés (colonne des sections) | marge de 8 pt dans le `ScrollView` de la colonne (et -8 dehors) ; idem 12 pt dans le panneau du salon Watch ; `scrollClipDisabled` sur les filtres de la grille quand ils défilent | captures : colonne Réglages, panneau du salon, grille étroite. **Demander à l'auteur les autres endroits coupés** (il pense que ce n'est pas que les réglages) |
| R6 | simulateur tvOS : un clic de souris sur le clavier à l'écran ferme le champ | rien dans le code (le clavier tvOS est celui du système) : la souris n'est pas une télécommande | taper au clavier du Mac (clavier matériel du simulateur) ou flèches + Entrée ; sur une vraie Apple TV, la télécommande |
| R7 | tvOS : « bas » depuis la roue crantée n'entrait plus dans la colonne (régression de R4 : la ligne sous la roue est une ligne à choix, la colonne devenait `.disabled` avant d'avoir reçu le focus) | `enteringFromBar` : la colonne reste atteignable pendant l'entrée depuis la barre (jusqu'à ce qu'elle ait le focus, 1 s au plus) | bas depuis la roue → section ouverte de la colonne, dans Appearance, Subtitles, Audio ; puis R4 toujours vrai |
| R8 | tvOS : texte blanc sur le plateau clair du champ sélectionné | texte noir quand le champ a le focus, blanc sinon ; indication grise dans les deux cas | contraste lisible, au repos et sélectionné |
| R9 | tvOS : portrait d'acteur sélectionné dans un carré arrondi | `CastRow` dessine son focus (anneau blanc, ombre, ×1.12) au lieu de l'effet système, qui posait un plateau carré autour du rond | fiche d'un film, rangée Cast : sélection ronde |
| R10 | tvOS : onglet Playback du lecteur inatteignable | les onglets s'étiraient chacun sur un quart du panneau (le soulignement prenait toute la place) : `.fixedSize()` ; le contenu est une `focusSection` pleine largeur | « bas » depuis chaque onglet atteint ses lignes |
| R11 | tvOS : panneau Audio du lecteur à l'étroit, lignes coupées | pistes et Volume Boost côte à côte (la liste garde toute la hauteur) ; marge de 12 pt autour des listes (`CappedScroll`) | toutes les pistes visibles sans défiler s'il y en a peu ; aucune ligne sélectionnée coupée (Audio, Subtitles, pages de Playback) |
| R12 | tvOS : Lecture, ±10 s et volume inatteignables depuis la jauge | « haut » sur la jauge donne le focus à Lecture / Pause (`PlayerKeyResult.focusTransport`), sans attendre le moteur de focus ; Skip / Up Next gardent la priorité. Plus de barre de volume sur TV (Volume Boost reste dans Audio) | `testTransportIsReachableFromTheTimeline` ; à la main : haut → Play, gauche / droite le long des boutons, bas → jauge |
| R13 | tvOS : « haut » sur les onglets du panneau le fermait | seul Retour le ferme | `testInfoPanelOpensFromTheTimeline` (étendu) |
| R14 | aucun réglage de décalage audio / sous-titres | `DelayRow` : Audio delay (onglet Audio, à côté de Volume Boost) et Subtitle delay (onglet Subtitles), ±10 s par 0,1 s, mpv seulement ; menu macOS / iOS aussi ; renvoyés à chaque chargement | tests `delaysAreClampedAndSentAgainAfterAReload`, `playerMenuDelaysReadSignedTenths` ; à l'oreille sur un vrai film. Gauche sur un curseur du panneau baisse la valeur (la liste de gauche est hors d'atteinte tant qu'il a le focus) |
| R15 | tvOS : le carrousel de Home ne défile jamais quand on le regarde | le focus ne le met plus en pause sur TV (le pointeur, si, sur Mac / iPad) ; `-FlickShowcase` le fige toujours pour les captures | Home ouvert, focus sur Play : il passe au suivant après 9 s ; sans `-FlickShowcase` |
| R16 | Réglages tvOS : « bas » depuis une ligne à choix renvoyait dans la colonne (rien sous elle n'était atteignable) | cause supposée : la colonne passait `.disabled` dans la même mise à jour que le départ du focus, donc `remembersRemoteFocus` la croyait hors d'atteinte avec le focus, et le reprenait à la réactivation. `\.heldAside` : désactivée pour les flèches n'est pas « hors d'atteinte » | Subtitles : de « Default subtitles », bas passe aux lignes suivantes. Si ça saute encore à la colonne : regarder `tvEntersOnFirst` (`defaultFocus` `.userInitiated`) réévalué à la réactivation |
| R17 | lecteur tvOS : de Play, gauche / droite renvoyaient sur la jauge | `onChange(of: focus)` remettait la jauge dès que le focus était `nil`, ce qui sur tvOS veut dire « un bouton sans étiquette » (±10 s, la roue) : réservé à macOS / iPad | `testTransportIsReachableFromTheTimeline` |
| R18 | panneau du lecteur : « haut » depuis Volume Boost arrivait sur l'onglet Playback (au-dessus) | en arrivant du contenu sur un autre onglet que l'ouvert, le focus va à l'onglet ouvert ; le long des onglets, rien ne change | Audio : haut depuis Volume Boost → Audio |
| R19 | barre du lecteur tvOS trop vide | une seule ligne au-dessus de la jauge : titre à gauche, ±10 s / Play au centre, « Ends at » et la roue à droite | capture : plus de ligne vide sous le titre ; un titre long se tronque avant les boutons |
| R20 | panneau du lecteur, Playback : la page remplaçait la liste | la liste reste à gauche, la page s'ouvre à droite (sélection, puis droite dans la page) ; Retour ferme la page et rend le focus à sa ligne | `testPlaybackInfoScrollsWithTheRemote` (adapté) ; Display resolution / Network limit : le focus va au choix coché |
| R21 | Réglages : bas depuis la roue n'arrive parfois pas dans la colonne | le focus est demandé une mise à jour plus tard, puis redemandé 150 ms après s'il n'a pas pris (la ligne sous la roue désactivait la colonne dans la même mise à jour) | 10 fois de suite : roue → bas → section ouverte |
| R22 | panneau du lecteur : en remontant, l'onglet du dessus s'allumait un instant avant l'onglet ouvert (R18 déplaçait le focus après coup) | depuis le contenu, les autres onglets sont `.disabled` : « haut » n'atteint que l'onglet ouvert ; sur les onglets, tous redeviennent atteignables | Audio : d'une piste ou de Volume Boost, haut → Audio sans clignement ; gauche / droite le long des onglets |
| R23 | Réglages : bas depuis la roue n'arrivait plus du tout dans la colonne | supposé : `enteringFromBar` retombait dès que la colonne avait le focus, alors que la ligne sous la roue tenait encore les flèches : la colonne se redésactivait et rejetait le focus. La colonne n'est plus tenue tant qu'elle a le focus (`columnHeld`) | roue → bas, 10 fois, dans Appearance, Subtitles, Audio. Reste visible : la ligne sous la roue s'allume un instant avant la colonne (conçu ainsi depuis `fb8cdcd`) |
| R24 | tvOS : les profils du sélecteur avaient un cadre carré, l'anneau blanc et l'anneau de chargement coupés aux coins | le sélecteur dessine son propre focus comme les acteurs (agrandi, ombre, anneau), sans l'effet natif qui posait un plateau carré | sélecteur de profils : focus rond, anneau entier ; choisir un profil : l'anneau de chargement n'est pas coupé |
| R25 | macOS : la fenêtre repassait en ultrawide en revenant sur Home | le squelette de chargement de Home (7 vignettes de 320 pt côte à côte) imposait ~2 500 pt de largeur minimale ; sa rangée déborde maintenant (rognée) au lieu d'agrandir la fenêtre. Sans doute aussi la cause de la fenêtre à 2 744 pt de TestFlight 1.0 (3) | réduire la fenêtre, changer d'onglet, revenir sur Home (et relancer l'app) : la taille ne bouge plus |
| R26 | lecteur, panneaux Watch room et Chat : minuscules sur macOS (un bouton à peine visible), beaucoup de vide sur tvOS | la gestion de la room prend la hauteur de ses lignes (`CappedScroll`, plafond 50 % de l'écran) ; les messages du chat ont une hauteur fixe (macOS / iOS : 288 pt au plus ; tvOS : toute la hauteur moins l'en-tête et la saisie). tvOS : le panneau est en haut à droite, à la taille de son contenu | macOS : ouvrir Watch room (hôte et invité) et Chat, tout est visible ; tvOS : Watch room n'a plus de vide dessous, Chat remplit la hauteur ; la page Watch (hors lecteur) n'a pas changé |
| R27 | iPad (TestFlight 0.1.0 (7), iPad8,7, iPadOS 26.7.3) : crash au lancement, exception de `_UIMenuBuilder` (doublon) pendant la construction de la barre de menus | supposé : deux raccourcis existaient déjà dans les menus système d'iPadOS 26, ⌘F (Édition › Rechercher) pour Search et ⌃⌘S (Présentation › Afficher la barre latérale) pour Toggle Sidebar. Ils ne restent que sur macOS | simulateur iPad sous iPadOS 26 : l'app se lance, la barre de menus (glisser du haut ou ⌘ maintenu) montre Go et Playback. Si ça plante encore : retirer `.commands { FlickCommands() }` de la branche iOS de `FlickApp.swift` et rapporter le message de l'exception (console Xcode) |
| R28 | tvOS (TestFlight 0.1.0 (8)) : un film lancé, plus aucune touche ne répond (Play/Pause, glisser, clic) ; seul Menu ferme le lecteur | supposé : commandes cachées, la barre était `.allowsHitTesting(false)`, donc inatteignable par le focus ; quand un Skip (intro, préroll) ou Up Next qui avait le focus disparaît (Skip expiré après 12 s, commandes cachées), plus rien n'a le focus dans le lecteur et `onMoveCommand` / `onPlayPauseCommand` ne reçoivent rien. La barre cachée n'a plus `allowsHitTesting` sur tvOS (pas de toucher) | `-FlickDemoPlayerSeries` avec un média de **plus de 20 s** (intro 2 → 14 s) : ne toucher à rien, Skip Intro apparaît, les commandes se cachent, Skip disparaît vers 14 s ; puis clic → pause, gauche → −10 s. Pareil avec un préroll. Si c'est encore mort : `opacity(0)` bloque aussi le focus, le dire (repli : `model.poke()` quand Skip part, commandes cachées). `testTransportIsReachableFromTheTimeline` et `testInfoPanelOpensFromTheTimeline` verts |
| R29 | tvOS : un Skip ou Up Next qui apparaît prend le focus même avec un panneau ouvert (Info, Episodes, salle) | `TakesRemoteFocus(held:)` : il se montre sans prendre le focus tant qu'un panneau est ouvert | `-FlickDemoPlayerSeries`, panneau Info ouvert à 1 s : à 2 s Skip Intro apparaît, le focus reste dans le panneau |
| R30 | tvOS, Home : le focus saute de Play quand le carrousel passe d'un film à une série | un seul bouton (Play / Resume / View) dont le texte et l'action changent, au lieu de deux qui s'échangent | Home, focus sur Play, attendre le passage film → série (9 s) ou gauche / droite : le focus reste sur le bouton, sans flash |
| R31 | tvOS (TestFlight 0.1.0 (9)) : la télécommande meurt encore dans le lecteur, « en rapport avec Skip / Up Next » (R28 ne suffisait pas) | **corrigé et testé sur le Mac le 2026-12-10.** Cause vue par journal : quand un Skip ou Up Next qui a le focus s'en va (Skip expiré après 12 s, commandes cachées), `focus = .timeline` ne fait rien, car tvOS ne donne pas le focus à une vue à `opacity(0)` (la barre cachée). Le focus reste sur le bouton parti. `TakesRemoteFocus(show:)` montre d'abord les commandes (`model.poke()`), puis donne le focus à la barre tout de suite et encore après un tour ; View Credits fait de même. Effet visible : les commandes réapparaissent ~3,5 s quand Skip expire | `testRemoteStillWorksAfterSkipIntroGoes` (échouait, passe), `…AfterSkipIntroIsPressed`, `…AfterTheControlsHide`, `…AroundUpNext`, avec `TEST_RUNNER_FLICK_UITEST_LONG_MEDIA=<film de plusieurs minutes>` (`.superpowers/showcase/video/sintel.mp4`). À la vraie télécommande : laisser Skip Intro expirer, puis Play/Pause et bas |
| R32 | toutes plateformes, Jellyfin : la rangée des épisodes d'une série tourne sans fin, dès la première ouverture, et rouvrir ne change rien | **corrigé et testé sur le Mac le 2026-12-10.** `DetailModel.episodesBySeason` et `failedSeasons` étaient `@ObservationIgnored` : leur arrivée ne redessinait pas `EpisodeList` (qui ne lit pas `childrenLoaded` quand il y a des saisons). Ils sont observés | `episodesArrivingOrFailingRedrawTheRow` (échouait, passe) ; à l'œil sur un vrai serveur : ouvrir une série, changer de saison, couper le serveur puis Try again |

### B6. Audit de performance « lossless » (écrit sur le PC le 2026-11-30, non compilé)

Sur `main`, non commité au départ. 64 fichiers, ~1 000 lignes, écrits sans compilateur : **compiler d'abord** les trois SDK, puis `swift test` (nouveaux tests : `ArtworkDecoderTests`, `ProviderLookupTests`, `PeopleServiceSharingTests`, `IdleWorkTests`, et des cas ajoutés à `ImageLoaderTests`, `MetadataCacheTests`, `PlayerModelTests`, `PlayerSessionTests`, `MPVOptionsTests`, `TimelineTests`, `TopShelfWriterTests`, `WatchHubTests`, `AppModelTests`, `SettingsTests`, `ProfileSwitchFlowTests`), puis `FlickTVUITests`. **GRDB est retiré** : SwiftPM doit réécrire les deux `Package.resolved` (leur `originHash` est périmé) ; `MetadataCache` passe sur `import SQLite3`. Si une ligne casse, corriger sans changer le comportement ; si le correctif n'est pas sûr, revenir la ligne en arrière (`git checkout -- <fichier>`) et le noter.

| # | Changement | Vérifier |
|---|---|---|
| P1 | cache d'images borné comme le réglage le promet : `ImageCache.enforceLimit` toutes les 50 écritures et au lancement (`AppModel.trimCaches`) ; le cache des fiches n'est jamais purgé (hors ligne) | dossier artwork sous le budget après une longue navigation ; Home pas ralenti au lancement |
| P2 | affiches décodées à la largeur de leur taille (`ArtworkDecoder.decode(_:maxWidth:)`) : une `.card` 360 × 540, plus 240 × 360 | affiches nettes en grille sur iPhone / Retina (avant / après) |
| P3 | `ImageLoader` : le dernier qui attend une image et abandonne annule son téléchargement | défiler vite une grande bibliothèque : les cartes visibles arrivent vite ; aucune image qui reste vide après retour |
| P4 | cache mémoire des images décodées (`DecodedArtwork`, 100 Mo, 64 Mo sur TV) ; un succès s'affiche sans flou ni fondu | revenir sur une grille : cartes instantanées ; premier chargement : fondu inchangé ; mémoire stable sur Apple TV |
| P5 | `ImageCache.get` `nonisolated` (lectures disque en parallèle) | rien à voir, compile |
| P6 | genres mis en cache 60 s par serveur (Jellyfin, Plex ; sections Plex en parallèle) | Search › Discover sur Jellyfin et Plex : tuiles identiques, une seule requête de genres |
| P7 | un seul `ISO8601DateFormatter` | dates Jellyfin (ajouté le, vu le) identiques |
| P8 | `items()` Jellyfin sans Overview / Taglines / Genres / Studios | grilles, Favoris, tuiles de genre identiques ; la fiche garde résumé, slogan, genres |
| P9 | grille : ensemble anti-doublons gardé d'une page à l'autre | 20 000 titres sans doublon ; tri / filtre repartent de zéro |
| P10 | `MetadataCache.invalidate(_:)` exact (l'ancien préfixe effaçait aussi `item:123` pour `item:12`) | `invalidatingAKeyLeavesItsLookalikes` |
| P11 | GRDB retiré, `MetadataCache` en SQLite système, même fichier et même table | un `cache.sqlite` existant (TestFlight 8) relu sans perte, hors ligne une fiche déjà ouverte s'affiche ; Réglages › Licences sans GRDB |
| P12 | Plex : épisode suivant / précédent par la saison, `allLeaves` seulement en bord de saison ; Jellyfin : `Items?Ids=` pour l'id de série | Plex en milieu, début et fin de saison ; Jellyfin : Up Next identique |
| P13 | page d'une personne : une seule requête `person` | `aPersonPageAsksTheServerOnce` |
| P14 | lecteur : `durationMs` observé ; « Ends at » et volume en sous-vues ; la surface n'est plus replacée à chaque rapport | en lecture, commandes cachées puis visibles : Ends at, volume, Up Next, Skip à jour ; Instruments (SwiftUI) : `PlayerContent` ~1 fois/s au lieu de 4 à 8 |
| P15 | position tampon (buffered) envoyée avec la position (un seul changement d'instantané) pendant la lecture, tout de suite en pause | barre grise qui avance en lecture et en pause |
| P16 | glissement de la tête : clé sans la position en lecture, compteur `seeks` ; `TimelineView` à 4 i/s en lecture au-delà de 15 min, pleine cadence en scrub, glissement ou titre plus court ; `SpringFollower.maxGap` 0,1 → 0,3 | ±10 s, glisser la barre, seek d'une salle : la tête glisse ; film long : pas de saccade ; clip court fluide |
| P17 | Now Playing ne se réveille que si position / durée changent | écran verrouillé / Centre de contrôle : position juste après un seek |
| P18 | quitter pendant le chargement annule le démarrage (pas dans une salle, pas une fois la session lancée) | Retour pendant le spinner : aucun toast d'erreur ; dans une salle, comportement d'avant |
| P19 | langue originale cherchée en parallèle des infos de lecture | piste audio par défaut (langue originale) inchangée, démarrage plus rapide sur serveur distant |
| P20 | mpv : source déjà sous la limite d'affichage → `videotoolbox` sans filtre (sauf entrelacé ou taille inconnue) | limite 1080p, source 1080p : Technical Details `hwdec=videotoolbox`, vf vide ; source 4K : `videotoolbox-copy` + scale ; changer la limite en lecture ne bascule pas à tort |
| P21 | route PiP recalculée seulement si pistes, phase, titre ou décision changent | bouton PiP (iOS) juste après un changement de piste / sous-titres |
| P22 | réglages enregistrés 300 ms après le dernier changement ; `flushSettings` avant changement de profil, découverte, en quittant, en arrière-plan | glisser un curseur puis changer de profil aussitôt : la valeur reste au premier ; quitter dans les 300 ms la garde |
| P23 | polices de sous-titres enregistrées en tâche de fond | Réglages › Subtitles : l'aperçu dessine Inter / Roboto / Montserrat / Poppins |
| P24 | `WatchHub.roomOpen` pour la barre | onglet Watch qui apparaît / disparaît en entrant / sortant d'une salle |
| P25 | carrousel en pause sous le lecteur, réveil 250 ms en pause | pas de défilement pendant un film (iOS / tvOS), reprise à la fermeture, progression fluide |
| P26 | fiche : boutons Watch Together et Download en sous-vues | ordre, focus tvOS, VoiceOver identiques ; progression qui avance pendant un téléchargement |
| P27 | fond ambiant : un seul `CIContext` ; palette en cache passée par l'attente de 180 ms (sauf premier titre) | le fond s'allume tout de suite sur le premier titre, ne clignote plus en balayant une rangée déjà vue |
| P28 | `onScreen` : spinner, squelette, placeholder arrêtés sur les pages cachées | ils tournent sur la page visible, reprennent après Retour ; glisser-retour iPhone : la page dessous anime ; focus tvOS inchangé |
| P29 | logos SVG parsés une fois | logos Jellyfin, Plex, TMDB identiques |
| P30 | pointeur : plus d'écriture d'état par mouvement ; une seule tâche pour cacher le curseur | Flick Frame macOS : curseur caché 2,5 s après le dernier mouvement, revient au suivant ; la souris cache le focus spatial |
| P31 | `OfflineWatcher` en pause app cachée / en arrière-plan, vérifie aussitôt au retour | revenir dans l'app hors ligne : bandeau hors ligne réévalué tout de suite |
| P32 | Top Shelf : pas de réencodage ni de réécriture sans changement (inactif aujourd'hui) | `anUnchangedShelfIsNotWrittenAgain` |

Non fait (pas « lossless ») : flou du hero, ombre des cartes, fond en dégradé, Home en chargement paresseux, `vid=no` sur Mac fenêtre réduite (à-coup au retour), lecture paresseuse de la clé TMDB.

---


## C. Passage PC du 2026-11-28 au soir (finitions avant sortie)

> **Fait le 2026-11-28 au soir sur le Mac** (détail : `HANDOFF.md` §0.0, « Sur le Mac ») :
> C1 entier (le paquet et les trois SDK ont compilé **du premier coup**, 1 112 tests verts, Debug et Release sans avertissement nouveau, catalogue de textes complété à la main : `xcstringstool sync` depuis une compilation macOS **supprime** les textes propres à iOS / tvOS, ne garder que les ajouts) ;
> C2 entier (23 tests d'interface tvOS verts) ; C3 en partie (voir HANDOFF) ; version passée à **0.1.0 (5)** à la demande de l'auteur.
> TestFlight 0.1.0 (5) envoyé avec le feu vert de l'auteur, tag `v0.1.0` posé. Reste : C3 #4 à #10 interactifs, confiés à l'auteur sur ses appareils (`HANDOFF.md` §0.00). **Partie C terminée** : le prochain retour du PC écrira sa propre partie en tête de ce fichier.

> Écrit sur le PC (Windows, **sans Xcode : rien n'a été compilé ni lancé**). Tout est sur `main`.
> Relu par lecture seule (deux audits et une relecture du diff), mais attends-toi à quelques
> erreurs de compilation. Méthode : comme §2 plus bas (erreurs une par une, sans changer
> l'intention ; si un test échoue, soupçonner d'abord le test). Contexte : `HANDOFF.md` §0.

### C1. Compiler, tester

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

### C2. Tests d'interface tvOS

Commande du §3 plus bas. `testSettingsAreReachableFromTheirTab` est **durci** : « bas » depuis la roue crantée doit maintenant arriver **sur la section ouverte de la colonne** (« Appearance »). S'il échoue, la correction de `SettingsView.swift` (`SectionListFocus` posé aussi sur tout l'écran) ne suffit pas : essayer `.prefersDefaultFocus` sur la section ouverte dans un `focusScope`, ou revenir à l'ancienne assertion et le noter.
Ajouter un test pour Settings › Flick Server › Connection (champ du lien, Connect, Test Connection atteints à la télécommande) : c'était l'écran vide.

### C3. Vérifier à l'œil (simulateurs réservés, captures à montrer à l'auteur)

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

### C4. Ensuite

1. Commits de correction de build (`fix(build): …`), push.
2. TestFlight **0.1.0 (5)** **avec le feu vert de l'auteur** (`MARKETING_VERSION` = 0.1.0, `CURRENT_PROJECT_VERSION` = 5 : faits), puis tag `v0.1.0` sur le commit envoyé, pour qu'il voie ce passage sur ses appareils.
3. **Chantier 6** (design tvOS dédié) puis **chantier 7** (iPhone / iPad au doigt, conventions macOS) : specs et plans dans `docs/superpowers/{specs,plans}/2026-11-28-chantier-{6-tvos,7-touch-mac}.md`. Décidés par l'auteur **avant la v1**. Exécution sur le Mac, captures à chaque tâche.
4. **Captures pour la vitrine**, après les chantiers 6 et 7 (sinon elles seraient à refaire) : `docs/superpowers/specs/2026-11-28-showcase-media-and-screenshots.md`. Montrer les captures à l'auteur avant de les donner à Claude Design.

---

## D. Guide précédent (chantiers 4 et 5, fait le 2026-11-28 sur le Mac)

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
