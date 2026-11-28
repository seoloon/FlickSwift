# Catalogue vitrine et captures (App Store, site) — spécification

> Rédigée le 2026-11-28 sur le PC (sans Xcode). À exécuter sur le Mac. Demandée par l'auteur
> (« Plus tard » du HANDOFF) : une collection de captures triée par plateforme et par écran,
> à donner à Claude Design pour la fiche App Store et le site vitrine.

## 1. Pourquoi un catalogue à part

La démo actuelle (`HomeDemo`, `-FlickDemo*`) affiche des dégradés générés et des titres de films
sous copyright (*Arrival*, *Dune*…). C'est bon pour vérifier une mise en page, pas pour une vitrine :

- Apple refuse les captures qui montrent des œuvres protégées sans droits (règle 2.3.3 / 5.2) ;
- des dégradés ne vendent pas une app de cinéma.

Il faut donc un **catalogue vitrine** : de vrais films, de vraies affiches et de vraies images,
**libres de droits avec attribution** (CC-BY), affichés par l'app comme s'ils venaient d'un serveur.

## 2. Contenu : les films libres de Blender Studio

Tous publiés par la Blender Foundation / Blender Studio sous licence Creative Commons Attribution.
**Vérifier la licence exacte de chaque titre sur sa page officielle au moment du téléchargement**
(studio.blender.org/films/…, et peach / durian / mango.blender.org pour les plus anciens) et la noter
dans `ATTRIBUTION.md` (voir §3). Écarter tout titre dont la licence n'est pas CC-BY (ou CC0).

| Titre | Année | Rôle dans la vitrine |
|---|---|---|
| Sintel | 2010 | hero principal (fiche, lecteur) |
| Tears of Steel | 2012 | hero, prises de vue réelles (Watch Together) |
| Big Buck Bunny | 2008 | Continue Watching |
| Cosmos Laundromat | 2015 | hero / fiche |
| Spring | 2019 | hero, très coloré (ambiance) |
| Sprite Fright | 2021 | Recently Added |
| Charge | 2022 | Recently Added |
| Wing It! | 2023 | Recently Added |
| Coffee Run | 2020 | Popular |
| Agent 327: Operation Barbershop | 2017 | Popular |
| Hero | 2018 | Popular |
| Glass Half | 2015 | Popular |
| Elephants Dream | 2006 | Popular |
| Caminandes (1 Llama Drama, 2 Gran Dillama, 3 Llamigos) | 2013–2016 | **la série** : saisons / épisodes / Next Up |
| The Daily Dweebs | 2017 | Favourites |

