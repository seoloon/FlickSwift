# Registre de parité desktop → Apple

Ce registre liste **chaque** élément du desktop (`DESK/` = dépôt `flick_desktop`) : commande Tauri, écran, composant `components/tv`, ligne de réglage, cas limite documenté, fichier de tests. Il garantit qu'aucune fonctionnalité n'est perdue (spec §6).

**Colonnes.** `Desktop` : chemin sous `DESK/`. `Élément` : nom tel qu'il apparaît dans le desktop (en anglais). `Chantier` : 1 Socle, 2 Lecteur, 3 Profils / favoris / personnes, 4 Flick Frame, 5 Flick Server. `Statut` : `todo`, `ported`, `adapted (raison)` ou `dropped (raison)`. `Swift` : chemin du code correspondant, rempli quand l'élément n'est plus `todo` (`—` pour `dropped`).

**Règles.** Chaque chantier remplit d'abord sa part en lisant le code desktop, puis fait passer ses lignes de `todo` à `ported` / `adapted` / `dropped`. Un chantier ne se clôt qu'avec zéro `todo` dans sa part. Les lignes `adapted` et `dropped` reprennent les décisions de la spec §5 ; toute nouvelle décision de ce genre s'ajoute ici avec sa raison.

**Vérification du nombre de commandes.** Le desktop enregistre 99 commandes Tauri (`generate_handler!` de `DESK/app/src/main.rs`). Le décompte exact est `grep -rc "^#\[tauri::command" DESK/app/src` (somme = 99) : il compte aussi la forme `#[tauri::command(async)]`, que `#\[tauri::command\]` seul ne voit pas (63, dont une ligne de commentaire dans `commands/mod.rs`).

**Tests.** Le décompte des tests Rust (`#[test]` / `#[tokio::test]`) donne 366 sur 78 fichiers, dont 57 dans `crates/cast`, supprimé avec Chromecast et la pile AirPlay maison (309 hors cast). Réglé à la clôture du chantier 1 : le chiffre de 353 de la spec date d'un état plus ancien du desktop ; ce registre suit le décompte mesuré, 366. Les tests TS sont 47 sur 10 fichiers.

## Commandes Tauri (99)

Une ligne par commande enregistrée dans `generate_handler!`. Le client Swift n'a pas de couche IPC : chaque ligne devient une API du paquet Swift qui porte la logique (spec §4.4), et la colonne `Swift` pointe vers elle.

