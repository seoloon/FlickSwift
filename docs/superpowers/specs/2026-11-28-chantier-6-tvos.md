# Chantier 6 — Un design tvOS dédié : spécification

> Rédigée le 2026-11-28 sur le PC, après la build 4. Décidée par l'auteur : « un design réel pour
> chaque version », à faire **avant la v1** (« la v1 se doit d'être parfaite, mais pas
> immédiatement »). Plan : `docs/superpowers/plans/2026-11-28-chantier-6-tvos.md`.
> Chantier suivant : `2026-11-28-chantier-7-touch-mac.md` (iPhone, iPad, conventions macOS).

## 1. Pourquoi

Sur Apple TV, Flick affiche aujourd'hui le Flick Frame du desktop (une page web pensée pour une
fenêtre) mis à l'échelle ×1,275. C'est une interface « TV » dans l'esprit, mais pas une interface
tvOS : chaque défaut vu sur la build 4 en vient (marges de fenêtre, tailles fixes non mises à
l'échelle, focus redessiné à la main et parfois invisible, bandes de l'effet de bord). Le passage
PC du 2026-11-28 a corrigé les symptômes ; ce chantier donne à l'Apple TV sa propre présentation.

## 2. Principes

1. **L'identité Flick reste** : fond ambiant tiré des œuvres, verre monochrome, la barre Flick
   Frame en haut (pas de `TabView` système), l'intro F·lick, les couleurs et la typographie.
2. **Les comportements deviennent ceux de l'Apple TV** : focus natif (soulèvement, parallaxe,
   reflet), mises en page lues à 3 m, gestes de la Siri Remote, listes de réglages à la tvOS,
   clavier de recherche intégré, Top Shelf.
3. **Les fonctions ne changent pas** : tout ce que le desktop fait reste possible (parité). Seule
   la présentation change ; chaque écart va au registre `docs/parity.md` avec le statut
   `adapted (tvOS design, C6)`.
4. **La logique ne bouge pas** : modèles et services (`HomeModel`, `DetailModel`, `PlayerModel`,
   `SearchModel`, `AppModel`…) sont partagés ; seules des vues tvOS s'ajoutent, dans des fichiers
   `*TV.swift` sous `#if os(tvOS)`, à côté de la vue partagée qu'elles remplacent.
5. **Rien n'est validé sans être vu** : chantier exécuté **sur le Mac**, chaque tâche finit par
   une capture du simulateur montrée à l'auteur.

## 3. Écrans

### 3.1 Focus et cartes (tout l'app)

- Affiches, vignettes 16:9, portraits de la distribution, « Known For », tuiles de bibliothèque et
  de genre, tuiles de profil : le **focus natif tvOS** (`.hoverEffect(.highlight)` sur l'image :
  soulèvement, parallaxe, reflet qui suit le doigt sur le pavé) remplace l'agrandissement dessiné
  (`CardFace` ×1,1, `Sheen`, `FaceStyle` de `CastRow`). Le titre sous la carte descend et passe en
  blanc plein (comme l'app TV d'Apple).
- Boutons : `FlickButton` garde sa forme de pilule ; le blanc au focus seulement (déjà fait au
  passage PC). Les boutons ronds d'icône (Favori, Vu, Watch Together) reçoivent le même soulèvement.
- Si `.hoverEffect(.highlight)` ne fait rien sur une image chargée à la main (`ArtworkImage`),
  repli : garder `FlickFocusHover` avec soulèvement 1,1 + ombre profonde + reflet (le rendu
  actuel), et noter l'écart. **Vérification d'abord** (tâche 1, étape 1).

### 3.2 Home

- Le carrousel occupe **tout l'écran** au repos ; seul le titre de la première rangée dépasse
  en bas (comme l'app TV) ; « bas » fait monter les rangées, le hero se fond en arrière.
- Continue Watching en 16:9, plus grand que les autres rangées (vignette 1,25 × `thumbWidth`).

### 3.3 Fiche d'un titre

- Image de fond **fixe en plein écran** : elle ne défile pas ; le contenu monte par-dessus un
  dégradé qui s'assombrit (l'app TV).
- Bloc du titre en bas à gauche : logo ou titre, ligne de faits, puis une rangée d'actions :
  Lecture / Reprendre (pilule principale), Reprendre du début, Watch Together, puis Vu et Favori en
  boutons ronds d'icône.
