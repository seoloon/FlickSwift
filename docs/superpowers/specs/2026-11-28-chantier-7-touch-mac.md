# Chantier 7 — iPhone et iPad au doigt, conventions macOS : spécification

> Rédigée le 2026-11-28 sur le PC. Décidée par l'auteur : un design réel pour chaque version,
> avant la v1 ; « dans le chantier 7, ajoute les conventions macOS ». Suit le chantier 6 (tvOS).
> Plan : `docs/superpowers/plans/2026-11-28-chantier-7-touch-mac.md`.

## 1. Pourquoi

- **iPhone et iPad** affichent le design du desktop, pensé pour la souris : cibles de 32 à 40 pt,
  choix qu'on fait défiler d'un clic (dix touchers pour atteindre une valeur), dialogues centrés
  comme sur un écran d'ordinateur, retour par un bord de 20 pt sans que la page suive le doigt,
  pas de « tirer pour rafraîchir », pas de retour haptique, des éléments révélés au survol.
- **macOS** a déjà son design (c'est celui du desktop) et son îlot de feux ; il lui manque les
  conventions d'une app Mac : ⌘, pour les réglages, des menus qui listent les raccourcis, des
  bulles d'aide sur les boutons d'icône, un panneau « À propos ».

Ce chantier ne refait pas la structure (barre latérale, barre d'onglets, Flick Frame restent) :
il rend chaque plateforme juste au toucher ou au clavier.

## 2. Principes

Les mêmes qu'au chantier 6 : identité Flick inchangée, fonctions du desktop toutes là, logique
partagée intacte, écarts au registre (`adapted (touch, C7)` / `adapted (macOS conventions, C7)`),
exécution sur le Mac avec captures montrées à l'auteur.

## 3. iPhone et iPad (toucher)

1. **Cibles de 44 pt minimum** au toucher (recommandation Apple) : boutons `sm` et `iconSmall`
   (36 pt), chevrons des choix (24 pt), segments (32–36 pt), lignes de réglages, entrées de la
   barre latérale iPad. La zone touchable grandit ; le dessin ne change pas.
2. **Choix natifs** : un `SelectRow` devient un menu déroulant système (coche sur l'option
   courante) au lieu de défiler à chaque toucher. Les curseurs (`SliderRow`) se glissent au doigt.
3. **Dialogues en feuilles** :
   - iPhone : les dialogues `FlickDialog` montent du bas, pleine largeur, poignée en haut, fermés
     en glissant vers le bas (s'ils sont fermables) ;
   - iPad : restent centrés (feuille de formulaire), avec la même fermeture par glissement.
4. **Retour interactif** : depuis le bord gauche, la page suit le doigt et découvre la précédente ;
   relâchée au-delà de 35 % de la largeur ou lancée vite (> 800 pt/s), elle part ; sinon elle
   revient. iPhone et iPad. Remplace `EdgeSwipeBack`.
5. **Tirer pour rafraîchir** : Home, grille d'une bibliothèque, Favoris, fiche d'un titre (qui
   oublie alors sa copie en cache).
6. **Fiche sur iPhone (portrait)** : image 16:9 en haut, titre et faits dessous, bouton Lecture /
   Reprendre pleine largeur, rangée de boutons ronds (Reprendre du début, Watch Together,
   Télécharger, Vu, Favori), résumé repliable (toucher = déplier), puis épisodes **en liste
   verticale** (vignette à gauche, numéro, titre, durée, progression à droite) au lieu d'une
   rangée horizontale.
7. **Lecteur au doigt** (iPhone et iPad) :
   - double toucher sur le tiers gauche / droit : −10 s / +10 s, avec une onde qui le montre ;
     répété, les sauts s'additionnent (−20, −30…) ;
   - pincer : remplir l'écran ↔ image entière (rogner les bandes noires) ;
   - boutons des contrôles à 44 pt.
8. **Retour haptique** (`sensoryFeedback`) : sélection sur un choix ou un interrupteur, succès sur
   Favori / Vu / téléchargement ajouté, impact léger sur un saut par double toucher.
9. **Menus contextuels avec aperçu** : un appui long sur une carte montre l'affiche en grand
   au-dessus du menu existant (`ItemMenu`).
10. **Recherche** : le clavier se range dès qu'on fait défiler les résultats.
11. **iPad** : les cartes se soulèvent sous le pointeur d'un trackpad (`hoverEffect(.lift)`) ;
    les raccourcis clavier du Mac (§4.2) existent aussi sur iPad et s'affichent dans la barre de
    menus d'iPadOS 26 / en maintenant ⌘.

## 4. macOS (conventions)

1. **⌘,** ouvre Settings dans la fenêtre active (section Settings de l'app, pas de fenêtre de
   réglages séparée : l'identité Flick garde ses réglages dans l'app).
2. **Menus et raccourcis** (les mêmes sur iPad) :
   - **Go** : Home ⌘1, puis chaque entrée de navigation dans l'ordre de la barre (⌘2…⌘9), Search ⌘F,
     Back ⌘[ (existe déjà, déplacé ici) ;
   - **View** : Toggle Sidebar ⌃⌘S, Flick Frame ⇧⌘F (existe), Enter Full Screen (système) ;
   - **Playback** (actif seulement avec le lecteur ouvert) : Play/Pause (sans raccourci affiché :
     Espace marche déjà), Skip Back 10 s ⌘←, Skip Forward 10 s ⌘→, Volume Up ⌘↑, Volume Down ⌘↓,
     Next Episode ⇧⌘→, Mini Player ⌥⌘P, Subtitles (sous-menu des pistes) ;
   - les raccourcis de Playback **ne s'appliquent pas** pendant une saisie (chat du salon,
     recherche) : ⌘← / ⌘→ y déplacent le curseur.
3. **Bulles d'aide** : tout bouton d'icône sans texte montre son libellé au survol (`help`).
4. **À propos de Flick** : panneau standard avec la version, « Developed by Seoloon »,
   « Published by Maxime CHEMIN » et un lien vers les licences.
5. **Aide** : le menu Aide contient « Diagnostics » (ouvre Settings › Advanced › Diagnostics) au
   lieu d'une aide vide.

## 5. Hors champ

- Pas de nouvelle fonction, pas de nouveau réglage, pas de nouvelle dépendance.
- Pas de fenêtre de réglages séparée sur Mac, pas de barre d'outils système.
- Pas de menu du Dock, pas de widgets, pas de Live Activities (idées pour après la v1).

## 6. Critères d'acceptation

- Tests unitaires verts (logique du retour interactif, des sauts cumulés, de la feuille, des
  raccourcis) ; trois SDK sans avertissement nouveau ; `FlickTVUITests` toujours verts.
- Captures iPhone (fiche portrait, feuille, lecteur avec onde de saut, menu contextuel), iPad
  (feuille centrée, menu de raccourcis), Mac (menus Go / Playback, À propos, bulle d'aide) vues et
  acceptées par l'auteur.
- `docs/parity.md` à jour.