Pour chaque titre : affiche 2:3, image de fond 16:9 (une vraie image du film, 1920 px au moins,
3840 px si disponible pour l'Apple TV 4K), vignette 16:9 pour les épisodes, et si possible un logo
(PNG transparent). Pas d'image de personne : la distribution garde ses initiales (aucune photo TMDB,
dont les droits ne sont pas clairs). Les textes (résumé, genres, durée, année) sont écrits pour la
vitrine à partir des pages officielles, en anglais (l'interface est en anglais).

Vidéo : pour le lecteur, un extrait réel de *Sintel* ou de *Tears of Steel* (fichiers officiels
disponibles en 1080p / 4K), lu en local par `-FlickDemoPlayer` (voir §4). Sous-titres : *Sintel*
et *Tears of Steel* ont des sous-titres officiels (SRT), utiles pour la capture du menu Subtitles.

## 3. Où vivent les fichiers

**Rien de tout cela n'entre dans l'app publiée ni dans git** (poids, et licences d'attribution à tenir
à part). Dossier sur le Mac, ignoré par git :

```
.superpowers/showcase/
  ATTRIBUTION.md          titre, auteur, licence exacte, URL source, date de téléchargement
  catalog.json            le catalogue (format ci-dessous)
  art/<id>/poster.jpg  backdrop.jpg  thumb.jpg  logo.png
  video/sintel-clip.mp4   (et .srt)
```

`catalog.json` (un seul fichier, lisible à la main) :

```json
{
  "server": { "name": "Studio", "kind": "jellyfin" },
  "items": [
    { "id": "sintel", "kind": "movie", "title": "Sintel", "year": 2010, "runtimeMin": 15,
      "rating": "PG", "genres": ["Fantasy", "Adventure"], "overview": "…",
      "played": false, "positionMin": 0, "favorite": true,
      "cast": [{ "name": "Halina Reijn", "character": "Sintel (voice)" }] },
    { "id": "caminandes-2", "kind": "episode", "series": "Caminandes", "season": 1, "episode": 2,
      "title": "Gran Dillama", "year": 2013, "runtimeMin": 3, "positionMin": 1 }
  ],
  "rows": [
    { "kind": "continueWatching", "title": "Continue Watching", "items": ["big-buck-bunny", "caminandes-2"] },
    { "kind": "nextUp", "title": "Next Up", "items": ["caminandes-3"] },
    { "kind": "recentlyAdded", "title": "Recently Added Movies", "items": ["wing-it", "charge", "sprite-fright"] },
    { "kind": "popular", "title": "Popular", "items": ["…"] }
  ],
  "featured": ["sintel", "spring", "cosmos-laundromat", "tears-of-steel"]
}
```

## 4. Ce qu'il faut ajouter à l'app (DEBUG seulement)

Un drapeau **`-FlickShowcase <dossier>`**, DEBUG uniquement (comme tous les `-FlickDemo*`, il tourne
sur un dossier temporaire avec des secrets en mémoire et n'écrit jamais les vrais réglages) :

1. `ShowcaseCatalog` (nouveau fichier, `#if DEBUG`, à côté de `HomeDemo.swift`) lit `catalog.json`
   et construit les `MediaItem` / `HomeRow` / bibliothèques, avec un `ServerID` fixe et le nom du
   serveur du fichier. Les épisodes se rattachent à leur série (`EpisodeInfo`).
2. Les images : au lieu de `HomeDemo.png(…)`, `seed` écrit dans le cache d'images les **vrais
   fichiers** de `art/<id>/` sous les mêmes clés (`cacheKey(ref, size:)`, toutes les tailles).
   Le reste de l'app ne voit pas la différence : c'est le chemin déjà utilisé par la démo.
3. Chaque écran de démo existant prend le catalogue vitrine quand le drapeau est là, sinon garde
   ses données : Home (`HomeDemoScreen`), fiche (`-FlickDemoDetail`, `-FlickDemoSeries`), grille
   (`-FlickDemoGrid`, `-FlickDemoMovies`, `-FlickDemoLibraries`), Search et genres, Favourites,
   lecteur (`-FlickDemoPlayer` avec la vidéo de `video/`), Watch Together (`-FlickDemoWatch`),
   téléchargements (`-FlickDemoDownloads`), profils (`-FlickDemoProfiles`, noms neutres :
   « Alex », « Sam », « Kids »).
4. Aucune donnée réelle : pas de serveur de l'auteur, pas d'adresse, pas de nom personnel, pas de
   jeton. Les noms de serveurs affichés sont ceux du catalogue (« Studio », « Living Room »).

Test : un test unitaire qui décode un `catalog.json` minimal (deux films, une série de deux
épisodes, une rangée) et vérifie les `MediaItem` produits (sans réseau, sans fichier d'image).

## 5. La matrice de captures

Tailles exigées par App Store Connect (à revérifier dans App Store Connect le jour de l'envoi) :

| Plateforme | Appareil de capture | Pixels |
|---|---|---|
| iPhone 6,9″ | simulateur « Flick Capture iPhone » (iPhone 17 Pro Max ou équivalent 6,9″) | 1320 × 2868 (portrait) ; paysage pour le lecteur |
| iPad 13″ | « iPad Pro 13-inch (M5) » cloné | 2064 × 2752 (paysage 2752 × 2064 pour Flick Frame) |
| Mac 16:10 | app Debug, fenêtre réglée par `-FlickSnapshot` | 2880 × 1800 |
| Apple TV | « Flick UITest TV » ou un clone « Flick Capture TV » (Apple TV 4K) | 3840 × 2160 (accepté aussi : 1920 × 1080) |

Écrans, dans l'ordre de la fiche (10 au plus par plateforme) :

| # | Écran | Drapeaux | iPhone | iPad | Mac | TV |
|---|---|---|---|---|---|---|
| 1 | Home, carrousel sur *Sintel* | `-FlickShowcase … -FlickDemo` | ✓ | ✓ | ✓ | ✓ |
| 2 | Fiche d'un film (*Tears of Steel*), Play / Resume, distribution | `-FlickDemoDetail` | ✓ | ✓ | ✓ | ✓ |
| 3 | Série *Caminandes* : saisons et épisodes | `-FlickDemoSeries` | ✓ | ✓ | ✓ | ✓ |
| 4 | Lecteur, contrôles visibles, image réelle | `-FlickDemoPlayer -FlickDemoPlayerAt 300` | paysage | ✓ | ✓ | ✓ |
| 5 | Lecteur, menu Audio / Subtitles ouvert | `-FlickDemoPlayerMenu` | — | ✓ | ✓ | ✓ |
| 6 | Watch Together : salon et chat | `-FlickDemoWatch` | ✓ | ✓ | ✓ | ✓ |
| 7 | Téléchargements (file et bibliothèque hors ligne) | `-FlickDemoDownloads` | ✓ | ✓ | ✓ | — (D-C5-2) |
| 8 | Recherche avec résultats, puis genres | `-FlickDemoSearchResults` | ✓ | ✓ | ✓ | ✓ |
| 9 | « Who's watching? » (profils) | `-FlickDemoProfiles` | ✓ | ✓ | ✓ | ✓ |
| 10 | Flick Frame (iPad / Mac) ou Settings (TV) | `-FlickDemo` + Frame / `-FlickDemoSettings playback` | — | ✓ | ✓ | ✓ |

Règles de prise de vue :

- **Barre d'état propre** sur les simulateurs iOS : `xcrun simctl status_bar "<sim>" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3`, puis `clear` à la fin.
- `-FlickNoIntro` partout ; attendre que les images soient chargées (environ 25 s, comme les captures des chantiers) ; une capture à la fois.
- Captures : `xcrun simctl io "<sim>" screenshot <fichier>.png` ; Mac : `-FlickSnapshot <png>` (fenêtre 1440 × 900 pt sur un écran Retina = 2880 × 1800) ; TV : le simulateur Apple TV 4K capture en 3840 × 2160.
- Vérifier chaque image : aucune œuvre hors du catalogue, aucun nom réel, aucune adresse, pas d'indicateur de débogage, pas de texte coupé, focus tvOS visible sur l'élément voulu (sur TV, amener le focus avec `simctl` / un test d'interface `FlickTVUITests` dédié, cf. `RemoteNavigationTests`).
- Simulateurs réservés uniquement (R-C3-6) ; éteindre ceux qu'on a démarrés.

## 6. Livrable pour Claude Design

```
.superpowers/screenshots/showcase/
  iphone-6.9/01-home.png … 09-profiles.png
  ipad-13/01-home.png … 10-flick-frame.png
  mac-16x10/01-home.png …
  appletv-4k/01-home.png …
  README.md     liste des écrans, ce que chacun montre, l'appareil, les pixels
  ATTRIBUTION.md   copie de celle de §3 (à reprendre en petit sur le site)
```

Captures **brutes** (sans cadre d'appareil ni texte marketing) : Claude Design compose les visuels
de la fiche et du site à partir d'elles. Le texte d'attribution CC-BY doit figurer sur le site
(« Sintel © Blender Foundation, CC BY 3.0 »…) ; Apple ne l'exige pas dans les captures, mais la
licence demande une attribution là où l'œuvre est reproduite : la mettre aussi dans la description
App Store si une capture montre un film reconnaissable (une ligne en fin de description suffit).

## 7. Ordre d'exécution sur le Mac

1. Télécharger les images et l'extrait vidéo, remplir `ATTRIBUTION.md` et `catalog.json` (§2, §3).
2. Implémenter `-FlickShowcase` (§4) avec son test ; `swift test` vert ; trois SDK compilent.
3. Prendre la matrice (§5), une plateforme à la fois, contrôler chaque image.
4. Ranger le livrable (§6), le montrer à l'auteur avant de l'envoyer à Claude Design.