- Le résumé prend le focus (`readableLine`) et, activé, ouvre un dialogue avec le texte entier
  (aujourd'hui `ClampedText` le coupe à 4 lignes sans moyen de le lire sur TV).
- Séries : les saisons en **rangée d'onglets** au-dessus des épisodes (pas le `Segmented` en verre) ;
  épisodes en cartes 16:9 avec, sous l'image, « S1 · E3 », titre, durée, et le résumé de l'épisode
  qui a le focus affiché sous la rangée.
- Puis Distribution, Plus comme ceci, Media Info (lisible ligne par ligne, déjà fait).

### 3.4 Lecteur

- Contrôles cachés par défaut, comme aujourd'hui. Ajouts propres à la Siri Remote :
  - **balayer** sur le pavé tactile (contrôles visibles, focus sur la barre) déplace une tête de
    prévisualisation (temps affiché au-dessus de la barre) ; **clic** valide le saut ; **Retour**
    l'annule. Pleine largeur du pavé = 5 min ; jamais au-delà du début ou de la fin ;
  - **glisser vers le bas** (ou « bas » sur la barre) ouvre le **panneau d'infos en haut** de
    l'écran, à onglets : Info (titre, résumé, fin à…), Audio, Sous-titres, Lecture (vitesse, qualité,
    Playback Info). Il remplace, sur tvOS seulement, le menu en bas à droite ; ses pages réutilisent
    celles de `PlayerMenuPages`.
  - les clics à gauche / droite du pavé (±10 s) et Play/Pause restent tels quels.
- Le bandeau du chat et le panneau du salon Watch Together : panneau latéral droit pleine hauteur.

### 3.5 Réglages

- Colonne des sections à gauche (déjà), avec en tête un grand symbole de la section ouverte.
- Lignes pleine largeur, valeur alignée à droite, un seul style de focus (fond blanc, texte noir).
- `SelectRow` : jusqu'à 3 options, un clic les fait défiler (comme aujourd'hui) ; **au-delà, un
  clic ouvre une liste de choix** (dialogue, option cochée, Retour ferme) au lieu de faire défiler
  10 valeurs une à une.
- `SliderRow` : « ‹ valeur › » visible au focus, gauche / droite d'un cran (le comportement actuel,
  rendu explicite).

### 3.6 Recherche

- Le **clavier intégré de tvOS** (grille de lettres en haut, résultats dessous, dictée Siri) via
  `.searchable`. Sans résultat ni saisie : les genres, comme aujourd'hui.
- `.searchable` demande un conteneur de navigation : la vue de recherche tvOS est enveloppée dans
  un `NavigationStack` qui ne sert que de conteneur (le `Router` de Flick reste seul maître de la
  navigation). **Vérifier d'abord** que le clavier intégré apparaît ; sinon garder le champ actuel
  (clavier plein écran) et le noter.

### 3.7 Top Shelf

- Quand Flick est dans la rangée du haut de l'écran d'accueil de l'Apple TV : sections
  **Continue Watching** et **Next Up** du profil actif ; un clic ouvre la fiche, Lecture lance la
  lecture.
- Une extension `TVTopShelfContentProvider` lit un **instantané** que l'app écrit dans le conteneur
  d'un App Group (JSON + images JPEG), à chaque chargement de Home. **Aucun jeton** dans
  l'instantané ; les images sont des copies du cache.
- Profil protégé par un PIN, aucun serveur, ou mode hors ligne : instantané **vide** (rien de
  personnel sur l'écran d'accueil d'un salon).
- Liens : nouveau schéma d'URL `flick://` : `flick://item?server=<uuid>&key=<clé>` (fiche) et
  `flick://play?server=<uuid>&key=<clé>` (lecture, reprise selon le réglage *Resume*).
- **Côté compte (l'ami, avec l'accord de l'auteur)** : identifiant d'app
  `com.seoloon.flick.TopShelf`, App Group `group.com.seoloon.flick` activé sur l'app et
  l'extension, profils App Store tvOS régénérés (app + extension). Sans eux, l'extension est
  écrite et testée au simulateur, mais pas embarquée dans la build Release.

### 3.8 Le reste

- Bibliothèques, grille, Favoris, Personne, Watch Together, Profils : héritent du focus natif
  (3.1) et des marges TV ; aucune autre refonte.
- Tests d'interface manquants depuis le chantier 4 : Admin, Diagnostics, Settings › Flick Server.

## 4. Hors champ

- Pas de `TabView` système, pas de barre latérale tvOS 18 : la barre Flick Frame est l'identité.
- Pas de vignettes de prévisualisation pendant le balayage (trickplay Jellyfin) : temps seul.
  Possible plus tard.
- Pas de nouveau réglage. Pas de nouvelle dépendance.

## 5. Critères d'acceptation

- `FLICK_MPV_TESTS=1 swift test` vert ; trois SDK sans avertissement nouveau ; `FlickTVUITests`
  verts, chaque écran de 3.2 à 3.8 atteint à la télécommande seule.
- Captures tvOS (Home, fiche film, fiche série, lecteur avec panneau d'infos, balayage, Réglages
  avec liste de choix, Recherche, Top Shelf au simulateur) vues et acceptées par l'auteur.
- `docs/parity.md` : les lignes touchées passent à `adapted (tvOS design, C6)` avec la raison.
