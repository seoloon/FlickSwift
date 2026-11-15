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
| `DESK/app/src/commands/catalog.rs` | `markers` | 2 | todo |  |
| `DESK/app/src/commands/catalog.rs` | `prerolls` | 2 | todo |  |
| `DESK/app/src/commands/catalog.rs` | `favorites` | 3 | todo |  |
| `DESK/app/src/commands/catalog.rs` | `set_favorite` | 3 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailView.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/DetailModel.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/EpisodeList.swift`, `Packages/FlickKit/Sources/FlickUI/Features/Detail/CastRow.swift`, `Packages/FlickKit/Tests/FlickUITests/DetailModelTests.swift` (UI side: toggle with rollback; favourites list: chantier 3) |
| `DESK/app/src/commands/cast.rs` | `cast_devices` | 2 | adapted (AirPlay natif : AVRoutePickerView, bascule vers AVPlayer, HLS demandé au serveur si nécessaire ; spec §4.3 et §5) |  |
| `DESK/app/src/commands/cast.rs` | `cast_start` | 2 | adapted (AirPlay natif : AVRoutePickerView, bascule vers AVPlayer, HLS demandé au serveur si nécessaire ; spec §4.3 et §5) |  |
| `DESK/app/src/commands/cast.rs` | `cast_command` | 2 | adapted (AirPlay natif : AVRoutePickerView, bascule vers AVPlayer, HLS demandé au serveur si nécessaire ; spec §4.3 et §5) |  |
| `DESK/app/src/commands/cast.rs` | `cast_status` | 2 | adapted (AirPlay natif : AVRoutePickerView, bascule vers AVPlayer, HLS demandé au serveur si nécessaire ; spec §4.3 et §5) |  |
| `DESK/app/src/commands/cast.rs` | `cast_stop` | 2 | adapted (AirPlay natif : AVRoutePickerView, bascule vers AVPlayer, HLS demandé au serveur si nécessaire ; spec §4.3 et §5) |  |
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
| `DESK/app/src/commands/playback.rs` | `play` | 2 | todo |  |
| `DESK/app/src/commands/playback.rs` | `player_reload` | 2 | todo |  |
| `DESK/app/src/commands/playback.rs` | `player_command` | 2 | todo |  |
| `DESK/app/src/commands/playback.rs` | `player_snapshot` | 2 | todo |  |
| `DESK/app/src/commands/playback.rs` | `player_stats` | 2 | todo |  |
| `DESK/app/src/commands/playback.rs` | `player_viewport` | 2 | adapted (la vidéo est placée par l'app, plus de rectangle CSS ; « présentation gérée par l'app », spec §5) |  |
| `DESK/app/src/commands/system.rs` | `settings_get` | 1 | ported | `Packages/FlickKit/Sources/FlickStorage/Store.swift` (`loadSettings`), `Packages/FlickKit/Sources/FlickUI/Shell/AppModel.swift` (`settings`) |
| `DESK/app/src/commands/system.rs` | `settings_set` | 1 | ported | `Packages/FlickKit/Sources/FlickStorage/Store.swift` (`saveSettings`), `Packages/FlickKit/Sources/FlickUI/Shell/AppModel.swift` (`settings` didSet) |
| `DESK/app/src/commands/system.rs` | `capabilities` | 2 | todo |  |
| `DESK/app/src/commands/system.rs` | `about` | 1 | ported | `Packages/FlickKit/Sources/FlickUI/Features/Settings/SettingsSections.swift` (`AboutRows`) |
| `DESK/app/src/commands/system.rs` | `diagnostics` | 5 | todo |  |
| `DESK/app/src/commands/system.rs` | `set_fullscreen` | 4 | todo |  |
| `DESK/app/src/commands/system.rs` | `window_pip` | 2 | adapted (PiP système sur iOS / iPadOS / tvOS ; fenêtre réduite + PiP système sur macOS ; spec §5) |  |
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
| `DESK/ui/src/App.tsx` | `/play` (PlayerRoute) | 2 | todo |  |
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
| `DESK/ui/src/features/player/PlayerView.tsx` | PlayerView (interface du lecteur) | 2 | todo |  |
| `DESK/ui/src/features/player/PlayerMenu.tsx` | PlayerMenu (menu unique Audio / Sous-titres / Vidéo / Infos) | 2 | todo |  |
| `DESK/ui/src/features/player/EpisodesPanel.tsx` | EpisodesPanel | 2 | todo |  |
| `DESK/ui/src/features/player/CastPanel.tsx` | CastPanel | 2 | adapted (remplacé par AVRoutePickerView / AirPlay natif ; spec §4.3) |  |
| `DESK/ui/src/features/player/explain.ts` | explain (texte de la décision de lecture) | 2 | todo |  |
| `DESK/ui/src/features/player/route.ts` | route (paramètres de la route `/play`) | 2 | todo |  |
| `DESK/ui/src/features/player/store.ts` | store du lecteur | 2 | todo |  |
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
| `DESK/ui/src/lib/quality.ts` | lib/quality | 2 | todo |  |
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
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Resume | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Fullscreen on play | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Play next episode automatically | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Countdown | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Intros and recaps | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Credits | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Default audio | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Default subtitles | 2 | todo |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Playback › Only when audio differs | 2 | todo |  |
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
| `DESK/ui/src/features/settings/Settings.tsx` | Video & HDR › Display resolution | 2 | adapted (AVDisplayCriteria sur tvOS, option désactivée par défaut, réglage « Match frame rate and dynamic range » ; options mpv sur macOS ; spec §4.2 et §5) |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Video & HDR › Frame synchronisation | 2 | adapted (AVDisplayCriteria sur tvOS, option désactivée par défaut, réglage « Match frame rate and dynamic range » ; options mpv sur macOS ; spec §4.2 et §5) |  |
| `DESK/ui/src/features/settings/Settings.tsx` | Video & HDR › Motion smoothing | 2 | todo |  |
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
| `DESK/crates/capabilities/src/macos/audio.rs` | crates/capabilities/src/macos/audio.rs (5 tests) | 2 | todo |  |
| `DESK/crates/capabilities/src/macos/mod.rs` | crates/capabilities/src/macos/mod.rs (3 tests) | 2 | todo |  |
| `DESK/crates/capabilities/src/macos/video.rs` | crates/capabilities/src/macos/video.rs (2 tests) | 2 | todo |  |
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
| `DESK/crates/mpv/src/node.rs` | crates/mpv/src/node.rs (2 tests) | 2 | todo |  |
| `DESK/crates/mpv/src/render.rs` | crates/mpv/src/render.rs (1 test) | 2 | todo |  |
| `DESK/crates/net/src/lib.rs` | crates/net/src/lib.rs (4 tests) | 1 | ported | Packages/FlickKit/Sources/FlickNet/{HTTPClient,Redact,URLJoin}.swift, Sources/FlickTestSupport/StubURLProtocol.swift; Tests/FlickNetTests/NetTests.swift. `ipFamily`: adapted (URLSession ne force pas la famille IP); proxy credentials: passed in the proxy dictionary and answered to the proxy's challenge, not verifiable against a live proxy here; connect timeout capped at 10 s: adapted (single request timeout) |
| `DESK/crates/playback/src/tests.rs` | crates/playback/src/tests.rs (27 tests) | 2 | todo |  |
| `DESK/crates/player/src/options.rs` | crates/player/src/options.rs (10 tests) | 2 | todo |  |
| `DESK/crates/player/src/presenter/macos.rs` | crates/player/src/presenter/macos.rs (3 tests) | 2 | dropped (Video presentation supprimée ; spec §5) | — |
| `DESK/crates/player/src/presenter/mod.rs` | crates/player/src/presenter/mod.rs (2 tests) | 2 | dropped (Video presentation supprimée ; spec §5) | — |
| `DESK/crates/player/src/reconcile.rs` | crates/player/src/reconcile.rs (4 tests) | 2 | todo |  |
| `DESK/crates/player/src/tracks.rs` | crates/player/src/tracks.rs (1 test) | 2 | todo |  |
| `DESK/crates/providers/jellyfin/src/auth.rs` | crates/providers/jellyfin/src/auth.rs (1 test) | 1 | ported | `Packages/FlickKit/Sources/FlickProviders/Jellyfin/JellyfinAuth.swift`; `Packages/FlickKit/Sources/FlickProviders/Jellyfin/JellyfinIdentity.swift`; `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinAuthTests.swift` |
| `DESK/crates/providers/jellyfin/src/map.rs` | crates/providers/jellyfin/src/map.rs (2 tests) | 1 | ported | `Packages/FlickKit/Sources/FlickProviders/Jellyfin/JellyfinMap.swift`; `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinMapTests.swift` |
| `DESK/crates/providers/jellyfin/src/profile.rs` | crates/providers/jellyfin/src/profile.rs (3 tests) | 3 | ported | `Packages/FlickKit/Sources/FlickProviders/Jellyfin/JellyfinDeviceProfile.swift`; `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinProfileTests.swift` |
| `DESK/crates/providers/jellyfin/tests/genres.rs` | crates/providers/jellyfin/tests/genres.rs (3 tests) | 1 | ported | `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinGenresTests.swift` |
| `DESK/crates/providers/jellyfin/tests/libraries.rs` | crates/providers/jellyfin/tests/libraries.rs (1 test) | 1 | ported | `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinLibrariesTests.swift` |
| `DESK/crates/providers/jellyfin/tests/live.rs` | crates/providers/jellyfin/tests/live.rs (3 tests) | 1 | adapted (playback/progress round trip arrives with chantier 2; read-only against any real server) | `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinLiveTests.swift` |
| `DESK/crates/providers/jellyfin/tests/people.rs` | crates/providers/jellyfin/tests/people.rs (4 tests) | 3 | ported | `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinPeopleTests.swift` |
| `DESK/crates/providers/jellyfin/tests/public_users.rs` | crates/providers/jellyfin/tests/public_users.rs (1 test) | 3 | ported | `Packages/FlickKit/Tests/FlickProvidersTests/JellyfinPublicUsersTests.swift` |
| `DESK/crates/providers/plex/src/map.rs` | crates/providers/plex/src/map.rs (1 test) | 1 | ported | `Packages/FlickKit/Sources/FlickProviders/Plex/PlexMap.swift`; `Packages/FlickKit/Sources/FlickProviders/Plex/PlexDTO.swift`; `Packages/FlickKit/Tests/FlickProvidersTests/PlexMapTests.swift` |
| `DESK/crates/providers/plex/src/playback.rs` | crates/providers/plex/src/playback.rs (1 test) | 2 | todo |  |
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