| Desktop | Élément | Chantier | Statut | Swift |
|---|---|---|---|---|
| `DESK/app/src/commands/servers.rs` | `servers_list` | 1 | ported | `Packages/FlickKit/Sources/FlickCatalog/ServerRegistry.swift`, `Packages/FlickKit/Tests/FlickCatalogTests/ServerRegistryTests.swift` (`entries`; the `all` filter and active-profile members: chantier 3) |
| `DESK/app/src/commands/servers.rs` | `server_status` | 1 | ported | `Packages/FlickKit/Sources/FlickCatalog/ServerRegistry.swift`, `Packages/FlickKit/Tests/FlickCatalogTests/ServerRegistryTests.swift` (`refreshStatus`) |
| `DESK/app/src/commands/servers.rs` | `server_remove` | 1 | ported | `Packages/FlickKit/Sources/FlickCatalog/ServerRegistry.swift`, `Packages/FlickKit/Tests/FlickCatalogTests/ServerRegistryTests.swift` (`remove`; profile cleanup: chantier 3) |
| `DESK/app/src/commands/servers.rs` | `server_set_enabled` | 1 | ported | `Packages/FlickKit/Sources/FlickCatalog/ServerRegistry.swift`, `Packages/FlickKit/Tests/FlickCatalogTests/ServerRegistryTests.swift` (`setEnabled`) |
| `DESK/app/src/commands/servers.rs` | `jellyfin_probe` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Servers/`, `Packages/FlickKit/Tests/FlickUITests/AddJellyfinFlowTests.swift` (`AddJellyfinModel`; Quick Connect every 3 s, Plex PIN every 2.5 s, as the desktop) |
| `DESK/app/src/commands/servers.rs` | `jellyfin_login` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Servers/`, `Packages/FlickKit/Tests/FlickUITests/AddJellyfinFlowTests.swift` (`AddJellyfinModel`; Quick Connect every 3 s, Plex PIN every 2.5 s, as the desktop) |
| `DESK/app/src/commands/servers.rs` | `jellyfin_quick_connect_start` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Servers/`, `Packages/FlickKit/Tests/FlickUITests/AddJellyfinFlowTests.swift` (`AddJellyfinModel`; Quick Connect every 3 s, Plex PIN every 2.5 s, as the desktop) |
| `DESK/app/src/commands/servers.rs` | `jellyfin_quick_connect_poll` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Servers/`, `Packages/FlickKit/Tests/FlickUITests/AddJellyfinFlowTests.swift` (`AddJellyfinModel`; Quick Connect every 3 s, Plex PIN every 2.5 s, as the desktop) |
| `DESK/app/src/commands/servers.rs` | `plex_pin_start` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Servers/AddPlexFlow.swift`, `Packages/FlickKit/Tests/FlickUITests/AddPlexFlowTests.swift` (`AddPlexModel`) |
| `DESK/app/src/commands/servers.rs` | `plex_pin_poll` | 1 | ported | `Packages/FlickKit/Sources/FlickCatalog/ServerRegistry.swift`, `Packages/FlickKit/Tests/FlickCatalogTests/ServerRegistryTests.swift` (`pollPlexPin`) |
| `DESK/app/src/commands/servers.rs` | `plex_add_servers` | 1 | ported | `Packages/FlickKit/Sources/FlickCatalog/ServerRegistry.swift`, `Packages/FlickKit/Tests/FlickCatalogTests/ServerRegistryTests.swift` (`addPlexServers`; Plex Home member PIN gating and `homeMember` registration: todo chantier 3) |
| `DESK/app/src/commands/profiles.rs` | `profiles_state` | 3 | todo |  |
| `DESK/app/src/commands/profiles.rs` | `profiles_discover` | 3 | todo |  |
| `DESK/app/src/commands/profiles.rs` | `profiles_configure` | 3 | todo |  |
| `DESK/app/src/commands/profiles.rs` | `profile_check_pin` | 3 | todo |  |
| `DESK/app/src/commands/profiles.rs` | `profile_switch` | 3 | todo |  |
| `DESK/app/src/commands/profiles.rs` | `profile_create` | 3 | todo |  |
| `DESK/app/src/commands/profiles.rs` | `profile_update` | 3 | todo |  |
| `DESK/app/src/commands/profiles.rs` | `profile_set_pin` | 3 | todo |  |
| `DESK/app/src/commands/profiles.rs` | `profile_detach` | 3 | todo |  |
| `DESK/app/src/commands/profiles.rs` | `profile_merge` | 3 | todo |  |
| `DESK/app/src/commands/profiles.rs` | `profile_unmerge` | 3 | todo |  |
| `DESK/app/src/commands/profiles.rs` | `profile_delete` | 3 | todo |  |
| `DESK/app/src/commands/catalog.rs` | `home` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Home/HomeView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Home/HomeModel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Home/Featured.swift`, `Packages/FlickKit/Tests/FlickUITests/HomeModelTests.swift` (côté UI; Play/Resume ouvrent la fiche jusqu'au chantier 2) |
| `DESK/app/src/commands/catalog.rs` | `libraries` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Library/LibrariesView.swift` (UI side) |
| `DESK/app/src/commands/catalog.rs` | `items` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Library/LibraryGridModel.swift` (UI side) |
| `DESK/app/src/commands/catalog.rs` | `item` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailModel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/EpisodeList.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/CastRow.swift`, `Packages/FlickKit/Tests/FlickUITests/DetailModelTests.swift` (UI side) |
| `DESK/app/src/commands/catalog.rs` | `item_cached` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailModel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/EpisodeList.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/CastRow.swift`, `Packages/FlickKit/Tests/FlickUITests/DetailModelTests.swift` (UI side: cached copy first) |
| `DESK/app/src/commands/catalog.rs` | `children` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailModel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/EpisodeList.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/CastRow.swift`, `Packages/FlickKit/Tests/FlickUITests/DetailModelTests.swift` (UI side) |
| `DESK/app/src/commands/catalog.rs` | `similar` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailModel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/EpisodeList.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/CastRow.swift`, `Packages/FlickKit/Tests/FlickUITests/DetailModelTests.swift` (UI side) |
| `DESK/app/src/commands/catalog.rs` | `adjacent` | 1 | ported | `Packages/FlickKit/Sources/FlickCatalog/Catalog.swift` (`adjacent`) |
| `DESK/app/src/commands/catalog.rs` | `search` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Search/SearchModel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Search/SearchView.swift`, `Packages/FlickKit/Tests/FlickUITests/SearchModelTests.swift` (UI side; 40 titles per server, debounce 280 ms, from 2 letters, as the desktop) |
| `DESK/app/src/commands/catalog.rs` | `genres` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Search/SearchModel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Search/SearchView.swift`, `Packages/FlickKit/Tests/FlickUITests/SearchModelTests.swift` (UI side) |
| `DESK/app/src/commands/catalog.rs` | `by_genre` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Search/GenreGridModel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Search/GenreTile.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Search/SearchModel.swift`, `Packages/FlickKit/Tests/FlickUITests/SearchModelTests.swift` (UI side: page of 60 per server; random cover of 8 candidates) |
| `DESK/app/src/commands/catalog.rs` | `recommendations` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Home/HomeView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Home/HomeModel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Home/Featured.swift`, `Packages/FlickKit/Tests/FlickUITests/HomeModelTests.swift` (côté UI: rangées après celles de l'accueil) |
| `DESK/app/src/commands/catalog.rs` | `set_played` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailModel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/EpisodeList.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/CastRow.swift`, `Packages/FlickKit/Tests/FlickUITests/DetailModelTests.swift` (UI side) |
| `DESK/app/src/commands/catalog.rs` | `markers` | 2 | ported (lu par le lecteur sur `Catalog.playbackProvider(_:).markers` ; un échec vaut aucun repère, comme le desktop) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`loadDetails`) ; `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`autoSkipSeeksToTheMarkerEnd`) |
| `DESK/app/src/commands/catalog.rs` | `prerolls` | 2 | ported (lu par le lecteur sur `Catalog.playbackProvider(_:).prerolls` ; un échec ou un retard de plus de 3 s vaut aucun preroll) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`prerolls(of:from:within:clock:)`) ; `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`prerollLookupGivesUpAfterThreeSeconds`) |
| `DESK/app/src/commands/catalog.rs` | `favorites` | 3 | todo |  |
| `DESK/app/src/commands/catalog.rs` | `set_favorite` | 3 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailModel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/EpisodeList.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/CastRow.swift`, `Packages/FlickKit/Tests/FlickUITests/DetailModelTests.swift` (UI side: toggle with rollback; favourites list: chantier 3) |
| `DESK/app/src/commands/cast.rs` | `cast_devices` | 2 | adapted (AirPlay natif : AVRoutePickerView, bascule vers AVPlayer, HLS demandé au serveur si nécessaire ; spec §4.3 et §5) | `Packages/FlickKit/Sources/FlickUI/Features/Player/RoutePickerButton.swift`, `Packages/FlickKit/Sources/FlickPlayer/SystemAirPlayRoutes.swift` |
| `DESK/app/src/commands/cast.rs` | `cast_start` | 2 | adapted (AirPlay natif : AVRoutePickerView, bascule vers AVPlayer, HLS demandé au serveur si nécessaire ; spec §4.3 et §5 ; un récepteur qui ne prend pas la vidéo dans les 8 s où le titre joue, une enceinte AirPlay, renvoie l'image ici sans redemander de flux au serveur tant que la route reste : valeur acceptée par le contrôleur, R-T18-3, le desktop n'ayant pas d'AirPlay système ; une route perdue pendant la relance ou le chargement pour le récepteur n'est pas un départ, R-T18-2 ; macOS : la route est `isExternalPlaybackActive` du lecteur partagé `AirPlayHost.player`, et qu'il passe actif sans élément pendant que mpv joue reste à vérifier par l'auteur sur un appareil) | `Packages/FlickKit/Sources/FlickPlayer/AirPlayCoordinator.swift` (`switchPurpose(.airPlay, resumingFor:)`), `Packages/FlickKit/Sources/FlickPlayer/SystemAirPlayRoutes.swift` ; `Packages/FlickKit/Tests/FlickPlayerTests/AirPlayCoordinatorTests.swift` |
| `DESK/app/src/commands/cast.rs` | `cast_command` | 2 | adapted (AirPlay natif : AVRoutePickerView, bascule vers AVPlayer, HLS demandé au serveur si nécessaire ; spec §4.3 et §5) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`airPlay`, `casting`) (le transport du lecteur pilote AVPlayer, qui pilote le récepteur), `Packages/FlickKit/Sources/FlickPlayer/AirPlayCoordinator.swift` |
| `DESK/app/src/commands/cast.rs` | `cast_status` | 2 | adapted (AirPlay natif : AVRoutePickerView, bascule vers AVPlayer, HLS demandé au serveur si nécessaire ; spec §4.3 et §5) | `Packages/FlickKit/Sources/FlickPlayer/AirPlayCoordinator.swift` (`casting`), `Packages/FlickKit/Sources/FlickPlayer/SystemAirPlayRoutes.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift` (`CastingOverlay`) ; `Packages/FlickKit/Tests/FlickPlayerTests/AirPlayCoordinatorTests.swift` |
| `DESK/app/src/commands/cast.rs` | `cast_stop` | 2 | adapted (AirPlay natif : AVRoutePickerView, bascule vers AVPlayer, HLS demandé au serveur si nécessaire ; spec §4.3 et §5) | `Packages/FlickKit/Sources/FlickPlayer/AirPlayCoordinator.swift` (route rendue à l'appareil → `.local` à la même position) ; `Packages/FlickKit/Tests/FlickPlayerTests/AirPlayCoordinatorTests.swift` |
| `DESK/app/src/commands/cast.rs` | `cast_pair_begin` | 2 | dropped (appairage HAP géré par le système ; spec §4.3) | — |
| `DESK/app/src/commands/cast.rs` | `cast_pair_finish` | 2 | dropped (appairage HAP géré par le système ; spec §4.3) | — |
| `DESK/app/src/commands/people.rs` | `tmdb_status` | 3 | todo |  |
| `DESK/app/src/commands/people.rs` | `tmdb_set_key` | 3 | todo |  |
| `DESK/app/src/commands/people.rs` | `tmdb_remove_key` | 3 | todo |  |
| `DESK/app/src/commands/people.rs` | `person_details` | 3 | todo |  |
| `DESK/app/src/commands/people.rs` | `person_server` | 3 | todo |  |
| `DESK/app/src/commands/people.rs` | `person_items` | 3 | todo |  |
| `DESK/app/src/commands/flicksync.rs` | `flicksync_status` | 5 | todo |  |
| `DESK/app/src/commands/flicksync.rs` | `flicksync_create` | 5 | todo |  |
| `DESK/app/src/commands/flicksync.rs` | `flicksync_join` | 5 | todo |  |
| `DESK/app/src/commands/flicksync.rs` | `flicksync_leave` | 5 | todo |  |
| `DESK/app/src/commands/flicksync.rs` | `flicksync_state` | 5 | todo |  |
| `DESK/app/src/commands/flicksync.rs` | `flicksync_select_media` | 5 | todo |  |
| `DESK/app/src/commands/flicksync.rs` | `flicksync_chat` | 5 | todo |  |
| `DESK/app/src/commands/flicksync.rs` | `flicksync_update_room` | 5 | todo |  |
| `DESK/app/src/commands/flicksync.rs` | `flicksync_close_room` | 5 | todo |  |
| `DESK/app/src/commands/flicksync.rs` | `flicksync_resync_media` | 5 | todo |  |
| `DESK/app/src/commands/flicksync.rs` | `flicksync_debug` | 5 | todo |  |
| `DESK/app/src/commands/flicksync.rs` | `flicksync_current_item` | 5 | todo |  |
| `DESK/app/src/commands/flickserver.rs` | `flickserver_diagnose` | 5 | todo |  |
| `DESK/app/src/commands/flickserver.rs` | `flickserver_invitation` | 5 | todo |  |
| `DESK/app/src/commands/flickserver.rs` | `flickserver_add_invitation` | 5 | todo |  |
| `DESK/app/src/commands/flickserver.rs` | `flickserver_clear_invitation` | 5 | todo |  |
| `DESK/app/src/commands/downloads.rs` | `downloads_status` | 5 | todo |  |
| `DESK/app/src/commands/downloads.rs` | `downloads_list` | 5 | todo |  |
| `DESK/app/src/commands/downloads.rs` | `downloads_enqueue` | 5 | todo |  |
| `DESK/app/src/commands/downloads.rs` | `downloads_pause` | 5 | todo |  |
| `DESK/app/src/commands/downloads.rs` | `downloads_resume` | 5 | todo |  |
| `DESK/app/src/commands/downloads.rs` | `downloads_remove` | 5 | todo |  |
| `DESK/app/src/commands/downloads.rs` | `downloads_clear` | 5 | todo |  |
| `DESK/app/src/commands/downloads.rs` | `downloads_open_folder` | 5 | todo |  |
| `DESK/app/src/commands/offline.rs` | `offline_check` | 5 | todo |  |
| `DESK/app/src/commands/playback.rs` | `play` | 2 | ported (`PlayerSession.play` ; le fournisseur vient de `Catalog.playbackProvider` ; l'aiguillage des salles FlickSync attend le chantier 5) | `Packages/FlickKit/Sources/FlickPlayer/PlayerSession.swift`, `Packages/FlickKit/Sources/FlickCatalog/Catalog.swift` ; `Tests/FlickPlayerTests/PlayerSessionTests.swift` (`playNegotiatesDecidesStreamsAndLoads`) |
| `DESK/app/src/commands/playback.rs` | `player_reload` | 2 | ported (`PlayerSession.reload(settings:)` ; « Nothing is playing. » `playNothing` ; le titre repart en lecture, même en pause, comme `session.rs:481-485` : rechargements de qualité et de sous-titre, repli sur mpv ; seul un changement de but, PiP ou AirPlay, garde la pause, `resumeRequest(keepingPause:)`, R-T18-4) | `Packages/FlickKit/Sources/FlickPlayer/PlayerSession.swift`, `Sources/FlickPlayer/PlayerSession+Purpose.swift` ; `Tests/FlickPlayerTests/PlayerSessionTests.swift` (`commandsGoToTheEngineAndNeedOne`, `aQualityReloadWhilePausedPlays`), `Tests/FlickPlayerTests/AirPlayCoordinatorTests.swift` (`leavingAirPlayWhilePausedResumesPausedHere`) |
| `DESK/app/src/commands/playback.rs` | `player_command` | 2 | ported (`PlayerSession.command` ; `.stop` envoie le rapport Stop ; sous-titres choisis par flux du serveur avec `selectSubtitle(streamIndex:)` : sur le lecteur système, un sous-titre qu'il refuse (PGS, ASS, externe) relance sur mpv à la même position) | `Packages/FlickKit/Sources/FlickPlayer/PlayerSession.swift` ; `Tests/FlickPlayerTests/PlayerSessionTests.swift` (`commandsGoToTheEngineAndNeedOne`, `pickingABitmapSubtitleOnTheNativePlayerRelaunchesOnMPV`) |
| `DESK/app/src/commands/playback.rs` | `player_snapshot` | 2 | ported (`PlayerSession.snapshot`, observable) | `Packages/FlickKit/Sources/FlickPlayer/PlayerSession.swift` |
| `DESK/app/src/commands/playback.rs` | `player_stats` | 2 | ported (`PlayerSession.stats()`) | `Packages/FlickKit/Sources/FlickPlayer/PlayerSession.swift` |
| `DESK/app/src/commands/playback.rs` | `player_viewport` | 2 | adapted (la vidéo est placée par l'app, plus de rectangle CSS ; « présentation gérée par l'app », spec §5) |  |
| `DESK/app/src/commands/system.rs` | `settings_get` | 1 | ported | `Packages/FlickKit/Sources/FlickStorage/Store.swift` (`loadSettings`), `Packages/FlickKit/Sources/FlickUI/Shell/AppModel.swift` (`settings`) |
| `DESK/app/src/commands/system.rs` | `settings_set` | 1 | ported | `Packages/FlickKit/Sources/FlickStorage/Store.swift` (`saveSettings`), `Packages/FlickKit/Sources/FlickUI/Shell/AppModel.swift` (`settings` didSet) |
| `DESK/app/src/commands/system.rs` | `capabilities` | 2 | ported | `Packages/FlickKit/Sources/FlickCapabilities/CapabilityManager.swift` (`refresh: true` → `refresh()`, otherwise `report()`), `Packages/FlickKit/Tests/FlickCapabilitiesTests/CapabilityManagerTests.swift` |
| `DESK/app/src/commands/system.rs` | `about` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` (`AboutRows`) |
| `DESK/app/src/commands/system.rs` | `diagnostics` | 5 | todo |  |
| `DESK/app/src/commands/system.rs` | `set_fullscreen` | 4 | todo |  |
| `DESK/app/src/commands/system.rs` | `window_pip` | 2 | adapted (macOS : mini-lecteur, `MiniPlayerWindow` : la fenêtre entière passe à 24 % de la largeur de l'écran visible, bornée 256–640 pt, en 16:9, à 24 pt du coin bas droit, `.floating`, taille mini 256 × 144, boutons de fenêtre masqués ; un plein écran est quitté d'abord ; au retour, cadre, niveau, taille mini, zoom et plein écran reviennent ; à la fermeture du lecteur, cadre rendu puis plein écran rendu par `WindowFullscreen` ; marche avec les deux engins, D15 ; sous-titres ×2,2 par `setPictureInPicture`. iOS / iPadOS / tvOS : PiP système `AVPictureInPictureController` sur la source de l'engin, sinon relance sur AVPlayer à la même position, `engine-native-pip`, sinon indisponible ; départ automatique en arrière-plan sur iOS, `canStartPictureInPictureAutomaticallyFromInline`, quand l'engin en cours a une source ; sur macOS, PiP système proposé depuis la surcouche du mini-lecteur quand il est possible ; spec §5) | `Packages/FlickKit/Sources/FlickUI/Features/Player/MiniPlayerWindow.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PiPController.swift`, `Packages/FlickKit/Sources/FlickPlayer/PictureInPicture.swift` (`pictureInPictureRoute`, `SystemPictureInPictureController`) ; `Packages/FlickKit/Tests/FlickUITests/PictureInPictureTests.swift` (`pipUsesTheEngineSourceWhenThereIsOne`, `pipSwitchesToTheNativePlayerAtTheSamePosition`, `pipIsUnavailableForAnIneligibleFileWithoutTranscoding`, `miniWindowRestoresFrameAndFullscreen`) |
| `DESK/app/src/commands/system.rs` | `palette` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Images/ImageLoader.swift` (`palette`; the app command is wired in task 12) |
| `DESK/app/src/commands/system.rs` | `tmdb_palette` | 3 | todo |  |
| `DESK/app/src/commands/system.rs` | `cache_clear` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Shell/AppModel.swift` (`clearArtworkCache`), `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/app/src/commands/updates.rs` | `update_check` | 1 | dropped (mise à jour intégrée supprimée : App Store ; spec §5) | — |
| `DESK/app/src/commands/updates.rs` | `update_install` | 1 | dropped (mise à jour intégrée supprimée : App Store ; spec §5) | — |
| `DESK/app/src/commands/admin.rs` | `admin_overview` | 5 | todo |  |
| `DESK/app/src/commands/admin.rs` | `admin_run_task` | 5 | todo |  |
| `DESK/app/src/commands/admin.rs` | `admin_scan_library` | 5 | todo |  |

## Écrans et cadres

| Desktop | Élément | Chantier | Statut | Swift |
|---|---|---|---|---|
| `DESK/ui/src/App.tsx` | `/play` (PlayerRoute) | 2 | ported (surcouche du `Router`, pas une `Route` : `Router.player`, `play(_:)`, `closePlayer()` ; Retour ferme le dialogue, puis le lecteur, puis remonte la pile, D9 ; macOS : surcouche de la fenêtre ; iPhone, iPad, tvOS : `fullScreenCover`) | `Packages/FlickKit/Sources/FlickUI/Shell/Navigation.swift` (`Router.player`), `Packages/FlickKit/Sources/FlickUI/Shell/Shell.swift` (`PlayerLayer`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayIntent.swift` ; `Packages/FlickKit/Tests/FlickUITests/NavigationTests.swift` (`backClosesTheDialogThenThePlayerThenPops`) |
| `DESK/ui/src/App.tsx` | `/profiles` (ProfilePicker) | 3 | todo |  |
| `DESK/ui/src/App.tsx` | Cadre `Shell` (route de mise en page) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Shell/Shell.swift` (`RouteStack`, routes dans `Navigation.swift`) |
| `DESK/ui/src/App.tsx` | `/` (Home) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Shell/Shell.swift` (`HomeRoute`) |
| `DESK/ui/src/App.tsx` | `/libraries` (Libraries) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Library/LibrariesView.swift` |
| `DESK/ui/src/App.tsx` | `/library/:id` (LibraryGrid) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Library/LibraryGridView.swift` |
| `DESK/ui/src/App.tsx` | `/item/:id` (Detail) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailModel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/EpisodeList.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/CastRow.swift`, `Packages/FlickKit/Tests/FlickUITests/DetailModelTests.swift` |
| `DESK/ui/src/App.tsx` | `/search` (Search) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Search/SearchView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Search/SearchModel.swift`, `Packages/FlickKit/Tests/FlickUITests/SearchModelTests.swift` |
| `DESK/ui/src/App.tsx` | `/search/genre` (GenreGrid) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Search/GenreGridView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Search/GenreGridModel.swift`, `Packages/FlickKit/Tests/FlickUITests/SearchModelTests.swift` |
| `DESK/ui/src/App.tsx` | `/servers` (redirige vers `/settings?s=servers`) | 1 | ported (`Route.settings(section: "servers")`) | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsView.swift` |
| `DESK/ui/src/App.tsx` | `/favorites` (Favorites) | 3 | todo |  |
| `DESK/ui/src/App.tsx` | `/watch` (Watch) | 5 | todo |  |
| `DESK/ui/src/App.tsx` | `/person/:ref` (PersonPage) | 3 | todo |  |
| `DESK/ui/src/App.tsx` | `/settings` (Settings, 14 sections) | 1 | ported (5 sections du socle ; les autres : chantiers 2 à 5) | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsView.swift` |
| `DESK/ui/src/App.tsx` | `/admin` (Admin) | 5 | todo |  |
| `DESK/ui/src/App.tsx` | `/debug` (Debug) | 5 | todo |  |
| `DESK/ui/src/features/servers/Servers.tsx` | Servers (ServerManager, ajout Jellyfin / Plex) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Servers/ServersView.swift`, `ServerRow.swift` (monté dans Settings › Servers) |
| `DESK/ui/src/features/home/Home.tsx` | Home (Continue Watching, Next Up, rangées, recommandations) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Home/HomeView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Home/HomeModel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Home/Featured.swift`, `Packages/FlickKit/Tests/FlickUITests/HomeModelTests.swift` (lecture Play/Resume: ouvre la fiche, todo chantier 2; hauteur du carrousel sur iPhone: 64 % de l'écran, min 480; balayage tactile pour changer de diapositive) |
| `DESK/ui/src/features/library/Libraries.tsx` | Libraries | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Library/LibrariesView.swift` |
| `DESK/ui/src/features/library/LibraryGrid.tsx` | LibraryGrid | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Library/LibraryGridView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Library/LibraryGridModel.swift` (PAGE 120 comme le desktop) |
| `DESK/ui/src/features/detail/Detail.tsx` | Detail (versions, saisons, épisodes, Also on, heure de fin) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailModel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/EpisodeList.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/CastRow.swift`, `Packages/FlickKit/Tests/FlickUITests/DetailModelTests.swift` (Play/Resume and Start Over show but do nothing until chantier 2; cast is not a link until chantier 3) |
| `DESK/ui/src/features/search/Search.tsx` | Search | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Search/SearchView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Search/SearchModel.swift`, `Packages/FlickKit/Tests/FlickUITests/SearchModelTests.swift` (debounce 280 ms and 2 letters as the desktop, not the brief's 300 ms; no autofocus of the field) |
| `DESK/ui/src/features/search/GenreGrid.tsx` | GenreGrid | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Search/GenreGridView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Search/GenreGridModel.swift`, `Packages/FlickKit/Tests/FlickUITests/SearchModelTests.swift` |
| `DESK/ui/src/features/search/GenreTile.tsx` | GenreTile | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Search/GenreTile.swift`, `Packages/FlickKit/Tests/FlickUITests/SearchModelTests.swift` (cover drawn once per session, asked when the tile appears) |
| `DESK/ui/src/features/settings/Settings.tsx` | Settings (cadre, sélecteur de sections, liens `?s=`) | 1 | ported (sections du socle seulement ; les autres arrivent avec leur chantier) | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsView.swift`, `SettingsSections.swift` |
| `DESK/ui/src/features/favorites/Favorites.tsx` | Favorites (favoris et Watchlist Plex) | 3 | todo |  |
| `DESK/ui/src/features/person/PersonPage.tsx` | PersonPage | 3 | todo |  |
| `DESK/ui/src/features/person/KnownForCard.tsx` | KnownForCard | 3 | todo |  |
| `DESK/ui/src/features/profiles/ProfilePicker.tsx` | ProfilePicker (sélecteur animé) | 3 | todo |  |
| `DESK/ui/src/features/profiles/ProfileGate.tsx` | ProfileGate (« Who's watching? » au démarrage) | 3 | todo |  |
| `DESK/ui/src/features/profiles/ProfileSwitcher.tsx` | ProfileSwitcher (changement rapide) | 3 | todo |  |
| `DESK/ui/src/features/profiles/ProfileTile.tsx` | ProfileTile | 3 | todo |  |
| `DESK/ui/src/features/profiles/ProfileEditor.tsx` | ProfileEditor | 3 | todo |  |
| `DESK/ui/src/features/profiles/AccountSignIn.tsx` | AccountSignIn | 3 | todo |  |
| `DESK/ui/src/features/profiles/OtherUserDialog.tsx` | OtherUserDialog | 3 | todo |  |
| `DESK/ui/src/features/profiles/ProfilesSettings.tsx` | ProfilesSettings (section Profiles) | 3 | todo |  |
| `DESK/ui/src/features/player/PlayerView.tsx` | PlayerView (interface du lecteur) | 2 | adapted (logique : `PlayerModel`, `PlaybackFlow` ; barre du bas, transport, barre de lecture : tâche 14 ; menu : tâche 15 ; épisodes, Up Next, Skip, plein écran : tâche 16 ; PiP : tâche 17 ; AirPlay natif à la place du Cast : tâche 18 ; le détail par comportement est dans « Lecteur : comportements de `PlayerView` », où les touches multimédia restent à faire) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift`, `Packages/FlickKit/Sources/FlickPlayer/PlaybackFlow.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/RoutePickerButton.swift`, `Packages/FlickKit/Sources/FlickPlayer/AirPlayCoordinator.swift` |
| `DESK/ui/src/features/player/PlayerMenu.tsx` | PlayerMenu (menu unique Audio / Sous-titres / Vidéo / Infos) | 2 | ported (pages détaillées ci-dessous, « Lecteur : pages du `PlayerMenu` ») | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerMenu.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerMenuPages.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlaybackInfoPage.swift` |
| `DESK/ui/src/features/player/EpisodesPanel.tsx` | EpisodesPanel | 2 | ported (carte du menu, D10) | `Packages/FlickKit/Sources/FlickUI/Features/Player/EpisodesPanel.swift` |
| `DESK/ui/src/features/player/CastPanel.tsx` | CastPanel | 2 | adapted (remplacé par AVRoutePickerView / AirPlay natif ; spec §4.3) | `Packages/FlickKit/Sources/FlickUI/Features/Player/RoutePickerButton.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift` (`CastingOverlay`), `Packages/FlickKit/Sources/FlickPlayer/AirPlayCoordinator.swift` |
| `DESK/ui/src/features/player/explain.ts` | explain (texte de la décision de lecture) | 2 | ported (+ `engineText` : « mpv » / « System player (AVPlayer) ») | `Packages/FlickKit/Sources/FlickUI/Features/Player/Explain.swift` ; `Packages/FlickKit/Tests/FlickUITests/ExplainTests.swift` |
| `DESK/ui/src/features/player/route.ts` | route (paramètres de la route `/play`) | 2 | ported (`PlayIntent` : `item`, `startMs`, `lookForPrerolls` = `pre != "0"`, `preroll` = `main` / `rest` ; `isPlayable` est `ItemKind.isPlayable`, chantier 1, qui ne lit pas `.other` contrairement au desktop) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayIntent.swift` |
| `DESK/ui/src/features/player/store.ts` | store du lecteur | 2 | ported (position : `PlaybackClock` ; état : `PlayerSnapshot` de la session, `PlayerModel.started` / `error`) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlaybackClock.swift` ; `Packages/FlickKit/Tests/FlickUITests/PlaybackClockTests.swift` |
| `DESK/ui/src/features/watch/Watch.tsx` | Watch (Watch Together) | 5 | todo |  |
| `DESK/ui/src/features/watch/RoomPanel.tsx` | RoomPanel | 5 | todo |  |
| `DESK/ui/src/features/watch/RoomParts.tsx` | RoomParts (participants, chat, hôte) | 5 | todo |  |
| `DESK/ui/src/features/watch/ChatBanner.tsx` | ChatBanner | 5 | todo |  |
| `DESK/ui/src/features/watch/WatchEvents.tsx` | WatchEvents | 5 | todo |  |
| `DESK/ui/src/features/watch/store.ts` | store Watch Together | 5 | todo |  |
| `DESK/ui/src/features/watch/WatchSettings.tsx` | WatchSettings (onglet Watch Together de Flick Server) | 5 | todo |  |
| `DESK/ui/src/features/downloads/Downloads.tsx` | Downloads (file FlickDD, téléchargés) | 5 | todo |  |
| `DESK/ui/src/features/downloads/DownloadEvents.tsx` | DownloadEvents | 5 | todo |  |
| `DESK/ui/src/features/downloads/OfflineWatcher.tsx` | OfflineWatcher | 5 | todo |  |
| `DESK/ui/src/features/downloads/StatusBars.tsx` | StatusBars | 5 | todo |  |
| `DESK/ui/src/features/downloads/store.ts` | store téléchargements | 5 | todo |  |
| `DESK/ui/src/features/downloads/format.ts` | format (tailles, durées restantes) | 5 | todo |  |
| `DESK/ui/src/features/server/FlickServerSettings.tsx` | FlickServerSettings (onglets Connection / Watch Together / Downloads) | 5 | todo |  |
| `DESK/ui/src/features/server/Connection.tsx` | Connection (invitation, Test Connection) | 5 | todo |  |
| `DESK/ui/src/features/admin/Admin.tsx` | Admin (tâches, scan de bibliothèque) | 5 | todo |  |
| `DESK/ui/src/features/debug/Debug.tsx` | Debug (diagnostics) | 5 | todo |  |
| `DESK/ui/src/features/intro/FlickIntro.tsx` | FlickIntro (intro Remotion) | 4 | todo |  |
| `DESK/ui/src/features/intro/LaunchIntro.tsx` | LaunchIntro | 4 | todo |  |
| `DESK/ui/src/features/intro/mark.ts` | mark (tracé de la marque) | 4 | todo |  |
| `DESK/ui/src/features/intro/wordmark.ts` | wordmark (tracé du mot-symbole) | 4 | todo |  |
| `DESK/ui/src/features/settings/TmdbSettings.tsx` | TmdbSettings (section Metadata) | 3 | todo |  |
| `DESK/ui/src/features/settings/UpdateSettings.tsx` | UpdateSettings (Settings › Updates) | 1 | dropped (App Store ; spec §5) | — |
| `DESK/ui/src/features/updates/UpdatePrompt.tsx` | UpdatePrompt (invite de mise à jour) | 1 | dropped (App Store ; spec §5) | — |
| `DESK/ui/src/shell/Shell.tsx` | Shell (cadre bureau) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Shell/Shell.swift` (bureau, iPhone, tvOS intérim), `Packages/FlickKit/Sources/FlickUI/Shell/RootView.swift`, `Packages/FlickKit/Sources/FlickUI/Shell/AppModel.swift` |
| `DESK/ui/src/shell/Sidebar.tsx` | Sidebar (barre latérale flottante en verre, repliable) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Shell/Sidebar.swift` (bouton Flick Frame : chantier 4 ; profil : chantier 3) |
| `DESK/ui/src/shell/TabBar.tsx` | TabBar (barre d'onglets iPhone ; tvOS au chantier 4) | 1 | adapted (iPhone : barre en verre en bas avec icône et libellé ; tvOS : TabView système en intérim, Flick Frame au chantier 4) | `Packages/FlickKit/Sources/FlickUI/Shell/PhoneTabBar.swift`, `Packages/FlickKit/Sources/FlickUI/Shell/Shell.swift` (TVShell) |
| `DESK/ui/src/shell/TitleBar.tsx` | TitleBar | 1 | adapted (style overlay macOS conservé, feux tricolores dans l'en-tête de la barre latérale ; barre Windows n/a ; spec §5) | `FlickSwift/FlickApp.swift` (`.hiddenTitleBar`), `Packages/FlickKit/Sources/FlickUI/Shell/Shell.swift` (WindowDragStrip), `Packages/FlickKit/Sources/FlickUI/Shell/Sidebar.swift` (bande des feux tricolores) |
| `DESK/ui/src/shell/AmbientBackdrop.tsx` | AmbientBackdrop (fond de palette) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Shell/AmbientBackdrop.swift` (flou fait une fois sur la petite image ; lumières en MeshGradient) |
| `DESK/ui/src/shell/navItems.ts` | navItems | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Shell/NavItems.swift`, `Packages/FlickKit/Tests/FlickUITests/NavItemsTests.swift` (entrées Favourites, Watch Together, Admin masquées : voir lignes dédiées) |
| `DESK/ui/src/shell/navItems.ts` | entrée de navigation Favourites | 3 | todo |  |
| `DESK/ui/src/shell/navItems.ts` | entrée de navigation Watch Together | 5 | todo |  |
| `DESK/ui/src/shell/navItems.ts` | entrée de navigation Admin | 5 | todo |  |
| `DESK/ui/src/shell/Sidebar.tsx` | bouton Flick Frame de la barre latérale | 4 | todo |  |
| `DESK/ui/src/components/ErrorBoundary.tsx` | ErrorBoundary | 1 | adapted (pas de rendu web à rattraper : erreurs typées `FlickError` affichées par `Notice` / `EmptyState`) | `Packages/FlickKit/Sources/FlickUI/Components/Feedback.swift` |

## Composants (`components/tv`, navigation, bibliothèque UI)

Les 21 premières lignes sont les fichiers de `ui/src/components/tv` (le design system, spec §4.4 `FlickUI`). Suivent la navigation (`nav/`) et les modules `lib/` qui portent de la logique d'interface.

| Desktop | Élément | Chantier | Statut | Swift |
|---|---|---|---|---|
| `DESK/ui/src/components/tv/AccountPills.tsx` | AccountPills | 3 | todo |  |
| `DESK/ui/src/components/tv/BackButton.tsx` | BackButton | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/BackButton.swift` |
| `DESK/ui/src/components/tv/Button.tsx` | Button | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/FlickButton.swift` |
| `DESK/ui/src/components/tv/Card.tsx` | Card | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/MediaCard.swift` (MediaCard, CardPlaceholder; LocalBadge: chantier 5) |
| `DESK/ui/src/components/tv/ClampedText.tsx` | ClampedText | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/ClampedText.swift` |
| `DESK/ui/src/components/tv/Feedback.tsx` | Feedback | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/Feedback.swift` (also Pill from Page.tsx) |
| `DESK/ui/src/components/tv/FlickMark.tsx` | FlickMark | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/FlickMark.swift` |
| `DESK/ui/src/components/tv/FlickWordmark.tsx` | FlickWordmark | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/FlickWordmark.swift` |
| `DESK/ui/src/components/tv/Hero.tsx` | Hero | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/Hero.swift` (HeroBackdrop, TitleArt, MetaLine) |
| `DESK/ui/src/components/tv/ItemMenu.tsx` | ItemMenu | 1 | adapted (menu contextuel système : verre natif, placement, clavier et Retour gérés par l'OS ; Play / Resume / Start over : chantier 2) | `Packages/FlickKit/Sources/FlickUI/Components/ItemMenu.swift` |
| `DESK/ui/src/components/tv/Page.tsx` | Page | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/Page.swift` (Page, PageHeader, Panel, Facts, ScreenScroll ; Pill dans Feedback.swift) |
| `DESK/ui/src/components/tv/PinPad.tsx` | PinPad | 3 | todo |  |
| `DESK/ui/src/components/tv/ProfileAvatar.tsx` | ProfileAvatar | 3 | todo |  |
| `DESK/ui/src/components/tv/Segmented.tsx` | Segmented | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/Segmented.swift` |
| `DESK/ui/src/components/tv/ServerBadge.tsx` | ServerBadge | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/ServerBadge.swift` (ProviderLogo dans ProviderLogo.swift ; LocalBadge : chantier 5) |
| `DESK/ui/src/components/tv/SettingsList.tsx` | SettingsList | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/SettingsList.swift` |
| `DESK/ui/src/components/tv/Shelf.tsx` | Shelf | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/Shelf.swift` |
| `DESK/ui/src/components/tv/Switch.tsx` | Switch | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/FlickSwitch.swift` |
| `DESK/ui/src/components/tv/TextField.tsx` | TextField | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/FlickTextField.swift` |
| `DESK/ui/src/components/tv/TmdbLogo.tsx` | TmdbLogo | 3 | todo |  |
| `DESK/ui/src/components/tv/TvDialog.tsx` | TvDialog | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/FlickDialog.swift` (FlickDialog, `.flickDialog`, hôte au niveau du Shell) |
| `DESK/ui/src/nav/Focusable.tsx` | nav/Focusable | 4 | todo |  |
| `DESK/ui/src/nav/input.ts` | nav/input | 4 | todo |  |
| `DESK/ui/src/nav/spatial.ts` | nav/spatial | 4 | todo |  |
| `DESK/ui/src/nav/dragScroll.ts` | nav/dragScroll | 1 | dropped (défilement natif tactile / souris / trackpad) | — |
| `DESK/ui/src/nav/smoothWheel.ts` | nav/smoothWheel | 1 | dropped (défilement natif, inertie du système) | — |
| `DESK/ui/src/nav/useScrollFade.ts` | nav/useScrollFade | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/Shelf.swift` (`scrollEdgeFade`), `Packages/FlickKit/Sources/FlickUI/Components/Page.swift` (`ScreenScroll`) |
| `DESK/ui/src/lib/ambient.ts` | lib/ambient | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Shell/AmbientBackdrop.swift` (AmbientState) |
| `DESK/ui/src/lib/errors.ts` | lib/errors | 1 | ported | `Packages/FlickKit/Sources/FlickCore/FlickError.swift`, `Packages/FlickKit/Sources/FlickCore/Codes.swift` |
| `DESK/ui/src/lib/favorites.ts` | lib/favorites | 3 | todo |  |
| `DESK/ui/src/lib/fonts.ts` | lib/fonts | 2 | todo |  |
| `DESK/ui/src/lib/format.ts` | lib/format | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/Format.swift` |
| `DESK/ui/src/lib/history.ts` | lib/history | 1 | adapted (pile de routes de l'app au lieu de l'historique du navigateur : `hasAppHistory` = pile non vide) | `Packages/FlickKit/Sources/FlickUI/Shell/Navigation.swift` (Router), `Packages/FlickKit/Tests/FlickUITests/NavigationTests.swift` |
| `DESK/ui/src/lib/intro.ts` | lib/intro | 4 | todo |  |
| `DESK/ui/src/lib/itemMenu.ts` | lib/itemMenu | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Shell/AppModel.swift` (`overrides`, `overridden`, `toggle`) |
| `DESK/ui/src/lib/mode.ts` | lib/mode | 4 | todo |  |
| `DESK/ui/src/lib/motion.ts` | lib/motion | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Design/Motion.swift` |
| `DESK/ui/src/lib/person.ts` | lib/person | 3 | todo |  |
| `DESK/ui/src/lib/profiles.ts` | lib/profiles | 3 | todo |  |
| `DESK/ui/src/lib/quality.ts` | lib/quality | 2 | ported (texte d'un palier inconnu sans parenthèses vides ; `DISPLAY_NOTE` mot pour mot sur macOS, « this device » sur iOS / iPadOS / tvOS, R-T13-2) | `Packages/FlickKit/Sources/FlickUI/Features/Player/Quality.swift` ; `Packages/FlickKit/Tests/FlickUITests/QualityTests.swift` |
| `DESK/ui/src/lib/queryClient.ts` | lib/queryClient | 1 | adapted (cache de requêtes React Query remplacé par `MetadataCache` + modèles observables) | `Packages/FlickKit/Sources/FlickStorage/MetadataCache.swift` |
| `DESK/ui/src/lib/servers.ts` | lib/servers | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Components/ServerBadge.swift` (`ServerSources.resolve`), `Packages/FlickKit/Tests/FlickUITests/NavItemsTests.swift` (useIsLocal : chantier 5) |
| `DESK/ui/src/lib/settings.ts` | lib/settings | 1 | ported | `Packages/FlickKit/Sources/FlickCore/Settings.swift` |
| `DESK/ui/src/lib/sidebar.ts` | lib/sidebar | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Shell/Shell.swift` (`@AppStorage("sidebar.collapsed")`, FLIP), `Packages/FlickKit/Sources/FlickUI/Shell/Sidebar.swift` |
| `DESK/ui/src/lib/utils.ts` | lib/utils | 1 | dropped (helper CSS `cn`, sans objet en SwiftUI) | — |
| `DESK/ui/src/lib/updates.ts` | lib/updates | 1 | dropped (mise à jour intégrée supprimée : App Store ; spec §5) | — |

## Réglages

Une ligne par ligne de réglage visible dans `Settings` (y compris les lignes définies hors de `features/settings/` mais affichées dans une section). Les champs de `settings.rs` sans interface sont portés avec le modèle `Settings` (chantier 1) ; les réglages propres à Apple (Player engine, Match frame rate and dynamic range) s'ajoutent par le chantier qui les crée.

| Desktop | Élément | Chantier | Statut | Swift |
|---|---|---|---|---|
| `DESK/ui/src/features/settings/Settings.tsx` | General › Start in Flick Frame | 4 | todo (section General absente tant que la ligne n'existe pas ; réglage déjà dans le modèle) |  |
| `DESK/ui/src/features/settings/UpdateSettings.tsx` | Updates › Installed version | 1 | dropped (App Store ; spec §5) | — |
| `DESK/ui/src/features/settings/UpdateSettings.tsx` | Updates › Install Flick <version> | 1 | dropped (App Store ; spec §5) | — |
| `DESK/ui/src/features/settings/UpdateSettings.tsx` | Updates › Check for Updates | 1 | dropped (App Store ; spec §5) | — |
| `DESK/ui/src/features/settings/UpdateSettings.tsx` | Updates › Check at launch | 1 | dropped (App Store ; spec §5) | — |
| `DESK/ui/src/features/settings/Settings.tsx` | Appearance › Artwork colour in background | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Appearance › Density | 1 | adapted (macOS et iPad seulement : la densité ne change que la mise en page bureau ; masquée sur iPhone et tvOS) | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Appearance › Animations | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Appearance › Frosted glass | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Network limit | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Allow Direct Stream | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Allow server transcoding | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Without a graphics decoder | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Resume | 2 | adapted (D11 : le desktop stocke le réglage mais ne s'en sert nulle part ; ici *Ask* = les deux boutons Resume et Start Over, *Always resume* = le seul bouton Resume, *Always start over* = Play depuis 0, Resume restant dans le menu de l'élément ) |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Fullscreen on play | 2 | adapted (D13 : macOS seulement ; sur iPhone, iPad et tvOS le lecteur est toujours plein écran, et sur iPhone il force le paysage ; une fois, à l'ouverture du lecteur, pas pour les épisodes qui suivent ; écran Settings : tâche 19) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`start`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerFullscreen.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Play next episode automatically | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Countdown | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Intros and recaps | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Credits | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Default audio | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Default subtitles | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Only when audio differs | 2 | todo |  |
| `Packages/FlickKit` (nouveau) | Playback › Player engine (*Automatic* / *Always mpv* ; D4) | 2 | todo (réglage propre à Apple, sans équivalent desktop) |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Audio › Device | 2 | adapted (macOS seulement ; iOS / tvOS : route audio système ; spec §5) |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Audio › Channels | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Audio › Volume | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Audio › Volume boost | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Audio › Boost | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Audio › Volume levelling | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Audio › Exclusive mode | 2 | adapted (macOS seulement ; spec §5) |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Audio › Enable passthrough | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Audio › Passthrough › Dolby Digital (AC3) | 2 | adapted (via AVPlayer sur tvOS / iOS ; mpv `coreaudio` sur macOS ; spec §5) |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Audio › Passthrough › Dolby Digital Plus (E-AC3, incl. Atmos) | 2 | adapted (via AVPlayer sur tvOS / iOS ; mpv `coreaudio` sur macOS ; spec §5) |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Audio › Passthrough › DTS | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Audio › Passthrough › DTS-HD MA / DTS:X | 2 | dropped (impossible : même limite que le desktop macOS ; spec §5) | — |
| `DESK/ui/src/features/settings/Settings.tsx` | Audio › Passthrough › Dolby TrueHD (incl. Atmos) | 2 | dropped (impossible : même limite que le desktop macOS ; spec §5) | — |
| `DESK/ui/src/features/settings/Settings.tsx` | Audio › Re-encode surround to Dolby Digital | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Video & HDR › Hardware decoding | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Video & HDR › Deinterlacing | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Video & HDR › Display resolution | 2 | todo (D12 : reste sur toutes les plateformes et dans le menu du lecteur ; c'est la limite d'image côté client, `vf scale`, `lib/quality.ts`, pas un mode d'affichage : rien à remplacer sur tvOS) |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Video & HDR › Frame synchronisation | 2 | adapted (D12 : conservé sur macOS, iPadOS et iOS, où mpv l'applique ; remplacé sur tvOS par « Match frame rate and dynamic range » ; spec §4.2 et §5) |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Video & HDR › Motion smoothing | 2 | adapted (sur le desktop le lissage ne s'applique que si Frame synchronisation vaut « Match to display », Settings.tsx:326 ; D12 : conservé sur macOS, iPadOS et iOS, où mpv l'applique ; remplacé sur tvOS par « Match frame rate and dynamic range » ; spec §4.2 et §5) |  |
| `Packages/FlickKit` (nouveau) | Video & HDR › Match frame rate and dynamic range (`video.matchDisplay`, désactivé par défaut) | 2 | todo (tvOS seulement : D12, `AVDisplayCriteria` pour les deux engins, `CMVideoFormatDescription` bâtie depuis le flux décidé pour mpv ; spec §4.2) |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Video & HDR › Displays | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Video & HDR › HDR output | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Video & HDR › Tone mapping | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Video & HDR › Scene-by-scene brightness analysis | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Video & HDR › Check displays and audio again | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Subtitles › Default subtitle language | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Subtitles › Font | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Subtitles › Bold | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Subtitles › Size | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Subtitles › Colour | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Subtitles › Background | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Subtitles › Outline | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Subtitles › Position | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Subtitles › Apply to styled subtitles | 2 | todo |  |
| `DESK/ui/src/features/servers/Servers.tsx` | Servers › Add a Jellyfin Server (adresse, Username / Password) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Servers/ServersView.swift`, `ServerRow.swift` (monté dans Settings › Servers) |
| `DESK/ui/src/features/servers/Servers.tsx` | Servers › Add a Jellyfin Server › Quick Connect | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Servers/ServersView.swift`, `ServerRow.swift` (monté dans Settings › Servers) |
| `DESK/ui/src/features/servers/Servers.tsx` | Servers › Add Plex Servers (connexion par PIN, choix des serveurs) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Servers/ServersView.swift`, `ServerRow.swift` (monté dans Settings › Servers) |
| `DESK/ui/src/features/servers/Servers.tsx` | Servers › Switch activer / désactiver un serveur | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Servers/ServersView.swift`, `ServerRow.swift` (monté dans Settings › Servers) |
| `DESK/ui/src/features/servers/Servers.tsx` | Servers › Retirer un serveur | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Servers/ServersView.swift`, `ServerRow.swift` (monté dans Settings › Servers) |
| `DESK/ui/src/features/servers/Servers.tsx` | Servers › Plusieurs comptes par serveur (AccountPills) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Servers/ServersView.swift`, `ServerRow.swift` (monté dans Settings › Servers) |
| `DESK/ui/src/features/servers/Servers.tsx` | Servers › Notice « Credential store unavailable » | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Servers/ServersView.swift`, `ServerRow.swift` (monté dans Settings › Servers) |
| `DESK/ui/src/features/settings/Settings.tsx` | Servers › Texte d'introduction (un seul catalogue, fusion des doublons) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsView.swift`, `Features/Servers/ServersView.swift` |
| `DESK/ui/src/features/settings/TmdbSettings.tsx` | Metadata › TMDB (Connected, API key or read access token, attribution) | 3 | todo |  |
| `DESK/ui/src/features/server/Connection.tsx` | Flick Server › Invitation › Invitation link / Replace with a new link | 5 | todo |  |
| `DESK/ui/src/features/server/Connection.tsx` | Flick Server › Invitation › Server | 5 | todo |  |
| `DESK/ui/src/features/server/Connection.tsx` | Flick Server › Invitation › Connect / Remove | 5 | todo |  |
| `DESK/ui/src/features/server/Connection.tsx` | Flick Server › Connection › Test Connection (rapport pas à pas) | 5 | todo |  |
| `DESK/ui/src/features/watch/WatchSettings.tsx` | Flick Server › Watch Together › Enable watch together | 5 | todo |  |
| `DESK/ui/src/features/watch/WatchSettings.tsx` | Flick Server › Watch Together › Status | 5 | todo |  |
| `DESK/ui/src/features/watch/WatchSettings.tsx` | Flick Server › Watch Together › Name shown to others | 5 | todo |  |
| `DESK/ui/src/features/downloads/Downloads.tsx` | Flick Server › Downloads › Storage › Folder | 5 | todo |  |
| `DESK/ui/src/features/downloads/Downloads.tsx` | Flick Server › Downloads › Storage › Used | 5 | todo |  |
| `DESK/ui/src/features/downloads/Downloads.tsx` | Flick Server › Downloads › Storage › Delete all downloads | 5 | todo |  |
| `DESK/ui/src/features/downloads/Downloads.tsx` | Flick Server › Downloads › FlickDD · Queue (file, Time left for everything, Pause / Resume / Cancel and delete) | 5 | todo |  |
| `DESK/ui/src/features/downloads/Downloads.tsx` | Flick Server › Downloads › Downloaded on this computer (Delete) | 5 | todo |  |
| `DESK/ui/src/features/profiles/ProfilesSettings.tsx` | Profiles › Multiple users | 3 | todo |  |
| `DESK/ui/src/features/profiles/ProfilesSettings.tsx` | Profiles › Profiles come from | 3 | todo |  |
| `DESK/ui/src/features/profiles/ProfilesSettings.tsx` | Profiles › Ask at startup | 3 | todo |  |
| `DESK/ui/src/features/profiles/ProfilesSettings.tsx` | Profiles › Liste des profils (hidden, you) | 3 | todo |  |
| `DESK/ui/src/features/profiles/ProfilesSettings.tsx` | Profiles › Add Profile | 3 | todo |  |
| `DESK/ui/src/features/profiles/ProfilesSettings.tsx` | Profiles › Show / Hide Hidden Profiles | 3 | todo |  |
| `DESK/ui/src/features/profiles/ProfilesSettings.tsx` | Profiles › Choose Who’s Watching… | 3 | todo |  |
| `DESK/ui/src/features/profiles/ProfilesSettings.tsx` | Profiles › PIN Required (PinPad) | 3 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Network & Cache › Parallel requests per server | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Network & Cache › Request timeout | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Network & Cache › IP version | 1 | adapted (URLSession cannot restrict the IP family : ligne masquée ; la valeur `network.ipFamily` reste dans les réglages, au format du desktop) | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift`, `Packages/FlickKit/Sources/FlickCore/Settings.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Network & Cache › Accept self-signed certificates | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Network & Cache › Playback buffer | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Network & Cache › Artwork cache | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Network & Cache › Details refresh after | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Network & Cache › Clear artwork cache | 1 | ported (affiche la taille libérée) | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Controls › Keyboard & Remote (Arrows, Enter, Escape / Backspace, Space, Menu key, Media keys) | 4 | adapted (Siri Remote sur tvOS ; clavier et manette ailleurs ; spec §5) |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Controls › Game Controller › Use game controllers | 4 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Controls › Game Controller › Stick dead zone | 4 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Controls › Game Controller › Swap A and B | 4 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Notifications & Privacy › Notifications › Next episode | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Notifications & Privacy › Notifications › Server offline | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Notifications & Privacy › Privacy › Report progress to servers | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Advanced › About › Version | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Advanced › About › libmpv | 2 | adapted (version de MPVKit à la place de libmpv ; chemin libmpv supprimé, MPVKit est embarqué ; spec §5) |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Advanced › About › Display | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `Packages/FlickKit` (nouveau) | Advanced › About › Licences (MPL-2.0, GRDB MIT) | 1 | ported (ajout Apple : textes embarqués en ressources) | `Packages/FlickKit/Sources/FlickUI/Features/Settings/LicensesView.swift`, `Resources/Licenses/` |
| `DESK/ui/src/features/settings/Settings.tsx` | Advanced › About › Settings (dossier) | 1 | adapted (macOS seulement : les dossiers du bac à sable n'ont aucun sens sur iOS / tvOS) | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Advanced › About › Cache (dossier) | 1 | adapted (macOS seulement : les dossiers du bac à sable n'ont aucun sens sur iOS / tvOS) | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` |
| `DESK/ui/src/features/settings/Settings.tsx` | Advanced › Playback engine › Video presentation | 2 | dropped (présentation gérée par l'app ; spec §5) | — |
| `DESK/ui/src/features/settings/Settings.tsx` | Advanced › Diagnostics › Log detail | 5 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Advanced › Diagnostics › Open diagnostics | 5 | todo |  |

## Cas limites FlickSync (§66)

| Desktop | Élément | Chantier | Statut | Swift |
|---|---|---|---|---|
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #1 Host never starts playback | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #2-3 Join while playing / paused | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #4 Join while buffering | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #5, 25 Media not on my server | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #6-8 Repeated seeks, simultaneous seek/play | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #9 Host pauses while a guest buffers | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #10-11 Disconnect during playback/seek (back-off, 60 s) | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #12 Reconnect with stale sequence | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #13-14 Host disconnects / reconnects | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #15 Room destroyed | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #16 FlickSync unavailable | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #17 Token expires | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #18 Non-host opens another title | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #19 Local speed change | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #20 Media ends | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #21 User closes the player | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #22 User closes Flick | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #23-24 Jellyfin ↔ Plex, same title on both | 5 | todo |  |
| `DESK/docs/FLICKSYNC_INTEGRATION.md › Edge cases` | #26 Malformed data | 5 | todo |  |

## Garde-fous FlickDD

Tirés de la section 5 (*Guard rails for unstable connections*), de la section 6 (parallélisme), de la section 7 (mobile), de la section 8 (nettoyage), de la checklist de la section 10 et du tableau d'erreurs 3.5 de `DESK/docs/flickdd-integration.md`.

| Desktop | Élément | Chantier | Statut | Swift |
|---|---|---|---|---|
| `DESK/docs/flickdd-integration.md` | §5 › Network error, DNS, TLS, connection reset, body cut short : retry du segment depuis l'offset local | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §5 › Timeout ou aucun octet pendant 20 s (stall) : annuler et réessayer | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §5 › 5xx (dont 502 BACKEND_UNAVAILABLE) : retry avec backoff | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §5 › 429 RATE_LIMITED : retry après Retry-After | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §5 › 429 TOO_MANY_DOWNLOADS : attendre, c'est une file, pas un échec | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §5 › 429 QUOTA_EXCEEDED, 401, 404 sur route token : recréer la grant et reprendre avec If-Range du nouvel ETag | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §5 › 409 SOURCE_CHANGED : supprimer le partiel, repartir de 0 ; après 3 de suite sans progrès, échec | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §5 › 416 : offset au bout du fichier, vérifier et terminer | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §5 › 403 : arrêt, pas de retry | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §5 › Backoff exponentiel à gigue complète (random(0, min(60 s, 1 s · 2^n))), Retry-After respecté | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §5 › Give up softly : 8 échecs consécutifs sans octet mettent l'élément en pause (pas en échec), compteur remis à zéro à chaque octet | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §5 › Recréer une grant compte comme un échec (même compteur, même backoff) | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §5 › Wait for connectivity : attendre l'événement de réseau, puis retry immédiat et backoff remis à zéro | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §5 › Stall detection : minuteur de 20 s remis à zéro à chaque chunk | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §5 › One request per grant : jamais deux GET sur la même grant | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §5 › Respect the request rate : segments au moins de `chunk_bytes` (120 requêtes par minute et par grant) | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §6 › Au plus 10 grants actives par utilisateur ; le reste de la file reste local | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §6 › Créer la grant juste avant le début du téléchargement (pas à l'avance) ; une série = une grant par épisode | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §6 › Mettre en pause libère le créneau (DELETE au mieux), reprendre crée une nouvelle grant | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §7 › Token en query string `?token=` pour les téléchargeurs en arrière-plan ; le header gagne | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §7 › Wi-Fi seulement par défaut, pause (pas échec) à la perte de la condition | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §7 › Pause en batterie faible / Low Power Mode / limitation thermique | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §7 › App kill : offset repris depuis la taille réelle du fichier `.part` | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §8 › Annulation : DELETE de la grant, puis suppression du `.part` et de l'enregistrement | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §10 › Enregistrement persistant après chaque bloc écrit, fsync en fin de segment, `.part` tronqué à `offset` à la reprise | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §10 › Content-Range et Content-Length vérifiés ; un corps court est un segment court normal | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §10 › Taille finale vérifiée, renommage atomique, DELETE de la grant à la fin | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §10 › Le token ne figure jamais dans les logs | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §3.5 › 400 INVALID_PAYLOAD « empty file » : fichier vide, élément en échec | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §3.5 › 404 sur le premier create : « FlickDD not available on this server » | 5 | todo |  |
| `DESK/docs/flickdd-integration.md` | §3.5 › 403 FORBIDDEN (JWT sans `downloads:create`) : masquer les téléchargements pour ce compte | 5 | todo |  |

## Tests (78 fichiers Rust, 366 tests ; 10 fichiers TS, 47 tests)

Un fichier de tests = une ligne. Les tests sont portés en Swift Testing par le chantier du code qu'ils couvrent ; les fixtures JSON des providers sont reprises telles quelles. Les tests `live` (Jellyfin / Plex) sont ignorés par défaut (spec §8).

| Desktop | Élément | Chantier | Statut | Swift |
|---|---|---|---|---|
| `DESK/app/src/commands/people.rs` | app/src/commands/people.rs (4 tests) | 3 | todo |  |
| `DESK/app/src/downloads.rs` | app/src/downloads.rs (1 test) | 5 | todo |  |
| `DESK/app/src/images.rs` | app/src/images.rs (2 tests) | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Images/ImageLoader.swift`, `Palette.swift` (avatar/TMDB/local routes: later chantiers) |
| `DESK/app/src/offline.rs` | app/src/offline.rs (2 tests) | 5 | todo |  |
| `DESK/crates/capabilities/src/macos/audio.rs` | crates/capabilities/src/macos/audio.rs (5 tests) | 2 | ported | `Packages/FlickKit/Tests/FlickCapabilitiesTests/AudioProbeTests.swift` (+ `routePortTypesMapToConnections`, `iOSAudioNeverClaimsBitstreamThroughMPV`; transport test also checks AirPlay) |
| `DESK/crates/capabilities/src/macos/mod.rs` | crates/capabilities/src/macos/mod.rs (3 tests) | 2 | adapted (plus de `tao` : `screens_use_the_monitor_ids_tao_reports` devient `screenIDsAreDisplayIDs`, ids = `CGDirectDisplayID` ; vérifie aussi l'absence du stop-gap EDR, D5) | `Packages/FlickKit/Tests/FlickCapabilitiesTests/DisplayProbeTests.swift` |
| `DESK/crates/capabilities/src/macos/video.rs` | crates/capabilities/src/macos/video.rs (2 tests) | 2 | ported | `Packages/FlickKit/Tests/FlickCapabilitiesTests/VideoProbeTests.swift` |
| `DESK/crates/cast/src/airplay.rs` | crates/cast/src/airplay.rs (3 tests) | 2 | dropped (pile AirPlay / Chromecast maison supprimée ; spec §4.3 et §5) | — |
| `DESK/crates/cast/src/chromecast.rs` | crates/cast/src/chromecast.rs (3 tests) | 2 | dropped (pile AirPlay / Chromecast maison supprimée ; spec §4.3 et §5) | — |
| `DESK/crates/cast/src/discovery.rs` | crates/cast/src/discovery.rs (4 tests) | 2 | dropped (pile AirPlay / Chromecast maison supprimée ; spec §4.3 et §5) | — |
| `DESK/crates/cast/src/hap.rs` | crates/cast/src/hap.rs (7 tests) | 2 | dropped (pile AirPlay / Chromecast maison supprimée ; spec §4.3 et §5) | — |
| `DESK/crates/cast/src/link.rs` | crates/cast/src/link.rs (4 tests) | 2 | dropped (pile AirPlay / Chromecast maison supprimée ; spec §4.3 et §5) | — |
| `DESK/crates/cast/src/proxy.rs` | crates/cast/src/proxy.rs (5 tests) | 2 | dropped (pile AirPlay / Chromecast maison supprimée ; spec §4.3 et §5) | — |
| `DESK/crates/cast/src/transcode/args.rs` | crates/cast/src/transcode/args.rs (9 tests) | 2 | dropped (pile AirPlay / Chromecast maison supprimée ; spec §4.3 et §5) | — |
| `DESK/crates/cast/src/transcode/job.rs` | crates/cast/src/transcode/job.rs (3 tests) | 2 | dropped (pile AirPlay / Chromecast maison supprimée ; spec §4.3 et §5) | — |
| `DESK/crates/cast/src/transcode/locate.rs` | crates/cast/src/transcode/locate.rs (4 tests) | 2 | dropped (pile AirPlay / Chromecast maison supprimée ; spec §4.3 et §5) | — |
| `DESK/crates/cast/src/transcode/plan.rs` | crates/cast/src/transcode/plan.rs (10 tests) | 2 | dropped (pile AirPlay / Chromecast maison supprimée ; spec §4.3 et §5) | — |
| `DESK/crates/cast/src/transcode/receiver.rs` | crates/cast/src/transcode/receiver.rs (3 tests) | 2 | dropped (pile AirPlay / Chromecast maison supprimée ; spec §4.3 et §5) | — |
| `DESK/crates/cast/src/transcode/session.rs` | crates/cast/src/transcode/session.rs (2 tests) | 2 | dropped (pile AirPlay / Chromecast maison supprimée ; spec §4.3 et §5) | — |
| `DESK/crates/catalog/src/lib.rs` | crates/catalog/src/lib.rs (3 tests) | 1 | ported | `Packages/FlickKit/Sources/FlickCatalog/{Catalog,Aggregated}.swift`, `Packages/FlickKit/Tests/FlickCatalogTests/CatalogTests.swift` (set_local/set_offline/local: chantier 5; person: chantier 3) |
| `DESK/crates/catalog/src/merge.rs` | crates/catalog/src/merge.rs (7 tests) | 1 | ported | `Packages/FlickKit/Sources/FlickCatalog/Merge.swift`, `Packages/FlickKit/Tests/FlickCatalogTests/MergeTests.swift` |
| `DESK/crates/core/src/codes.rs` | crates/core/src/codes.rs (5 tests) | 1 | adapted (4 tests portés ; `error_document_is_up_to_date` devient `everyCodeIsUniqueAndDocumented`, `ERROR_IDENTIFIER.md` n'est pas généré ; `every_documented_code_is_raised_somewhere` reporté au chantier 5, avec une liste d'exceptions : la plupart des codes ne sont levés que par les chantiers 2 à 5 ; FLK-NET-009 (refus ATS) ajouté côté Apple, documenté dans la table de `Codes.swift` comme les autres) | `Packages/FlickKit/Sources/FlickCore/Codes.swift`, `Packages/FlickKit/Tests/FlickCoreTests/CodesTests.swift` |
| `DESK/crates/core/src/error.rs` | crates/core/src/error.rs (4 tests) | 1 | ported | `Packages/FlickKit/Sources/FlickCore/FlickError.swift`, `Packages/FlickKit/Tests/FlickCoreTests/FlickErrorTests.swift` |
| `DESK/crates/core/src/ids.rs` | crates/core/src/ids.rs (2 tests) | 1 | ported | `Packages/FlickKit/Sources/FlickCore/IDs.swift`, `Packages/FlickKit/Tests/FlickCoreTests/IDsTests.swift` |
| `DESK/crates/core/src/media.rs` | crates/core/src/media.rs (2 tests) | 1 | ported | `Packages/FlickKit/Sources/FlickCore/Media.swift`, `Packages/FlickKit/Tests/FlickCoreTests/MediaTests.swift` |
| `DESK/crates/core/src/profile.rs` | crates/core/src/profile.rs (3 tests) | 3 | todo |  |
| `DESK/crates/core/src/server.rs` | crates/core/src/server.rs (2 tests) | 1 | ported | `Packages/FlickKit/Sources/FlickCore/Server.swift`, `Packages/FlickKit/Tests/FlickCoreTests/ServerTests.swift` |
| `DESK/crates/core/src/settings.rs` | crates/core/src/settings.rs (5 tests) | 1 | ported | `Packages/FlickKit/Sources/FlickCore/Settings.swift`, `Packages/FlickKit/Tests/FlickCoreTests/SettingsTests.swift` |
| `DESK/crates/core/src/stream.rs` | crates/core/src/stream.rs (3 tests) | 1 | ported | `Packages/FlickKit/Sources/FlickCore/Stream.swift`, `Packages/FlickKit/Tests/FlickCoreTests/StreamTests.swift` |
| `DESK/crates/core/src/text.rs` | crates/core/src/text.rs (3 tests) | 1 | ported | `Packages/FlickKit/Sources/FlickCore/TextRules.swift`, `Packages/FlickKit/Tests/FlickCoreTests/TextRulesTests.swift` |
| `DESK/crates/flickdd/src/api.rs` | crates/flickdd/src/api.rs (2 tests) | 5 | todo |  |
| `DESK/crates/flickdd/src/engine.rs` | crates/flickdd/src/engine.rs (1 test) | 5 | todo |  |
| `DESK/crates/flickdd/src/files.rs` | crates/flickdd/src/files.rs (4 tests) | 5 | todo |  |
| `DESK/crates/flickdd/src/relay.rs` | crates/flickdd/src/relay.rs (3 tests) | 5 | todo |  |
| `DESK/crates/flickdd/src/seal.rs` | crates/flickdd/src/seal.rs (3 tests) | 5 | todo |  |
| `DESK/crates/flickdd/tests/download.rs` | crates/flickdd/tests/download.rs (9 tests) | 5 | todo |  |
| `DESK/crates/flickserver/src/invite.rs` | crates/flickserver/src/invite.rs (13 tests) | 5 | todo |  |
| `DESK/crates/flickserver/src/key.rs` | crates/flickserver/src/key.rs (4 tests) | 5 | todo |  |
| `DESK/crates/flicksync/src/connection.rs` | crates/flicksync/src/connection.rs (5 tests) | 5 | todo |  |
| `DESK/crates/flicksync/src/diagnose.rs` | crates/flicksync/src/diagnose.rs (4 tests) | 5 | todo |  |
| `DESK/crates/flicksync/src/errors.rs` | crates/flicksync/src/errors.rs (1 test) | 5 | todo |  |
| `DESK/crates/flicksync/src/protocol.rs` | crates/flicksync/src/protocol.rs (9 tests) | 5 | todo |  |
| `DESK/crates/flicksync/src/room.rs` | crates/flicksync/src/room.rs (7 tests) | 5 | todo |  |
| `DESK/crates/flicksync/src/sync.rs` | crates/flicksync/src/sync.rs (22 tests) | 5 | todo |  |
| `DESK/crates/flicksync/tests/diagnose.rs` | crates/flicksync/tests/diagnose.rs (7 tests) | 5 | todo |  |
| `DESK/crates/flicksync/tests/session.rs` | crates/flicksync/tests/session.rs (4 tests) | 5 | todo |  |
| `DESK/crates/mpv/src/node.rs` | crates/mpv/src/node.rs (2 tests) | 2 | ported (`MPVNode`, enum Swift pur sans tableau d'octets, lu comme `.none` et jamais envoyé ; conversion vers et depuis `mpv_node` dans `MPVNode+C.swift` ; `pathLookup` et `roundtripThroughCRepresentation` portés, plus `roundtripKeepsEveryCase`) | `Packages/FlickKit/Sources/FlickPlayer/MPV/{MPVNode,MPVNode+C}.swift` ; `Packages/FlickKit/Tests/FlickPlayerTests/{MPVNodeTests,MPVNodeCTests}.swift` |
| `DESK/crates/mpv/src/render.rs` | crates/mpv/src/render.rs (1 test) | 2 | adapted (rendu par `wid` sur `CAMetalLayer` via MoltenVK, sans API de rendu ni contexte OpenGL ; le test `create_opengl_without_gl_context_fails_cleanly` n'a plus d'objet. La voie PiP « render API » n'est pas retenue : voir « Spike MPVKit ». L'image suit les changements de taille du calque (fenêtre, plein écran, rotation) : R-T16-2, voir « Spike MPVKit ») | `Packages/FlickKit/Sources/FlickPlayer/MPV/{MPVMetalLayer,MPVResizeSync}.swift` ; `Packages/FlickKit/Tests/FlickPlayerTests/{MPVResizeSyncTests,MPVEngineTests}.swift` (`theVideoOutputFollowsALayerResize`) |
| `DESK/crates/net/src/lib.rs` | crates/net/src/lib.rs (4 tests) | 1 | ported | Packages/FlickKit/Sources/FlickNet/{HTTPClient,Redact,URLJoin}.swift, Sources/FlickTestSupport/StubURLProtocol.swift; Tests/FlickNetTests/NetTests.swift. `ipFamily`: adapted (URLSession ne force pas la famille IP); proxy credentials: passed in the proxy dictionary and answered to the proxy's challenge, not verifiable against a live proxy here; connect timeout capped at 10 s: adapted (single request timeout) |
| `DESK/crates/playback/src/tests.rs` | crates/playback/src/tests.rs (27 tests) | 2 | ported | `Packages/FlickKit/Tests/FlickPlaybackTests/DecideTests.swift` (27 ports with `engine: .desktopParity`, plus `mpvWithoutHDROutputTonemapsAndSaysWhy`, `mpvWithoutHDROutputReshapesDolbyVisionToSDRAndSaysWhy`, `onlyDesktopParitySkipsTheEngineStep`, `trackRequestJSONIsTaggedByType` and `unplayableMessageListsOnlyBlockingReasons`), fixtures in `Tests/FlickPlaybackTests/Fixtures.swift` |
| `DESK/crates/player/src/options.rs` | crates/player/src/options.rs (10 tests) | 2 | adapted (MPVKit 1.1.0-n9.0.2 n'a ni `alimiter`, ni `acompressor`, ni `loudnorm`, ni l'encodeur `ac3` : boost = `lavfi=[volume=…dB]` seul, test renommé `volumeBoostAddsGainOnlyWhenEnabled` ; normalisation ignorée ; `lavcac3enc` jamais émis. `hwdec` `auto-safe` / `auto-copy-safe` → `videotoolbox` / `videotoolbox-copy`, aussi dans les options par fichier quand la limite d'affichage est active ; police par défaut « Helvetica Neue » ; options d'init de `engine.rs` + `gpu-api=vulkan`, `gpu-context=moltenvk` et tous les `load-*=no` du spike ; `runtime(_:playing:pip:)` applique `pipSubtitleScale` ; les options mpv de l'utilisateur ne peuvent pas rouvrir Lua ni une config : `osc`, `ytdl`, `script(s)`, `include`, `config`, `config-dir` et `load-*` sont écartées, R-T9-1, sous toutes leurs graphies (`no-…`, `--…`, suffixes `-add` / `-append` / `-set` / `-pre` / `-clr` / `-remove` / `-toggle`), tâche 10 ; sans encodeur `ac3` (`MPVAbilities.ac3Encoder = false`), le moteur de décision ne planifie plus le réencodage AC3, R-T9-2) | `Packages/FlickKit/Sources/FlickPlayer/MPV/MPVOptions.swift` ; `Packages/FlickKit/Tests/FlickPlayerTests/MPVOptionsTests.swift` (10 ports, plus `volumeLevellingEmitsNoFilterThisBuildLacks`, `ac3ReencodeIsNeverEmitted`, `reencodedPlanIsSetUpAsPCM`, `extrasCannotReenableLua`, `listSpellingsOfOtherOptionsStillPass`, `initOptionsNeverLoadScriptsOrUserConfig`, `extraMPVOptionsComeLastSoTheyWin`, `fontsDirComesBeforeTheUsersOptions`, `pipEnlargesSubtitlesByTheDesktopFactor`) |
| `DESK/crates/player/src/presenter/macos.rs` | crates/player/src/presenter/macos.rs (3 tests) | 2 | dropped (Video presentation supprimée ; spec §5) | — |
| `DESK/crates/player/src/presenter/mod.rs` | crates/player/src/presenter/mod.rs (2 tests) | 2 | dropped (Video presentation supprimée ; spec §5) | — |
| `DESK/crates/player/src/reconcile.rs` | crates/player/src/reconcile.rs (4 tests) | 2 | ported | `Packages/FlickKit/Sources/FlickPlayer/Reconcile.swift` (codes dans `Sources/FlickPlayback/ReasonCode.swift`) ; `Packages/FlickKit/Tests/FlickPlayerTests/ReconcileTests.swift` |
| `DESK/crates/player/src/tracks.rs` | crates/player/src/tracks.rs (1 test) | 2 | ported | `Packages/FlickKit/Sources/FlickPlayer/Track.swift`, `Packages/FlickKit/Sources/FlickPlayer/MPV/MPVTracks.swift` (`mpv_id` → `engineID`) ; `Packages/FlickKit/Tests/FlickPlayerTests/MPVTracksTests.swift` |
| `DESK/crates/providers/jellyfin/src/auth.rs` | crates/providers/jellyfin/src/auth.rs (1 test) | 1 | ported | `Packages/FlickKit/Sources/FlickProviders/Jellyfin/JellyfinAuth.swift`; `Packages/FlickKit/Sources/FlickProviders/Jellyfin/JellyfinIdentity.swift`; `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinAuthTests.swift` |
| `DESK/crates/providers/jellyfin/src/map.rs` | crates/providers/jellyfin/src/map.rs (2 tests) | 1 | ported | `Packages/FlickKit/Sources/FlickProviders/Jellyfin/JellyfinMap.swift`; `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinMapTests.swift` |
| `DESK/crates/providers/jellyfin/src/profile.rs` | crates/providers/jellyfin/src/profile.rs (3 tests) | 3 | ported | `Packages/FlickKit/Sources/FlickProviders/Jellyfin/JellyfinDeviceProfile.swift`; `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinProfileTests.swift` |
| `DESK/crates/providers/jellyfin/tests/genres.rs` | crates/providers/jellyfin/tests/genres.rs (3 tests) | 1 | ported | `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinGenresTests.swift` |
| `DESK/crates/providers/jellyfin/tests/libraries.rs` | crates/providers/jellyfin/tests/libraries.rs (1 test) | 1 | ported | `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinLibrariesTests.swift` |
| `DESK/crates/providers/jellyfin/tests/live.rs` | crates/providers/jellyfin/tests/live.rs (3 tests) | 1 | adapted (read-only against any real server: playback info and a bounded 1 KiB direct-stream GET; the report round trip needs FLICK_LIVE_WRITE=1 and restores the resume point) | `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinLiveTests.swift` |
| `DESK/crates/providers/jellyfin/tests/people.rs` | crates/providers/jellyfin/tests/people.rs (4 tests) | 3 | ported | `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinPeopleTests.swift` |
| `DESK/crates/providers/jellyfin/tests/public_users.rs` | crates/providers/jellyfin/tests/public_users.rs (1 test) | 3 | ported | `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinPublicUsersTests.swift` |
| `DESK/crates/providers/plex/src/map.rs` | crates/providers/plex/src/map.rs (1 test) | 1 | ported | `Packages/FlickKit/Sources/FlickProviders/Plex/PlexMap.swift`; `Packages/FlickKit/Sources/FlickProviders/Plex/PlexDTO.swift`; `Packages/FlickKit/Tests/FlickProvidersTests/PlexMapTests.swift` |
| `DESK/crates/providers/plex/src/playback.rs` | crates/providers/plex/src/playback.rs (1 test) | 2 | ported | `Packages/FlickKit/Sources/FlickProviders/Plex/PlexPlayback.swift`; `Packages/FlickKit/Sources/FlickProviders/Plex/PlexDTO.swift`; `Packages/FlickKit/Tests/FlickProvidersTests/PlexPlaybackTests.swift` |
| `DESK/crates/providers/plex/src/watchlist.rs` | crates/providers/plex/src/watchlist.rs (1 test) | 3 | ported | `Packages/FlickKit/Sources/FlickProviders/Plex/PlexWatchlist.swift`; `Packages/FlickKit/Tests/FlickProvidersTests/PlexWatchlistTests.swift` |
| `DESK/crates/providers/plex/tests/genres.rs` | crates/providers/plex/tests/genres.rs (3 tests) | 1 | ported | `Packages/FlickKit/Tests/FlickProvidersTests/PlexGenresTests.swift` |
| `DESK/crates/providers/plex/tests/home.rs` | crates/providers/plex/tests/home.rs (3 tests) | 1 | adapted (n'envoie plus le jeton du compte aux serveurs partagés; sondes `/identity` sans jeton; adresses http/https seulement) | `Packages/FlickKit/Sources/FlickProviders/Plex/PlexAuth.swift`; `Packages/FlickKit/Sources/FlickProviders/Plex/PlexIdentity.swift`; `Packages/FlickKit/Tests/FlickProvidersTests/PlexHomeTests.swift` (+ `PlexAuthTests.swift`: PIN, discovery, token hygiene) |
| `DESK/crates/providers/plex/tests/live.rs` | crates/providers/plex/tests/live.rs (4 tests) | 1 | adapted (playback / decision / timeline / admin steps arrive with chantiers 2 and 5; the plex.tv and actor checks also need FLICK_PLEX_ACCOUNT_TOKEN / FLICK_PLEX_ACTOR; whole suite skipped without FLICK_PLEX_URL) | `Packages/FlickKit/Tests/FlickProvidersTests/PlexLiveTests.swift` |
| `DESK/crates/providers/plex/tests/people.rs` | crates/providers/plex/tests/people.rs (6 tests) | 3 | ported | `Packages/FlickKit/Sources/FlickProviders/Plex/PlexProvider.swift`; `Packages/FlickKit/Tests/FlickProvidersTests/PlexPeopleTests.swift` |
| `DESK/crates/providers/plex/tests/watchlist.rs` | crates/providers/plex/tests/watchlist.rs (6 tests) | 3 | ported | `Packages/FlickKit/Tests/FlickProvidersTests/PlexWatchlistTests.swift` |
| `DESK/crates/providers/tmdb/tests/tmdb.rs` | crates/providers/tmdb/tests/tmdb.rs (14 tests) | 3 | todo |  |
| `DESK/crates/storage/src/cache.rs` | crates/storage/src/cache.rs (2 tests) | 1 | ported | `Packages/FlickKit/Sources/FlickStorage/MetadataCache.swift` |
| `DESK/crates/storage/src/images.rs` | crates/storage/src/images.rs (4 tests) | 1 | ported | `Packages/FlickKit/Sources/FlickStorage/ImageCache.swift` |
| `DESK/crates/storage/src/lib.rs` | crates/storage/src/lib.rs (5 tests) | 1 | ported | `Packages/FlickKit/Sources/FlickStorage/{Store,Paths,JSONStore}.swift` |
| `DESK/crates/storage/src/pin.rs` | crates/storage/src/pin.rs (12 tests) | 3 | todo |  |
| `DESK/crates/storage/src/profiles.rs` | crates/storage/src/profiles.rs (17 tests) | 3 | todo |  |
| `DESK/crates/storage/src/secrets.rs` | crates/storage/src/secrets.rs (2 tests) | 1 | adapted (Keychain, one item per key, no vault) | `Packages/FlickKit/Sources/FlickStorage/Secrets.swift` |
| `DESK/ui/src/lib/intro.test.ts` | ui/src/lib/intro.test.ts (3 tests) | 4 | todo |  |
| `DESK/ui/src/lib/history.test.ts` | ui/src/lib/history.test.ts (1 test) | 1 | ported | `Packages/FlickKit/Tests/FlickUITests/NavigationTests.swift` (`hasAppHistoryIsTrueOnlyPastTheFirstInAppEntry`) |
| `DESK/ui/src/lib/format.test.ts` | ui/src/lib/format.test.ts (5 tests) | 1 | ported | `Packages/FlickKit/Tests/FlickUITests/FormatTests.swift` |
| `DESK/ui/src/lib/profiles.test.ts` | ui/src/lib/profiles.test.ts (9 tests) | 3 | todo |  |
| `DESK/ui/src/lib/updates.test.ts` | ui/src/lib/updates.test.ts (5 tests) | 1 | dropped (mise à jour intégrée supprimée : App Store ; spec §5) | — |
| `DESK/ui/src/lib/person.test.ts` | ui/src/lib/person.test.ts (8 tests) | 3 | todo |  |
| `DESK/ui/src/lib/favorites.test.ts` | ui/src/lib/favorites.test.ts (2 tests) | 3 | todo |  |
| `DESK/ui/src/features/watch/RoomParts.test.tsx` | ui/src/features/watch/RoomParts.test.tsx (2 tests) | 5 | todo |  |
| `DESK/ui/src/features/watch/ChatBanner.test.ts` | ui/src/features/watch/ChatBanner.test.ts (6 tests) | 5 | todo |  |
| `DESK/ui/src/features/downloads/format.test.ts` | ui/src/features/downloads/format.test.ts (6 tests) | 5 | todo |  |

## Lecteur : comportements de `PlayerView`

Chantier 2, tâche 2. Un comportement observable de `features/player/PlayerView.tsx` par ligne, avec les nombres du desktop (global constraints : 3,5 s, ±10 s, 30 s, 12 s, 3 s). Les boutons Watch room / Chat (Watch Together), le LocalBadge et le mode Flick Frame relèvent des chantiers 4 et 5 et n'ont pas de ligne ici.

| Desktop | Élément | Chantier | Statut | Swift |
|---|---|---|---|---|
| `DESK/ui/src/features/player/PlayerView.tsx` | Masquage des commandes après 3,5 s (`HIDE_AFTER`) de lecture ; toute touche ou mouvement les rappelle ; elles restent en pause, au chargement et quand un panneau est ouvert ; curseur masqué avec elles | 2 | ported (curseur masqué avec les commandes sur macOS, `pointerVisibility` ; iPadOS masque seul le pointeur immobile) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`poke`, `chromeVisible`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift` ; `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`chromeHidesAfter3500msOnlyWhilePlayingAndNoPanelIsOpen`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Back 10 seconds / Forward 10 seconds (±10 s, `SEEK_STEP`, saut optimiste de la barre) | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`seek(by:)`, `PlaybackFlow.seekStepMs`), `Packages/FlickKit/Sources/FlickUI/Features/Player/TransportButtons.swift` ; `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`seekStepsTenSecondsAndJumpsAtOnce`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Poster avant la première image (fond d'écran de l'élément, flou, 40 % d'opacité, fondu de 0,6 s dès que `started`) | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift` (`picture`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Spinner (phases loading et buffering, sans erreur) | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift` (`picture`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Skip Intro / Skip Recap / Skip Credits (repères du serveur, bouton ou saut automatique selon *Intros and recaps* et *Credits*, actif jusqu'à 1 s avant la fin du repère ; les crédits laissent la place à Up Next quand il y a un épisode suivant) | 2 | ported | `Packages/FlickKit/Sources/FlickPlayer/PlaybackFlow.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/SkipButton.swift` ; `Packages/FlickKit/Tests/FlickPlayerTests/PlaybackFlowTests.swift` (`creditsSkipOnlyWithoutANextEpisode`, `markerEndsOneSecondEarly`), `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`autoSkipSeeksToTheMarkerEnd`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Le bouton Skip reste affiché 12 s (`SKIP_SHOWN`), puis revient avec les commandes | 2 | ported (bouton primaire en bas à droite, au-dessus de la bande de la barre ; il prend le focus de la télécommande en arrivant, tvOS) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`skipExpired`, `skipButtonVisible`), `Packages/FlickKit/Sources/FlickUI/Features/Player/SkipButton.swift` ; `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`autoSkipSeeksToTheMarkerEnd`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Skip de preroll (prerolls du serveur cherchés 3 s au plus, `PREROLL_LOOKUP_MS`, avant un début de titre ; bouton Skip et bouton de transport Skip ; un preroll qui échoue ne bloque pas le titre ; jamais rapporté au serveur) | 2 | ported (bouton Skip : `SkipButton`, bouton de transport : tâche 14 ; un échec de la recherche vaut aucun preroll ; une erreur en cours de preroll passe aussi au clip suivant) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`start`, `advancePreroll`, `prerollSkipVisible`), `Packages/FlickKit/Sources/FlickUI/Features/Player/SkipButton.swift` ; `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`endedAdvancesPrerollsThenTheTitle`, `prerollLookupGivesUpAfterThreeSeconds`, `aFailingPrerollNeverBlocksTheTitle`, `prerollSkipGoesToTheNextClip`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Up Next (carte « Up next » : vignette, `S1 E2 · titre`, Next Episode, View Credits ; fenêtre de 30 s avant la fin, `NEXT_UP_WINDOW`, ou dès le début des crédits ; masquée par *Next episode* des notifications) | 2 | ported (carte de 336 pt sur le verre du menu, D10 ; entre de 40 pt à droite, ressort 260 / 30 ; « S1 E2 · titre » comme `episodeLabel`) | `Packages/FlickKit/Sources/FlickPlayer/PlaybackFlow.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`nextUpVisible`, `dismissNextUp`), `Packages/FlickKit/Sources/FlickUI/Features/Player/NextUpCard.swift` ; `PlaybackFlowTests` (`nextUpShowsAtCreditsOrThirtySecondsBeforeTheEnd`, `nextUpRespectsTheNotificationSetting`), `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`viewCreditsDismissesUpNextAndItsCountdown`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Compte à rebours d'Up Next (*Play next episode automatically* + *Countdown* : le bouton Next Episode se remplit sur la durée, puis l'épisode suivant démarre ; jamais dans une salle Watch Together) | 2 | ported (Next Episode se remplit seconde par seconde, linéairement, sur l'horloge du modèle ; par paliers sans animation ; pas encore de salle Watch Together, chantier 5) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`countdown`), `Packages/FlickKit/Sources/FlickUI/Features/Player/NextUpCard.swift` (`fill`), `Packages/FlickKit/Sources/FlickUI/Components/FlickButton.swift` (`fill`) ; `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`countdownStartsOnceThenPlaysTheNextEpisode`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Fin de lecture (`ended` : preroll suivant, épisode suivant si lecture automatique, sinon retour) | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`handleEnded`) ; `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`endedAdvancesPrerollsThenTheTitle`, `endedLeavesWhenNoNextOrAutoplayOff`, `endedPlaysTheNextEpisodeWithAutoplay`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Previous episode / Next episode (boutons de transport, lus dans `adjacent`) | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`playPrevious`, `playNext`), `Packages/FlickKit/Sources/FlickUI/Features/Player/TransportButtons.swift` |
| `DESK/ui/src/features/player/PlayerView.tsx` | Épisode suivant sans quitter la fenêtre (le plein écran et le PiP passent d'un épisode au suivant, `handoff`) | 2 | ported (le changement d'élément se fait sur place, `PlayerModel.switchTo` ; `fullscreen` et `pipActive` restent tels quels ; *Fullscreen on play* ne joue qu'à l'ouverture) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`restart`, `fullscreen`, `pipActive`) ; `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`switchingEpisodeKeepsFullscreenAndPiP`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | EndsAt (« Ends at 21:42 » à droite du titre, recalculé chaque seconde ; ignore la vitesse de lecture) | 2 | ported (recalculé à chaque seconde de position) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerBottomBar.swift` (`titleLine`), `Packages/FlickKit/Sources/FlickUI/Components/Format.swift` (`endTime`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Info-bulle de chapitre (au survol de la barre : titre ou « Chapter N », heure de début) | 2 | ported (au survol : macOS, pointeur de l'iPad) | `Packages/FlickKit/Sources/FlickUI/Features/Player/Timeline.swift` |
| `DESK/ui/src/features/player/PlayerView.tsx` | Repères sur la barre (zones des repères du serveur à 20 % de blanc, traits de chapitre à 50 % de noir, tampon à 30 %) | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/Timeline.swift` |
| `DESK/ui/src/features/player/PlayerView.tsx` | Ressort de la barre de lecture (raideur 380, amortissement 42) ; barre de 4 pt, 6 pt au focus ou au survol | 2 | ported (ressort simulé à chaque image, `SpringFollower` : la cible bouge en continu pendant la lecture) | `Packages/FlickKit/Sources/FlickUI/Features/Player/Timeline.swift` (`SpringFollower`), `Packages/FlickKit/Sources/FlickUI/Design/Motion.swift` |
| `DESK/ui/src/features/player/PlayerView.tsx` | Ressort de la barre du bas (raideur 300, amortissement 34) ; carte Up Next à 260 / 30 | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift`, `Packages/FlickKit/Sources/FlickUI/Design/Motion.swift` (`playerBar`, `panel` pour Up Next), `Packages/FlickKit/Sources/FlickUI/Features/Player/NextUpCard.swift` |
| `DESK/ui/src/features/player/PlayerView.tsx` | Volume (Mute / Unmute, barre à ressort 520 / 44 qui suit la main puis le moteur, pas de ±5 à la manette, brouillon abandonné après 700 ms) | 2 | ported (tvOS : la barre est un seul élément, Sélection coupe le son, et les boutons voisins s'effacent tant qu'elle a le focus pour lui laisser gauche / droite) | `Packages/FlickKit/Sources/FlickUI/Features/Player/VolumeControl.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`setVolume`, `setMuted`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Position et durée (horloge écoulée, durée restante `−`, valeur de la barre pendant le glissement) | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerBottomBar.swift` (`timelineRow`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Titre et sous-titre du lecteur (série, `S1 E2 · titre` ou année) et ServerBadge | 2 | ported (LocalBadge : chantier 5) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerBottomBar.swift` (`titleLine`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Écran d'erreur (« Playback stopped », message, bouton Back, focus automatique) | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift` (`ErrorScreen`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Double-clic plein écran (double-clic sur le fond de la vidéo, pas sur un bouton) | 2 | adapted (macOS seulement, D13 : ailleurs le lecteur est toujours plein écran ; double-clic sur l'image, pas sur un contrôle ; chaque clic rappelle aussi les commandes) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift` (`picture`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`toggleFullscreen`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Full screen / Exit full screen (bouton ; suit la sortie du plein écran par Échap ou le bouton vert) | 2 | adapted (macOS seulement, D13 ; `NSWindow.toggleFullScreen` le temps de la lecture, la fenêtre revient comme à l'ouverture du lecteur ; le bouton vert ou un refus d'AppKit remettent l'état à celui de la fenêtre ; Échap (Retour) sort d'abord du plein écran, puis du lecteur) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerFullscreen.swift` (`WindowFullscreen`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerBottomBar.swift` (`options`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerInput.swift` ; `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`backClosesEpisodesOnTheirButtonThenLeavesFullScreenThenThePlayer`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Bouton Back (en haut à gauche) et touche Retour | 2 | ported (bouton pour le pointeur et le toucher, absent sur tvOS où Menu fait Retour ; Échap et ⌘[ ; un dialogue ouvert passe d'abord) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift` (`PlayerKeys`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerInput.swift` |
| `DESK/ui/src/features/player/PlayerView.tsx` | Modèle télécommande (focus sur la barre ; gauche / droite ±10 s ; Entrée pause ; Haut ouvre le menu ; Bas atteint les boutons ; commandes masquées : toute touche les montre, gauche / droite sautent aussitôt) | 2 | ported (`onKeyPress` sur macOS / iPad, `onMoveCommand`, `onPlayPauseCommand`, `onExitCommand` sur tvOS ; la barre de lecture a le focus par défaut et le reprend quand les commandes se masquent) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerInput.swift` (`PlayerModel.handle`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift` (`PlayerKeys`) ; `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`theFirstKeyWithHiddenControlsOnlyShowsThem`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Touches multimédia (Play / pause, saut de N secondes) | 2 | todo |  |
| `DESK/ui/src/features/player/PlayerView.tsx` | Bouton « Audio, subtitles and playback info » (ouvre le menu unique ; l'icône tourne de 90°) | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerBottomBar.swift` (`options`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift` (`menu`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Bouton Episodes (ouvre EpisodesPanel ; seulement pour un épisode, caché aux invités d'une salle) | 2 | ported (Retour depuis le panneau rend le focus au bouton ; salles : chantier 5) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerBottomBar.swift` (`options`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift` (`episodes`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerInput.swift` (`focusEpisodes`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Bouton Cast (ouvre le choix du récepteur ; absent d'un preroll) | 2 | adapted (bouton AirPlay natif `AVRoutePickerView` ; aucun sélecteur sur tvOS, l'Apple TV est un récepteur : D16 ; spec §4.3 ; libellé « Cast », blanc, 36 pt, avant Episodes comme au desktop ; vidéo d'abord, `prioritizesVideoDevices`) | `Packages/FlickKit/Sources/FlickUI/Features/Player/RoutePickerButton.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerBottomBar.swift` (`options`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Bouton Picture in Picture (fenêtre entière réduite, `window_pip`) | 2 | adapted (entre le menu et le plein écran, comme au desktop ; macOS : ouvre le mini-lecteur, quel que soit l'engin ; iOS / iPadOS / tvOS : PiP système, directement sur la source de l'engin ou après relance sur AVPlayer à la même position, sinon bouton désactivé « Picture in Picture is not available for this file », D15, sans jamais demander de transcodage ; pas de bouton sur un appareil sans PiP, `isPictureInPictureSupported` faux, cas du simulateur iPhone ; un second appui arrête le PiP ; un échec s'affiche en toast, FLK-PLR-008 ; sous PiP système, l'épisode suivant se lance pour le PiP) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerBottomBar.swift` (`pictureInPicture`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`pictureInPicture`, `startSystemPictureInPicture`, `miniPlayer`, `systemPiP`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PiPController.swift` ; `Packages/FlickKit/Tests/FlickUITests/PictureInPictureTests.swift` |
| `DESK/ui/src/features/player/PlayerView.tsx` | Surcouche du PiP (titre, Back to the full player, Stop, ±10 s, Play / Pause, barre ; au survol seulement ; double-clic ou Retour revient au lecteur) | 2 | adapted (macOS seulement, sur le mini-lecteur : noir à 35 %, marge 8, titre 12 pt, boutons 32 pt à fond noir 40 % / 60 % au survol, Play / Pause plus grand, horloges 11 pt ; au survol ou en pause, fondu 0,2 s ; le reste de la fenêtre la déplace, `WindowDragGesture` ; double-clic, Retour ou Échap reviennent au lecteur ; touches : Espace / Entrée pause, gauche / droite ±10 s ; curseur jamais masqué ; ajout : bouton du PiP système quand il est possible. iOS / tvOS : la surcouche est celle du PiP système) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PiPOverlay.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift` (`miniPlayer`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerInput.swift` (`handleInMiniPlayer`) ; `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`miniPlayerEnlargesSubtitlesAndBackReturnsToTheFullPlayer`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Dégradés de lisibilité (haut 45 %, bas 72 %) et fondu des commandes | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift` (`chrome`) |
| `DESK/ui/src/features/player/PlayerView.tsx` | Cycle de session (`play` à l'ouverture avec la position de départ, `stop` à la fermeture, plein écran rendu en quittant) | 2 | ported (lecture au démarrage, `stop` en quittant, P4 : `AppModel.commit` avec la position, ou « vu » dès le début d'Up Next, crédits ou 30 s avant la fin, R-T13-1 ; une lecture lancée dans une autre fenêtre arrête celle-ci, qui ne touche plus la session, D8 ; plein écran rendu en quittant sur macOS, paysage rendu sur iPhone) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`start`, `leave`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerFullscreen.swift` (`restore`, `release`) ; `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`leavingCommitsTheProgressSoHomeReloads`) |

## Lecteur : pages du `PlayerMenu`

| Desktop | Élément | Chantier | Statut | Swift |
|---|---|---|---|---|
| `DESK/ui/src/features/player/PlayerMenu.tsx` | Page racine (Audio, Subtitles, Video si plusieurs pistes vidéo, Display resolution, Network limit, Playback Info, avec la valeur courante ; les pages glissent, la carte change de hauteur ; Retour ou Gauche revient à la ligne d'origine) | 2 | ported (`PlayerMenu.rows`, fonction pure ; ±48 pt, flou 4 pt, ressort `panel` ; la hauteur de la carte suit la page affichée ; Retour / Gauche : `PlayerModel.handle`, `menuPage`) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerMenu.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerInput.swift` ; `Packages/FlickKit/Tests/FlickUITests/PlayerMenuTests.swift` (`menuRowsMatchTheDesktop`), `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`playerMenuBackAndLeftReturnToTheRoot`) |
| `DESK/ui/src/features/player/PlayerMenu.tsx` | Audio (liste des pistes : langue — titre, codec · canaux · Forced / External ; « No tracks. ») | 2 | ported (pistes de l'engin, choisies par leur id d'engin, `selectTrack` : la session n'a pas d'entrée par flux serveur pour l'audio ; nom de langue par `Locale`) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerMenuPages.swift` (`TrackPage`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerMenu.swift` (`label`) ; `Packages/FlickKit/Tests/FlickUITests/PlayerMenuTests.swift` (`playerMenuTrackLabelsFollowTheDesktop`) |
| `DESK/ui/src/features/player/PlayerMenu.tsx` | Audio › Volume Boost / Boost (interrupteur + curseur 110–300 %, pas de 10 ; désactivé sur un bitstream) | 2 | adapted (désactivé aussi sur AVPlayer avec « Not available with the system player. » : D14 ; appliqué à chaud ; gain seul, sans limiteur : R-T1-1) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerMenuPages.swift` (`BoostBlock`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerMenu.swift` (`boostUnavailable`) ; `Packages/FlickKit/Tests/FlickUITests/PlayerMenuTests.swift` (`playerMenuBoostIsOffWhereItCannotWork`), `Packages/FlickKit/Tests/FlickUITests/PlayerModelTests.swift` (`playerMenuBoostAppliesLive`) |
| `DESK/ui/src/features/player/PlayerMenu.tsx` | Subtitles (Off + pistes, texte et image) | 2 | adapted (liste les flux de sous-titres du serveur pour la version décidée, avec SDH, et choisit par `PlayerSession.selectSubtitle(streamIndex:)` : sur AVPlayer, un PGS / ASS / externe relance sur mpv) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerMenuPages.swift` (`SubtitlePage`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`subtitleStreams`, `pickSubtitle`) |
| `DESK/ui/src/features/player/PlayerMenu.tsx` | Video (choix de la piste vidéo, seulement si plusieurs) | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerMenuPages.swift` (`TrackPage`) |
| `DESK/ui/src/features/player/PlayerMenu.tsx` | Display resolution (limite d'image côté client, appliquée à chaud, sans nouvelle demande au serveur ; seules les tailles atteignables) | 2 | adapted (réglage conservé sur toutes les plateformes : D12 ; la note dit « this device » hors macOS : R-T13-2) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerMenuPages.swift` (`ResolutionPage`) |
| `DESK/ui/src/features/player/PlayerMenu.tsx` | Network limit (paliers de débit avec la résolution entre parenthèses ; relance la lecture à la même position, mêmes pistes) | 2 | ported (enregistre puis `PlayerSession.reload` ; erreur dans un toast) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerMenuPages.swift` (`QualityPage`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`pickQuality`) |
| `DESK/ui/src/features/player/PlayerMenu.tsx` | Playback Info (étiquette de stratégie, Picture, Sound, Decoding, Server, remarques `degraded` / `blocking` ; « Negotiating with the server… » en attendant la décision) | 2 | adapted (ligne Player ajoutée : mpv ou « System player (AVPlayer) », D4) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlaybackInfoPage.swift` |
| `DESK/ui/src/features/player/PlayerMenu.tsx` | Playback Info › Technical Details (Measured now, Decision steps, Applied engine options, Presenter ; mesures relues chaque seconde ; en-têtes d'auth `<redacted>`) | 2 | adapted (page « debug overlay Advanced » : D21 ; `stats()` relu chaque seconde sur l'horloge du modèle tant que la page est ouverte, « — » avant la première mesure ; sur AVPlayer le débit est celui du flux, vidéo et audio, « stream ») | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlaybackInfoPage.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`sampleStats`) ; `Packages/FlickKit/Tests/FlickUITests/PlayerMenuTests.swift` (`playerMenuMeasuresShowDashesUntilRead`) |
| `DESK/ui/src/features/player/PlayerMenu.tsx` | Carte du menu (noir à 75 %, rayon 2xl) | 2 | adapted (verre `.flickGlass` teinté sombre ; noir 75 % si *Frosted glass* est désactivé : D10) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerMenu.swift` (`MenuCard`) |
| `DESK/ui/src/features/player/EpisodesPanel.tsx` | EpisodesPanel (saisons en puces, épisodes avec vignette, progression, épisode courant ; choisir un épisode change la lecture) | 2 | ported (même carte que le menu, D10 ; « Now playing » sur l'épisode courant, coche sur les vus, progression ; la télécommande arrive sur l'épisode courant, tvOS ; la liste défile au-delà de 45 % de la fenêtre) | `Packages/FlickKit/Sources/FlickUI/Features/Player/EpisodesPanel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift` (`episodes`) |
| `DESK/ui/src/features/player/CastPanel.tsx` | CastMenu / CastPairing / CastFailure / CastOverlay (liste, saisie de PIN HAP, échec avec Retry / Resume here, surcouche de contrôle) | 2 | adapted (système AirPlay : routes du système, plus d'appairage ni de panneau maison ; spec §4.3 ; CastMenu → sélecteur système, CastOverlay → « Casting to … » sur fond noir 90 % avec la barre du lecteur, CastFailure → toast FLK-CAST-005 et reprise ici à la même position, CastPairing → appairage du système) | `Packages/FlickKit/Sources/FlickUI/Features/Player/RoutePickerButton.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift` (`CastingOverlay`), `Packages/FlickKit/Sources/FlickPlayer/AirPlayCoordinator.swift` ; `Packages/FlickKit/Tests/FlickPlayerTests/AirPlayCoordinatorTests.swift` |

## Lecteur : store et session

| Desktop | Élément | Chantier | Statut | Swift |
|---|---|---|---|---|
| `DESK/ui/src/features/player/store.ts` | Position interpolée entre les rapports à 4 Hz (une valeur animée, jamais plus d'1 s d'avance, `MAX_AHEAD_MS`) ; horloge arrêtée hors de la phase playing | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlaybackClock.swift` ; `Packages/FlickKit/Tests/FlickUITests/PlaybackClockTests.swift` (`clockNeverRunsMoreThanASecondAhead`) |
| `DESK/ui/src/features/player/store.ts` | Recul périmé ignoré (un événement d'état de moins de 500 ms de retard, `STALE_MS`, ne fait jamais reculer la position pendant la lecture) | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlaybackClock.swift` ; `Packages/FlickKit/Tests/FlickUITests/PlaybackClockTests.swift` (`staleBackstepIsIgnoredWhilePlaying`) |
| `DESK/ui/src/features/player/store.ts` | Saut optimiste (`seekTo` : la barre saute avant la réponse du moteur, bornée à la durée) | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlaybackClock.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`seek(to:)`) ; `PlaybackClockTests` (`seekJumpsAtOnceWithinTheTitle`) |
| `DESK/ui/src/features/player/store.ts` | État du lecteur (phase, `started`, durée, tampon, volume, muet, pistes, chapitres, décision, erreur, fin) | 2 | ported (miroir : `PlayerSession.snapshot` ; `started`, `error` : `PlayerModel`) | `Packages/FlickKit/Sources/FlickPlayer/PlayerState.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` |
| `DESK/ui/src/features/player/route.ts` | `playPath` / `isPlayable` (les conteneurs ouvrent leur fiche, tout le reste se lit) | 2 | ported (`PlayIntent` ; `ItemKind.isPlayable` du chantier 1, une liste d'autorisés : `.other` se lit sur le desktop, pas ici) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerModel.swift` (`PlayIntent`) |
| `DESK/ui/src/features/player/explain.ts` | Textes de la décision (Direct Play, Direct Stream, Local Decode, Server Transcode ; vidéo, audio) | 2 | ported (+ `engineText`) | `Packages/FlickKit/Sources/FlickUI/Features/Player/Explain.swift` ; `Packages/FlickKit/Tests/FlickUITests/ExplainTests.swift` (`explainNeverClaimsMoreThanTheDecision`) |
| `DESK/crates/player/src/session.rs` | Rapports de progression : Start, Progress toutes les `report_interval_secs` avec un plancher de 5 s, Pause / Resume, Stop avec la dernière position ; jamais si *Report progress to servers* est désactivé ni pour un preroll | 2 | ported (horloge injectée ; rapports dans l'ordre, chacun dans une tâche détachée ; le cache du catalogue oublie le titre une fois le Stop envoyé) | `Packages/FlickKit/Sources/FlickPlayer/PlayerSession.swift`, `Sources/FlickPlayer/ProgressReporter.swift` ; `Tests/FlickPlayerTests/PlayerSessionTests.swift` (`progressReportsFollowTheIntervalWithAFiveSecondFloor`, `pauseSendsAnImmediateProgress`, `silentPlaybackNeverReports`, `reportProgressOffNeverReports`, `endOfFileReportsStopAtTheDuration`, `stopReportCarriesTheLastPosition`) |
| `DESK/crates/player/src/session.rs` | Un rapport qui échoue n'interrompt jamais la lecture (journal d'avertissement seulement) | 2 | ported (message passé par `Redact.tokens`) | `Packages/FlickKit/Sources/FlickPlayer/ProgressReporter.swift` ; `Tests/FlickPlayerTests/PlayerSessionTests.swift` (`failedReportsNeverInterruptPlayback`), `Tests/FlickPlayerTests/ProgressReporterTests.swift` |
| `DESK/crates/player/src/session.rs` | Position envoyée à mpv à part (`start=` du fichier ; le décalage envoyé au serveur ne fait que l'échauffer) | 2 | ported (`EngineLoad.startMs` ; `start=` de `loadfile` dans `MPVEngine`, recherche après `readyToPlay` dans `AVPlayerEngine`) | `Packages/FlickKit/Sources/FlickPlayer/PlayerSession.swift`, `Sources/FlickPlayer/MPV/MPVEngine.swift` |
| `DESK/crates/player/src/session.rs` | Sous-titre externe ajouté après `file-loaded` (`sub-add`) et retrouvé par son URL | 2 | ported (`sub-add` par l'engin à `file-loaded` ; l'ajout étant asynchrone, la session choisit le sous-titre dès qu'une liste de pistes montre son URL) | `Packages/FlickKit/Sources/FlickPlayer/PlayerSession.swift`, `Sources/FlickPlayer/MPV/MPVEngine.swift` ; `Tests/FlickPlayerTests/PlayerSessionTests.swift` (`externalSubtitlesAreAddedAfterLoadAndSelectedByURL`) |
| `DESK/crates/player/src/session.rs` | Langue d'origine (`original_language`) pour le choix de piste audio | 2 | ported (celle de la série pour un épisode) | `Packages/FlickKit/Sources/FlickPlayer/OriginalLanguage.swift` |
| `DESK/crates/player/src/engine.rs` | Position rapportée toutes les 250 ms (`POSITION_INTERVAL`) ; propriétés observées limitées à ce que la session suit | 2 | ported (`time-pos` et `demuxer-cache-time` étranglés à 250 ms, remis à zéro par `playback-restart` ; `OBSERVED` du desktop plus `speed` pour `liveTiming`) | `Packages/FlickKit/Sources/FlickPlayer/MPV/MPVEventLoop.swift` ; `Tests/FlickPlayerTests/MPVEngineTests.swift` (`eventLoopThrottlesPositionTo250ms`) |
| `DESK/crates/player/src/state.rs` | État et événements exposés à l'interface (Phase, LiveStats, Chapter, PlayerSnapshot, PlayerEvent : state, tracks, chapters, decision, ended, error) | 2 | adapted (pas de flux `PlayerEvent` : l'interface observe `PlayerSession.snapshot`, `@Observable` ; fin = phase `ended`, erreur = phase `error` et `snapshot.error`) | `Packages/FlickKit/Sources/FlickPlayer/PlayerSession.swift`, `Sources/FlickPlayer/PlayerState.swift` |

## Lecteur : décision de lecture, HDR et audio

Tirées d'`ARCHITECTURE.md` §5 (HDR), §6.3 (Atmos / DTS:X) et §9.4 (réconciliation à l'exécution). Le tableau §5 est repris ligne par ligne ; les colonnes écran SDR / HDR éteint / HDR actif y sont l'état de `HdrState` de l'écran.

| Desktop | Élément | Chantier | Statut | Swift |
|---|---|---|---|---|
| `DESK/ARCHITECTURE.md` | §5 › SDR : SDR sur tout écran (composé par l'OS au niveau de blanc SDR) | 2 | todo |  |
| `DESK/ARCHITECTURE.md` | §5 › HDR10 / HDR10+ : tone mapping sur écran SDR, tone mapping et suggestion d'activer le HDR sur un écran HDR éteint, PQ BT.2020 signalé au compositeur sur un écran HDR actif | 2 | todo |  |
| `DESK/ARCHITECTURE.md` | §5 › HLG : tone mapping ; HLG vers PQ sur un écran HDR actif | 2 | todo |  |
| `DESK/ARCHITECTURE.md` | §5 › Dolby Vision P5 / P8.x : reshaping RPU vers SDR, ou vers HDR10 / PQ sur un écran HDR actif (jamais « Dolby Vision » seul) | 2 | adapted (sur Apple, AVPlayer sort le vrai Dolby Vision d'un fichier éligible, choisi par le moteur de décision ; reshaping mpv sinon : D4 ; spec §4.2) |  |
| `DESK/ARCHITECTURE.md` | §5 › Dolby Vision P7 (FEL) : couche de base + RPU, FEL ignorée (`dv-fel-ignored`) | 2 | todo |  |
| `DESK/ARCHITECTURE.md` | §5 › Suggestion d'activer le HDR (écran capable mais éteint) | 2 | todo |  |
| `DESK/ARCHITECTURE.md` | §5 › HDR10+ : métadonnées dynamiques exploitées pour le tone mapping, passthrough statique, affiché comme tel | 2 | todo |  |
| `DESK/ARCHITECTURE.md` | §5 › Aucun signal Dolby Vision (tunneling) depuis un PC | 2 | adapted (Apple TV et Mac peuvent sortir le vrai Dolby Vision par AVPlayer ; le plan l'affiche comme tel) |  |
| `DESK/ARCHITECTURE.md` | §6.3 › TrueHD Atmos vers un AVR Atmos par HDMI avec MLP / HBR : Atmos (bitstream) | 2 | dropped (impossible : même limite que le desktop macOS, pas de bitstream HBR sous CoreAudio ; spec §5) | — |
| `DESK/ARCHITECTURE.md` | §6.3 › E-AC3 JOC vers HDMI / ARC E-AC3 : Atmos (bitstream E-AC3) | 2 | todo |  |
| `DESK/ARCHITECTURE.md` | §6.3 › Tout autre cas : « TrueHD 7.1 (Atmos non reproduit) », lit 7.1 décodé | 2 | todo |  |
| `DESK/ARCHITECTURE.md` | §9.4 › `gamma=pq/hlg` alors que le plan est SDR : tone mapping, ou passthrough si l'écran est HDR (`metadata-mismatch`) | 2 | ported (mpv : cible changée en direct, ou rechargement à la même position si `MPVAbilities.colorspaceHintAtRuntime` est faux ; mpv sans sortie HDR : tone mapping, D5 ; AVPlayer suit le flux) | `Packages/FlickKit/Sources/FlickPlayer/PlayerSession.swift` ; `Tests/FlickPlayerTests/PlayerSessionTests.swift` (`metadataMismatchCorrectsThePlanAndAddsTheReason`, `metadataMismatchReloadsWhenTheColourspaceHintCannotChangeLive`) |
| `DESK/ARCHITECTURE.md` | §9.4 › Plan HDR mais flux SDR : SDR (`metadata-mismatch`) | 2 | ported | `Packages/FlickKit/Sources/FlickPlayer/PlayerSession.swift`, `Sources/FlickPlayer/Reconcile.swift` |
| `DESK/ARCHITECTURE.md` | §9.4 › GPU prévu, `hwdec-current=no` : signalé, décodage CPU (`hwdec-fallback`) | 2 | ported (une fois par titre) | `Packages/FlickKit/Sources/FlickPlayer/PlayerSession.swift` ; `Tests/FlickPlayerTests/PlayerSessionTests.swift` (`hwdecFallbackIsReportedOnce`) |
| `DESK/ARCHITECTURE.md` | §9.4 › L'AO refuse le bitstream malgré la sonde : retour en PCM (`bitstream-runtime-failure`) | 2 | ported (une fois : `audio-spdif=`, `audio-exclusive`, `ao-reload` par `PlayerEngine.fallBackToPCM`) | `Packages/FlickKit/Sources/FlickPlayer/PlayerSession.swift`, `Sources/FlickPlayer/MPV/MPVEngine.swift` ; `Tests/FlickPlayerTests/PlayerSessionTests.swift` (`refusedBitstreamFallsBackToPCMOnceAndSaysSo`) |
| `DESK/ARCHITECTURE.md` | §9.4 › Pistes associées par index de flux du conteneur (`ff-index`), sous-titres externes par leur URL | 2 | ported (une fois, à la première liste de pistes après `file-loaded`) | `Packages/FlickKit/Sources/FlickPlayer/PlayerSession.swift`, `Sources/FlickPlayer/MPV/MPVTracks.swift` ; `Tests/FlickPlayerTests/PlayerSessionTests.swift` (`externalSubtitlesAreAddedAfterLoadAndSelectedByURL`, `resumeRequestKeepsVersionPositionAndPickedTracks`) |

## Lecteur : fichiers sans tests

Les fichiers de code du desktop qui n'ont pas de ligne dans la section Tests, un par ligne. Les fichiers propres à Windows sont `dropped (Windows)`.

| Desktop | Élément | Chantier | Statut | Swift |
|---|---|---|---|---|
| `DESK/crates/playback/src/lib.rs` | playback/lib (`decide`, moteur de décision déterministe, une raison par étape) | 2 | ported | `Packages/FlickKit/Sources/FlickPlayback/{Decide,DecisionInput}.swift` (D5 : tone mapping « mpv cannot output HDR on this device » quand `MPVAbilities.hdrOutput` est faux) |
| `DESK/crates/playback/src/profile.rs` | playback/profile (profil client envoyé aux serveurs : ce que le moteur décode) | 2 | ported | `Packages/FlickKit/Sources/FlickPlayback/ClientProfiles.swift` (nom « Flick (MPVKit) ») |
| `DESK/crates/playback/src/reasons.rs` | playback/reasons (codes de raison stables) | 2 | ported | `Packages/FlickKit/Sources/FlickPlayback/ReasonCode.swift` (plus les codes de l'étape d'engin) |
| `DESK/crates/playback/src/tracks.rs` | playback/tracks (choix des pistes par défaut : audio, sous-titres, `same_language`, sous-titres partiels) | 2 | ported | `Packages/FlickKit/Sources/FlickPlayback/TrackSelection.swift` |
| `DESK/crates/player/src/lib.rs` | player/lib (`Player`, `PlayRequest`, `PlayerCommand`, `LiveTiming`) | 2 | ported (`Player` → `PlayerSession` : `play`, `command`, `resume_request` → `resumeRequest`, `set_pip` → `setPictureInPicture`, `apply_settings` → `applySettings`, `snapshot`, `stats`, `now_playing` → `nowPlaying`, `live_timing` → `liveTiming`, `shutdown` ; `PlayRequest` ; une `PlayerSession` par app, D8. Types : `PlayerCommand` avec `selectTrack(_, engineID:)`, `LiveTiming`, contrat d'engin `PlayerEngine` / `EngineLoad` / `EngineFactory` pour mpv et AVPlayer, fabrique `SystemEngineFactory`. `command`, `apply_settings`, `stats` et `live_timing` de l'engin : `MPVEngine.send` / `apply` / `stats` / `liveTiming`, tâche 10, avec les bornes du desktop ; `stats()` répond depuis un cache rafraîchi de façon asynchrone (une lecture de retard, R-T10-1), `liveTiming()` depuis les valeurs observées, avec `capturedAt`) | `Packages/FlickKit/Sources/FlickPlayer/{PlayerSession,PlayRequest,SystemEngineFactory,PlayerCommand,PlayerEngine,PlayerState,PictureInPictureSource}.swift`, `Sources/FlickPlayer/MPV/MPVEngine.swift` |
| `DESK/crates/player/src/engine.rs` | player/engine (cycle de vie du cœur mpv et fil d'événements) | 2 | ported (`MPVEngine` : options d'init, `wid` = `MPVMetalLayer`, propriétés de base, fil d'événements sur une file série réveillée par `mpv_set_wakeup_callback`, sous-titres externes rattachés à leur `loadfile` par `playlist_entry_id` et ajoutés à son `file-loaded`, `quit` puis destruction unique hors du fil principal ; log `ao` « Failed to initialize audio driver » → `.audioOutputFailed`. Règle R-T10-1 : aucun appel libmpv sur le fil principal, écritures par `mpv_set_property_async` / `mpv_command_async`. Plus : `vid=no` / `vid=auto` en arrière-plan / premier plan sur iOS et tvOS (démo MPVKit) ; `decoder-list` comparé à `Probes.softwareVideoCodecs` au premier démarrage, l'écart passe par `CapabilityManager.add(notes:)`) | `Packages/FlickKit/Sources/FlickPlayer/MPV/{MPVEngine,MPVEventLoop}.swift` ; `Tests/FlickPlayerTests/MPVEngineTests.swift` |
| `DESK/crates/player/src/session.rs` | player/session (négociation, chargement, événements, rapports) | 2 | ported (`handle` porté événement par événement ; messages du desktop mot pour mot ; une souscription par engin ; critères d'affichage tvOS et session audio iOS / tvOS par des points d'accroche) | `Packages/FlickKit/Sources/FlickPlayer/{PlayerSession,ProgressReporter,OriginalLanguage,DisplayCriteriaTarget,PlaybackAudioSession}.swift` ; `Tests/FlickPlayerTests/PlayerSessionTests.swift`, `Tests/FlickPlayerTests/ProgressReporterTests.swift` |
| `DESK/crates/player/src/state.rs` | player/state (phases, statistiques mesurées, instantané) | 2 | ported (`LiveStats` neutre vis-à-vis de l'engin : `VideoParams` / `AudioParams` typés au lieu des nœuds mpv ; `presenter` → `engine` ; `appliedOptions: [AppliedOption]`) | `Packages/FlickKit/Sources/FlickPlayer/PlayerState.swift` |
| `DESK/crates/player/src/presenter/macos.rs` | player/presenter/macos (`CAOpenGLLayer` sous la WebView ; remplacé par la présentation Apple) | 2 | todo (la couche de présentation Apple est du vrai travail du chantier 2 : fenêtre du lecteur, plein écran, hôte du mini-lecteur et du PiP ; équivalent Swift à venir) |  |
| `DESK/crates/player/src/presenter/mod.rs` | player/presenter/mod (choix de la stratégie de présentation ; remplacé par la présentation Apple) | 2 | todo (la couche de présentation Apple est du vrai travail du chantier 2 : fenêtre du lecteur, plein écran, hôte du mini-lecteur et du PiP ; équivalent Swift à venir) |  |
| `DESK/crates/player/src/presenter/windows.rs` | player/presenter/windows (présentation par composition DirectComposition) | 2 | dropped (Windows) | — |
| `DESK/crates/mpv/src/lib.rs` | mpv/lib (chargement de libmpv à l'exécution) | 2 | adapted (pas de chargement à l'exécution : MPVKit lie libmpv statiquement, module `Libmpv` ; version vérifiée par `SmokeTests.moduleLinks`) | `Packages/FlickKit/Package.swift` ; `Tests/FlickPlayerTests/SmokeTests.swift` |
| `DESK/crates/mpv/src/handle.rs` | mpv/handle (`Mpv`, `Events`) | 2 | adapted (`MPVHandle` réunit les deux côtés ; appels synchrones hors du fil principal seulement, variantes `…Async` ajoutées, `nextEvent()` = `mpv_wait_event(0)` vidé sur réveil au lieu d'un fil bloqué ; « option not found » toléré pour `osc`, `ytdl` et `load-*` sur iOS / tvOS seulement (pas de Lua) ; sur macOS c'est une erreur, vérifiée par `createSetsEveryInitOptionOnMacOS` ; destruction unique dans `deinit`) | `Packages/FlickKit/Sources/FlickPlayer/MPV/MPVHandle.swift` |
| `DESK/crates/mpv/src/event.rs` | mpv/event (`Event`, `EndReason`) | 2 | adapted (`MPVRawEvent` / `MPVEndReason`, décodés depuis les structures C plutôt que par `mpv_event_to_node` ; `get-property-reply` ajouté pour les statistiques ; `video-reconfig` porte `video-params/gamma`) | `Packages/FlickKit/Sources/FlickPlayer/MPV/{MPVEventLoop,MPVHandle}.swift` |
| `DESK/crates/mpv/src/sys.rs` | mpv/sys (ABI brute de libmpv) | 2 | adapted (les en-têtes C de MPVKit, importés par le module `Libmpv`, remplacent les déclarations à la main) | `Packages/FlickKit/Sources/FlickPlayer/MPV/{MPVHandle,MPVNode+C}.swift` |
| `DESK/crates/mpv/src/error.rs` | mpv/error (erreurs du moteur) | 2 | adapted (`FlickError.playback` avec `FLK-PLR-002` / `-003` / `-004` et le texte de `mpv_error_string`) | `Packages/FlickKit/Sources/FlickPlayer/MPV/MPVHandle.swift` |
| `DESK/crates/core/src/playback.rs` | core/playback (contrats : ClientProfile, ServerPolicy, PlaybackInfo, StreamRequest, StreamTarget, PlaybackReport, StrategyLabel, plans vidéo et audio) | 2 | todo |  |
| `DESK/crates/core/src/capabilities.rs` | core/capabilities (CapabilityReport, HdrState, DisplayCapabilities, AudioCapabilities, VideoCapabilities ; règle d'honnêteté : jamais de capacité non détectée) | 2 | ported | `Packages/FlickKit/Sources/FlickCore/Capabilities.swift` |
| `DESK/crates/capabilities/src/lib.rs` | capabilities/lib (`CapabilityManager`, sondes hors fil principal, cache invalidé) | 2 | adapted (`actor` ; les sondes AppKit / UIKit passent par `MainActor.run` au lieu du `unsafe` du desktop ; rafraîchi seul sur changement d'écran ou de route audio ; `sysinfo` remplacé par `ProcessInfo` / `sysctl`) | `Packages/FlickKit/Sources/FlickCapabilities/CapabilityManager.swift` (`Probes.all`, `Probes.softwareVideoCodecs`), `Packages/FlickKit/Sources/FlickCapabilities/SystemProbe.swift` |
| `DESK/crates/capabilities/src/macos/mod.rs` | capabilities/macos/mod (écrans et marge EDR) | 2 | adapted (sans le stop-gap EDR, D5 ; id = `CGDirectDisplayID` ; partie iOS / tvOS nouvelle : écrans des scènes, `potentialEDRHeadroom`, `AVPlayer.eligibleForHDRPlayback` → `switchesToHDR` sur tvOS ; `dolbyVision` inconnu, `availableHDRModes` étant déprécié en iOS / tvOS 26) | `Packages/FlickKit/Sources/FlickCapabilities/DisplayProbe.swift` |
| `DESK/crates/capabilities/src/macos/audio.rs` | capabilities/macos/audio (sorties CoreAudio, passthrough AC3 / DTS / E-AC3) | 2 | ported | `Packages/FlickKit/Sources/FlickCapabilities/AudioProbe+macOS.swift` (AirPlay transport → `.airPlay`) ; iOS / tvOS : `Packages/FlickKit/Sources/FlickCapabilities/AudioProbe+AVAudioSession.swift` (route AVAudioSession, jamais de bitstream mpv) |
| `DESK/crates/capabilities/src/macos/video.rs` | capabilities/macos/video (décodeurs VideoToolbox) | 2 | ported | `Packages/FlickKit/Sources/FlickCapabilities/VideoProbe.swift` (HEVC Main10 aussi sur iOS / tvOS 26) |
| `DESK/crates/capabilities/src/windows/mod.rs` | capabilities/windows/mod | 2 | dropped (Windows) | — |
| `DESK/crates/capabilities/src/windows/audio.rs` | capabilities/windows/audio | 2 | dropped (Windows) | — |
| `DESK/crates/capabilities/src/windows/display.rs` | capabilities/windows/display | 2 | dropped (Windows) | — |
| `DESK/crates/capabilities/src/windows/video.rs` | capabilities/windows/video | 2 | dropped (Windows) | — |
| `DESK/crates/providers/jellyfin/src/playback.rs` | jellyfin/playback (`playback_info`, `stream`, `report`) | 2 | ported | `Packages/FlickKit/Sources/FlickProviders/Jellyfin/JellyfinPlayback.swift`, `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinPlaybackTests.swift` |
| `DESK/crates/providers/plex/src/playback.rs` | plex/playback (`profile_extra`, `playback_info`, `stream`, `report`) | 2 | ported | `Packages/FlickKit/Sources/FlickProviders/Plex/PlexPlayback.swift`, `Packages/FlickKit/Tests/FlickProvidersTests/PlexPlaybackTests.swift` |

## Lecteur : design system (`DESIGN_SYSTEM.md › Lecteur`)

| Desktop | Élément | Chantier | Statut | Swift |
|---|---|---|---|---|
| `DESK/docs/DESIGN_SYSTEM.md › Lecteur` | Barre du bas (titre, barre de lecture, volume à gauche, transport au centre, réglages et plein écran à droite ; commandes masquées après 3,5 s, toute touche les rappelle) | 2 | ported (bouton plein écran sur macOS seulement, D13 ; AirPlay et PiP prennent leur place aux tâches 18 et 17) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerBottomBar.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerScreen.swift` |
| `DESK/docs/DESIGN_SYSTEM.md › Lecteur` | Un seul menu de réglages (`PlayerMenu`, comme le lecteur Apple : pages qui glissent, `AutoHeight`, Retour ou Gauche revient à la racine) | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerMenu.swift` |
| `DESK/docs/DESIGN_SYSTEM.md › Lecteur` | Mouvement (barre et volume par ressorts : un saut de ±10 s glisse, le volume suit la main puis mpv rattrape) | 2 | ported (un écart de plus de 0,1 s entre deux images saute au lieu d'animer ; la barre ne redessine qu'en lecture, en glissement ou pendant 1 s après un saut) | `Packages/FlickKit/Sources/FlickUI/Features/Player/Timeline.swift` (`SpringFollower`), `Packages/FlickKit/Sources/FlickUI/Features/Player/VolumeControl.swift` (`VolumeDraft`), `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerBottomBar.swift` (`ticking`) ; `Packages/FlickKit/Tests/FlickUITests/TimelineTests.swift`, `Packages/FlickKit/Tests/FlickUITests/VolumeControlTests.swift` |
| `DESK/docs/DESIGN_SYSTEM.md › Lecteur` | Qualité (plafond de débit avec la résolution entre parenthèses ; la relance garde position et pistes) | 2 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerMenuPages.swift` (`QualityPage`), `Packages/FlickKit/Sources/FlickUI/Features/Player/Quality.swift` |
| `DESK/docs/DESIGN_SYSTEM.md › Lecteur` | Amplification du volume (interrupteur + curseur 110–300 %, jamais sur un bitstream) | 2 | adapted (gain `volume` seul, sans limiteur : `alimiter` absent de MPVKit ; indisponible sur AVPlayer : D14 ; voir « Spike MPVKit ») | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerMenuPages.swift` (`BoostBlock`) |
| `DESK/docs/DESIGN_SYSTEM.md › Lecteur` | Image dans l'image (fenêtre réduite toujours au premier plan, déplaçable, redimensionnable ; surcouche au survol ; double-clic ou Retour revient) | 2 | adapted (PiP système sur iOS / iPadOS / tvOS ; fenêtre réduite sur macOS, marche avec tous les engins : D15 ; spec §5 ; voir `window_pip`) | `Packages/FlickKit/Sources/FlickUI/Features/Player/MiniPlayerWindow.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PiPOverlay.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PiPController.swift` |
| `DESK/docs/DESIGN_SYSTEM.md › Lecteur` | Sous-titres (gras sans empattement, contour noir fin adouci, ombre légère ; police au choix parmi les installées ; aperçu en direct dans Subtitles ; échelle `PIP_SUBTITLE_SCALE` = 2,2 en PiP) | 2 | todo |  |
| `DESK/docs/DESIGN_SYSTEM.md › Lecteur` | Plein écran (la fenêtre seulement, le temps de la lecture ; double-clic sur la vidéo ; la fenêtre revient comme avant) | 2 | adapted (macOS seulement ; iPhone, iPad et tvOS toujours en plein écran, iPhone forcé en paysage par `requestGeometryUpdate` et `FlickAppDelegate` le temps du lecteur (hors lecteur : orientations lues dans l'Info.plist) ; le titre démarre tout de suite, l'image de mpv suivant son calque pendant la rotation (R-T16-2) : D13) | `Packages/FlickKit/Sources/FlickUI/Features/Player/PlayerFullscreen.swift`, `Packages/FlickKit/Sources/FlickUI/Shell/AppDelegate.swift` |

## Lecteur : lignes nées de la spec (sans équivalent desktop)

| Desktop | Élément | Chantier | Statut | Swift |
|---|---|---|---|---|
| `Packages/FlickKit` (nouveau) | Choix d'engin (§4.2 : mpv par défaut ; AVPlayer s'il est éligible et apporte Dolby Vision, HDR, Atmos, PiP ou AirPlay ; raisons `engine-*`) | 2 | ported | `Packages/FlickKit/Sources/FlickPlayback/{EngineChoice,NativeEligibility}.swift` (étape 8 de `decide`, éligibilité D3, flux HLS AirPlay D7, `matchDisplay` D12), `Packages/FlickKit/Tests/FlickPlaybackTests/EngineChoiceTests.swift` |
| `Packages/FlickKit` (nouveau) | Engin AVPlayer (« native » : `tokenizedURL` D6, sans sous-titre externe D3 ; HDR lu sur la piste vidéo pour la réconciliation ; pistes associées aux flux du serveur par rang puis langue D22 ; volume plafonné à 1,0 sans boost D14 ; délais non pris en charge ; styles de texte `AVTextStyleRule` au mieux D15 ; PiP par `AVPlayerLayer` ; critères d'affichage tvOS `AVDisplayCriteria` pour les deux engins D12) | 2 | ported | `Packages/FlickKit/Sources/FlickPlayer/Native/{AVPlayerEngine,NativeMedia,NativeTracks,NativeDisplayCriteria,NativeTextStyle}.swift` ; `Tests/FlickPlayerTests/{AVPlayerEngineTests,NativeTracksTests,NativeDisplayCriteriaTests}.swift` (pose / retrait des critères sur la fenêtre : session, tâche 12) |
| `Packages/FlickKit` (nouveau) | Mini-lecteur fenêtré macOS (le PiP du desktop, `window_pip`, marche quel que soit l'engin) | 2 | ported (voir `window_pip`) | `Packages/FlickKit/Sources/FlickUI/Features/Player/MiniPlayerWindow.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Player/PiPOverlay.swift` ; `Packages/FlickKit/Tests/FlickUITests/PictureInPictureTests.swift` (`miniWindowRestoresFrameAndFullscreen`) |
| `Packages/FlickKit` (nouveau) | Secours AVPlayer : un échec à l'exécution relance sur mpv à la même position | 2 | ported (une fois, décision refaite avec *Always mpv* à la dernière position, raison `native-failed` (FLK-PLR-007) ; un second échec : phase `error`) | `Packages/FlickKit/Sources/FlickPlayer/PlayerSession.swift` ; `Tests/FlickPlayerTests/PlayerSessionTests.swift` (`nativeFailureFallsBackToMPVOnceAtTheSamePosition`) |
| `Packages/FlickKit` (nouveau) | Direct Play AirPlay : flux HLS demandé au serveur, raison `airplay-server-hls` (D7) | 2 | ported (conteneur seul : remux HLS ; vidéo hors H.264 / HEVC : H.264 ; audio hors AAC / AC3 / E-AC3 : AAC ; sous-titre choisi incrusté ; remux refusé : flux serveur sans ré-encodage demandé ; sur AirPlay, ni les décodeurs ni la route multicanal de cet appareil n'entrent dans la décision) | `Packages/FlickKit/Sources/FlickPlayback/EngineChoice.swift` (`airPlayDelivery`), `Packages/FlickKit/Sources/FlickPlayback/Decide.swift`, `Packages/FlickKit/Sources/FlickPlayer/AirPlayCoordinator.swift` ; `Packages/FlickKit/Tests/FlickPlaybackTests/EngineChoiceTests.swift` (`airPlayIneligibleFileAsksTheServerForHLSAndSaysSo`, `airPlayBurnsTheChosenSubtitle`, `airPlayContainerOnlyWithRemuxRefusedAsksACopyingServerStream`, `airPlayLeavesThisDevicesDecodersAndAtmosRouteOut`), `Packages/FlickKit/Tests/FlickPlayerTests/AirPlayCoordinatorTests.swift` (`airPlayOfAnMKVRequestsServerHLSAndTheDecisionSaysSo`) |
| `Packages/FlickKit` (nouveau) | Session audio iOS / tvOS (`AVAudioSession` en `.playback` / `.moviePlayback`, active avant le premier chargement, désactivée à l'arrêt : PiP, AirPlay, arrière-plan, son malgré le bouton silencieux) | 2 | ported | `Packages/FlickKit/Sources/FlickPlayer/{PlaybackAudioSession,PlayerSession}.swift` ; `Tests/FlickPlayerTests/PlayerSessionTests.swift` (`playNegotiatesDecidesStreamsAndLoads`, `stopReportCarriesTheLastPosition`) |

## Contraintes des plateformes Apple (sans équivalent desktop)

Ce que le desktop n'a jamais eu à traiter : chaque ligne dit ce que l'app Apple fait pour garder le comportement du desktop.

| Desktop | Élément | Chantier | Statut | Swift |
|---|---|---|---|---|
| `DESK/crates/net/src/lib.rs` | Serveurs en `http://` (nom d'hôte, LAN, DDNS) | 1 | adapted (App Transport Security : `NSAllowsArbitraryLoads = YES` seul, les serveurs sont fournis par l'utilisateur, comme Swiftfin ; mesuré sur macOS 26 : ajouter `NSAllowsLocalNetworking` fait ignorer `NSAllowsArbitraryLoads` et bloque `http://` vers un nom public. Un refus ATS a son propre code, FLK-NET-009, au lieu du message de certificat) | `FlickSwift/Info.plist`, `Packages/FlickKit/Sources/FlickNet/HTTPClient.swift`, `Packages/FlickKit/Tests/FlickNetTests/NetTests.swift` |
| `DESK/crates/storage/src/lib.rs` | Documents (`settings.json`, `servers.json`, `identity.json`) | 1 | adapted (macOS / iOS : fichiers dans Application Support ; tvOS : `UserDefaults` derrière la même API `Store`, faute de stockage de fichiers persistant garanti ; jamais de repli silencieux vers un dossier temporaire) | `Packages/FlickKit/Sources/FlickStorage/{Paths,Store}.swift`, `Packages/FlickKit/Tests/FlickStorageTests/StoreTests.swift` |
| `DESK/crates/storage/src/lib.rs` | Caches (`cache.sqlite`, artwork) | 1 | adapted (dossier Caches sur toutes les plateformes : régénérables, purgeables, hors sauvegarde ; les anciennes copies d'Application Support sont supprimées) | `Packages/FlickKit/Sources/FlickStorage/Paths.swift` |
| `DESK/crates/storage/src/lib.rs` | Identité d'installation (`deviceId`) | 1 | adapted (exclue des sauvegardes sur macOS / iOS : restaurée ailleurs, elle ferait passer deux appareils pour un seul auprès de Jellyfin et Plex) | `Packages/FlickKit/Sources/FlickStorage/Store.swift` |
| `DESK/ui/src` (textes en dur) | Textes de l'interface | 1 | adapted (String Catalog `Sources/FlickUI/Resources/Localizable.xcstrings`, `defaultLocalization: "en"`, convention `L("…")` ; anglais seulement, textes du desktop mot pour mot) | `Packages/FlickKit/Sources/FlickUI/Components/L10n.swift`, `Packages/FlickKit/Tests/FlickUITests/L10nTests.swift` |
| `DESK/crates/providers/plex/src/auth.rs` | Ajout d'un serveur Plex sur tvOS (PIN `strong=true`, ouverture de plex.tv) | 4 | todo (pas de navigateur sur tvOS et le long code d'un PIN fort ne se tape pas sur plex.tv/link : PIN court de 4 caractères + plex.tv/link, ou QR code) |  |
| `DESK/crates/cast/src/chromecast.rs` | Chromecast | 2 | dropped (décision de l'auteur ; spec §1 et §5) | — |

## Spike MPVKit

Chantier 2, tâche 1, mesuré le 2026-11-15 (Xcode 27.1, SDK macOS 27.0 / iOS 27.1 / tvOS 27.0, Mac Apple Silicon). Code du spike : `Packages/FlickKit/Sources/FlickPlayer/Spike/` (DEBUG seulement, supprimé par la tâche 10), lancé par `-FlickSpike <fichier ou URL>` ; médias de test : `swift scripts/make-sample-media.swift <dossier>`.

**Paquet.** MPVKit `exact: "1.1.0-n9.0.2"`, produit `MPVKit` (LGPL). Module C `Libmpv`, comme la démo du tag (aucun écart de nom). mpv `v0.41.0-dirty`, FFmpeg `n9.0.2`, libplacebo `v7.360.1`, MoltenVK 1.4.2. Aucun fichier `*GPL*` ni `*smbclient*` dans `Flick.app` (macOS, simulateurs iOS et tvOS).

### Résultats par plateforme

| Mesure | macOS (Mac de dev) | Simulateur iOS (iPhone 17) | Simulateur tvOS (Apple TV 4K 3e gén.) | Appareil de l'auteur |
|---|---|---|---|---|
| Rendu `vo=gpu-next`, `gpu-api=vulkan`, `gpu-context=moltenvk`, `wid` = `MPVMetalLayer` | oui : 300 images sur 10 s, 0 perdue (`estimated-frame-number` 59 → 120 en 2 s) | oui : capture, la barre passe de x = 724 à x = 302 en 3 s | oui : capture 3840×2160, la barre passe de x = 2209 à x = 289 | à confirmer |
| `hwdec-current` (`hwdec=auto-safe`) | `videotoolbox` (H.264 `nv12`, HEVC Main10 `p010`) | `no` en H.264 (VideoToolbox refusé par le simulateur, décodage logiciel), `videotoolbox` en HEVC | idem iOS | à confirmer |
| `video-params/gamma` sur `hdr10-hevc.mp4` | `pq` (primaires `bt.2020`, `sig-peak` 49,26) | `pq` | `pq` | — |
| Écran | `maximumPotentialEDR` = 2,0, `maximumEDR` = 1,0 au moment de la mesure ; `AVPlayer.eligibleForHDRPlayback` = false | `potentialEDRHeadroom` = 1,0 | pas d'API EDR | à confirmer |
| `target-colorspace-hint=yes` avant `loadfile` | `video-target-params` = `pq` / `bt.2020`, calque `wantsEDR` = true, espace `ITUR_2100_PQ` | — | — | à confirmer |
| `target-colorspace-hint` à chaud | oui dans les deux sens : `no` → `yes` donne `pq` / `bt.2020` + EDR, `yes` → `no` donne `gamma2.2` / `bt.709` + sRGB, sans blocage ni image perdue | accepté (cible `pq`, espace PQ) mais écran SDR : non concluant | idem | à confirmer |
| `vo` disponibles (`option-info/vo/choices`) | `gpu-next, gpu, libmpv, null, image, tct, kitty, lavc` : aucun `vo` à base d'`AVSampleBufferDisplayLayer` | idem | idem | — |
| PiP par `vo=libmpv` (rendu logiciel) → `CVPixelBuffer` → `AVSampleBufferDisplayLayer` | **faisable mais en logiciel / trop lent pour la 4K** : PiP système démarré (`isPictureInPictureActive` = true) ; 360p et 1080p au rythme de la vidéo (≈ 33 ms, borné par la cadence), 2160p 68–88 ms par image (11–15 i/s), source 4K comprise | `isPictureInPictureSupported` = false sur le simulateur ; rendu logiciel 2160p ≈ 91 ms | `isPictureInPictureSupported` = false ; 2160p ≈ 79 ms | à confirmer |
| Bac à sable + runtime renforcé, sans entitlement JIT (signature ad hoc, flux HTTP local) | **plante** avec `load-scripts=no` seul : script intégré `stats` lancé par LuaJIT, `SIGKILL (Code Signature Invalid)` ; **aucun plantage** avec en plus tous les `load-*=no` (SDR et HDR10 lus, `pq` vu) | Lua absent du build iOS (`osc`, `ytdl`, `load-*` : option inconnue) | Lua absent du build tvOS | — |
| Filtres et encodeurs | voir ci-dessous | identiques (mêmes binaires FFmpeg) | identiques | — |

**Filtres du desktop (`DESK/crates/player/src/options.rs`) dans FFmpeg n9.0.2 de MPVKit.** Présents : `volume`, `scale` (et `equalizer`, `pan`, `atempo`, `aresample`, `libplacebo`, `yadif`, `bwdif`…). **Absents** : `acompressor` (Night mode), `loudnorm` (Loudness), `alimiter` (chaîne du boost), et l'encodeur `ac3` (filtre mpv `lavcac3enc`) ; `encoder-list` ne compte que 43 encodeurs (ni `ac3`, ni `eac3`, ni `png`, d'où l'échec de `screenshot-to-file`). Le variant GPL du même tag a la même liste réduite : c'est la configuration de MPVKit, pas la licence. La chaîne `vf=lavfi=[scale=…]` échoue sur des images VideoToolbox (`videotoolbox_vld`) et passe avec `hwdec=auto-copy-safe`. **À trancher par l'auteur avant les tâches 9–10** : build MPVKit maison avec ces filtres (tous LGPL), ou adaptation de Night mode / Loudness / boost / réencodage AC3.

**Correctifs nécessaires, repris par la tâche 10.**
- Core Animation (SDK 27) tue le processus (`CA_ABORT_ON_NON_MAIN_THREAD_TRANSACTION_PUSH`) dès qu'un calque est modifié hors du fil principal ; MoltenVK configure le calque depuis le fil `vo` de mpv. `MPVMetalLayer` renvoie donc tous les setters utilisés par MoltenVK sur le fil principal (`setNeedsDisplayInRect:` sans attendre). Conséquence : le fil principal ne doit jamais attendre le fil `vo` de mpv. Même règle pour tout `AVSampleBufferDisplayLayer` : il se crée sur le fil principal.
- Sur iOS / tvOS, un `UIView` à calque Metal garde `contentScaleFactor` = 1 : le fixer à `traitCollection.displayScale`.
- (Tâche 16, R-T16-2.) Le contexte `moltenvk` de MPVKit (patch 0001) ne lit `drawableSize` qu'à la configuration du VO et ne transmet aucun redimensionnement (`control` → `VO_NOTIMPL`) ; `android-surface-size` / `d3d11-composition-size`, seuls déclencheurs de `VOCTRL_EXTERNAL_RESIZE`, sont absents du build. Après un redimensionnement, libplacebo recrée bien la swapchain, mais mpv place l'image dans le rectangle de l'ancienne taille. `MPVMetalLayer` signale chaque nouvelle `drawableSize` et `MPVResizeSync` force une reconfiguration du VO : `video-aspect-override` décalé d'un pixel de largeur, puis rendu, chaque étape attendant que `video-out-params` la montre ; en pause, mpv redessine par une recherche de rafraîchissement (demandée si la pause tombe pendant un cycle). `video-crop` a été écarté : le lecteur le lit dans la copie des options du VO, mise à jour par le fil `vo` à son rythme, et un titre en pause pouvait se redessiner avant (2 échecs sur 11 essais).
- Options d'initialisation : celles du desktop, plus `gpu-api=vulkan`, `gpu-context=moltenvk`, `hwdec=auto-safe`, `load-scripts=no` et tous les `load-*=no` (`load-stats-overlay`, `load-console`, `load-auto-profiles`, `load-select`, `load-commands`, `load-positioning`, `load-context-menu`). Sur iOS / tvOS ces options et `osc` / `ytdl` n'existent pas (Lua absent) : erreur « option not found » à ignorer. `hwdec=auto-safe` essaie d'abord le décodage Vulkan (`VK_KHR_video_decode_queue` absent, deux erreurs par fichier) avant VideoToolbox.

### Valeurs de `MPVAbilities` retenues (D1, D2)

| Plateforme | `hdrOutput` | `pictureInPicture` | `colorspaceHintAtRuntime` | Raison |
|---|---|---|---|---|
| macOS | true | false | true | Sortie PQ / BT.2020 dans un calque EDR mesurée sur l'écran EDR du Mac de dev ; bascule à chaud mesurée. PiP mpv seulement en logiciel (trop lent en 4K) : non mis en production, le mini-lecteur fenêtré reste (D15) |
| iOS / iPadOS | false | false | false | D2 : pas d'écran HDR ni de PiP sur le simulateur, attend l'appareil de l'auteur |
| tvOS | false | false | false | D2 : idem |

Matrice qui en découle :

| Résultat du spike | HDR10 / HLG, écran HDR | Dolby Vision | PiP (iOS / tvOS) |
|---|---|---|---|
| mpv sort le HDR (macOS) | mpv (EDR + `target-colorspace-hint`) | AVPlayer si éligible, sinon mpv (reshape) | — |
| mpv ne sort pas le HDR (iOS, tvOS tant que non confirmé) | AVPlayer si éligible, sinon tone mapping mpv | idem | — |
| mpv fait le PiP | — | — | mpv |
| mpv ne fait pas le PiP (iOS, tvOS, valeur actuelle) | — | — | AVPlayer à la même position si éligible, sinon indisponible (D15) |

### À essayer par l'auteur (Apple TV, iPhone)

> La tâche 10 a supprimé le spike et `-FlickSpike`. Pour ces essais avant que le lecteur existe (tâche 14 et suivantes), partir du commit `a90606f` (le dernier qui contient le spike), sur une branche locale jamais poussée. Une fois le lecteur en place, les mêmes fichiers se lisent par `MPVEngine`.

Depuis Xcode, avec **sa** signature et hors de ce dépôt (rien n'est commité), schéma FlickSwift en Debug, arguments de lancement :
1. Copier `sdr-h264.mp4` et `hdr10-hevc.mp4` (produits par `swift scripts/make-sample-media.swift <dossier>`) dans `Documents/` de l'app (Xcode › Devices › conteneur de l'app), ou les servir depuis le Mac (`python3 -m http.server 8765 --directory <dossier>`) et passer l'URL `http://<ip-du-mac>:8765/…`.
2. `-FlickSpike Documents/sdr-h264.mp4` : l'image bouge, `hwdec-current = videotoolbox` dans la console.
3. `-FlickSpike Documents/hdr10-hevc.mp4 -FlickSpikeOpt target-colorspace-hint=yes` sur un écran HDR (iPhone ; Apple TV avec « Match Content » / HDR) : `video-target-params/gamma = pq`, `potentialEDRHeadroom` > 1 (iPhone), image visiblement HDR. Si oui : `hdrOutput = true` pour la plateforme (une ligne dans `MPVAbilities.current`, une ligne ici).
4. Ajouter `-FlickSpikeToggleHint` : la cible bascule et la lecture continue → `colorspaceHintAtRuntime = true`.
5. `-FlickSpike Documents/sdr-h264.mp4 -FlickSpikePiP` : `isPictureInPictureSupported`, `isPictureInPicturePossible`, `isPictureInPictureActive` et le coût par image du rendu logiciel. Même si le PiP démarre, `pictureInPicture` reste false tant que la voie n'est pas mise en production (rendu logiciel, trop lent en 4K).
6. **macOS, écran HDR / XDR.** Lancer `-FlickSpike <chemin>/hdr10-hevc.mp4 -FlickSpikeOpt target-colorspace-hint=yes` (comme l'étape 3) sur un écran HDR / XDR et vérifier à l'œil que le HDR10 passé par mpv a bon aspect (hautes lumières, pas de teintes délavées ni écrêtées). Le spike a mis `MPVAbilities.hdrOutput = true` sur macOS à partir de la cible PQ de mpv et de l'état du calque EDR sur un écran dont la marge EDR courante valait 1,0 (`maximumEDR` = 1,0 pour `maximumPotentialEDR` = 2,0) : la sortie n'a donc pas été vue sur un écran qui montait réellement. Si l'image est fausse, `hdrOutput = false` pour macOS (une ligne dans `MPVAbilities.current`, une ligne ici).
