# Pour le Claude du Mac : par où commencer (écrit sur le PC le 2026-11-29)

> Ce fichier est le point d'entrée. Il dit **dans quel ordre** faire les choses et **quelles règles** tenir.
> Le détail de chaque vérification est dans `docs/MAC-CHECKLIST.md` (parties A, B, B4) de la branche `showcase-catalog`.
> L'auteur parle français : réponses en français, code et commits en anglais.

## 1. Ce qui t'attend

Le PC (Windows, **sans Xcode ni Swift**) a écrit trois lots de travail. Chacun a eu une relecture par tâche, une relecture finale et une vague de correctifs, mais **rien n'a été compilé, lancé, testé ni capturé**. Attends-toi à des erreurs de compilation : c'est normal, c'est ton travail de les corriger.

| Lot | Spec | Branche | Checklist |
|---|---|---|---|
| Chantier 6 : design tvOS dédié | `docs/superpowers/specs/2026-11-28-chantier-6-tvos.md` | `chantier-6-tvos` | partie A |
| Chantier 7 : iPhone / iPad au doigt, conventions macOS | `docs/superpowers/specs/2026-11-28-chantier-7-touch-mac.md` | `chantier-7-touch-mac` | partie B |
| Vitrine, étape 2 : `-FlickShowcase <dossier>` (DEBUG) | `docs/superpowers/specs/2026-11-28-showcase-media-and-screenshots.md` §4 | `showcase-catalog` | B4 |

Les branches sont **emboîtées** : `main` (b743904) → `chantier-6-tvos` → `chantier-7-touch-mac` → `showcase-catalog`. La dernière contient tout.

Journaux (décisions prises sans l'auteur, points mineurs reportés, tâche par tâche) : `docs/superpowers/journals/chantier-6-tvos-progress.md` et `chantier-7-touch-mac-progress.md`. Contexte général : `docs/HANDOFF.md` §0.00, §3 (« Ce que le chantier 6 / 7 ajoute », « Décisions du plan ») et §4 (règles).

## 2. Ordre de travail

> **Fait le 2026-11-29 (nuit) sur le Mac** : étapes 1 et 2, c'est-à-dire compilation, tests du paquet, trois SDK en Debug et Release, et 29/29 tests d'interface tvOS, avec trois correctifs. On a aussi vérifié la vitrine sur TV. Détail : `HANDOFF.md` §0.000. Avec l'accord de l'auteur : **fusionné dans `main`** (étape 6), **TestFlight 0.1.0 (6) envoyé** (étape 7, tag `v0.1.0-b6`), décisions du PC validées. Top Shelf (étape 5) : pas encore. **Reste : l'étape 3** (A3 et B2 à l'œil ; aucune capture iPhone, iPad ou Mac n'est encore prise), **l'étape 4 et l'étape 8**.


**Travaille sur une seule branche : `showcase-catalog`.** Elle contient les trois lots. Les correctifs de compilation y vont tous, et la fusion finale l'apporte d'un coup. Pour savoir d'où vient une erreur : `git log --oneline b743904..HEAD -- <fichier>`. Les commits du chantier 6 vont jusqu'à `7c14cfc`, ceux du chantier 7 jusqu'à `94fe4a9`, ceux de la vitrine viennent après.

```sh
cd /Users/seoloon/Documents/FlickSwift
git fetch && git switch showcase-catalog && git pull --ff-only
df -h /        # > 15 Gio libres, sinon s'arrêter
```

1. **Compiler et tester** (checklist A1 et B1, mêmes commandes, sur `showcase-catalog`) :
   - `swift build` puis `FLICK_MPV_TESTS=1 swift test` (cache `$SCRATCH/swiftpm`) ;
   - `scripts/build-all.sh` en Debug puis en Release (caches `$SCRATCH/dd`, `$SCRATCH/spm`) : trois SDK, **aucun avertissement nouveau** ;
   - corriger les erreurs **une par une, sans changer l'intention** du code. Si un test échoue, soupçonner d'abord le test. Les « points à surveiller » de A1 et B1 listent les endroits les plus fragiles ;
   - catalogue de textes : **ne garder que les clés ajoutées**. `xcstringstool sync` depuis une compilation macOS **supprime** les textes propres à iOS / tvOS (HANDOFF §0.00 « Rappels ») ;
   - commits `fix(build): …`, poussés.
2. **Tests d'interface tvOS** (checklist A2) sur le simulateur réservé « Flick UITest TV ». Les tests nouveaux ou adaptés sont listés en A2. Un test qui échoue alors que la capture montre le bon comportement : assouplir l'assertion et le noter.
3. **Vérifications à l'œil** : A3 (chantier 6), puis B2 (chantier 7), puis B4 (vitrine). Chaque ligne donne : quoi, comment, l'attendu et le **repli** si ça ne marche pas. Deux interrupteurs d'une ligne existent pour les comportements natifs non vérifiés :
   - `CardFocusTV.native` (`Components/CardFocusTV.swift`) : focus natif des cartes tvOS ;
   - `SearchView.inlineKeyboard` (`Features/Search/SearchView.swift`) : clavier de recherche intégré. Si tu le passes à `false`, rétablir aussi les tests indiqués en A3, ligne T6.
4. **Captures** : nommées `chantier6-…`, `chantier7-…`, à montrer à l'auteur avec un mot sur chaque repli utilisé.
5. **Top Shelf** (checklist A4) : la cible d'extension n'existe pas encore dans le projet Xcode. Les sources sont dans `FlickTopShelf/`. **Accord de l'auteur d'abord** ; l'identifiant et l'App Group se créent ensuite sur le compte de l'ami. En attendant, l'extension n'est embarquée qu'en Debug.
6. **Fusion dans `main`** : **seulement avec l'accord de l'auteur**, après les captures. Fast-forward de `main` jusqu'à `showcase-catalog` si possible. Ensuite, mettre `HANDOFF.md` §0.00 à jour (« compilé et fusionné ») et supprimer de ce fichier ce qui est fait.
7. **TestFlight 0.1.x** : seulement avec le **feu vert de l'auteur**. Régler `CURRENT_PROJECT_VERSION` = 6, et `MARKETING_VERSION` 0.1.1 s'il le veut. Poser le tag `v0.1.x` sur le commit envoyé. **Jamais de 1.0** sans décision de l'auteur.
8. **Captures de la vitrine** (étape 3 de la spec), après tout le reste, sur les simulateurs réservés et avec `-FlickShowcase` (chemin **absolu** sur simulateur). Les fichiers des films sont dans `.superpowers/showcase/`, hors git.

## 3. Règles à tenir (rappel de HANDOFF §2 et §4)

- **Compte Apple de l'ami** :
  - ne rien toucher (certificats, identifiants, appareils) ;
  - compiler sans signer (`CODE_SIGNING_ALLOWED=NO`), sauf pour l'archive TestFlight validée par l'auteur.
- **Simulateurs** :
  - uniquement les clones réservés (« Flick UITest TV », « Flick Capture iPhone », un iPad cloné) ;
  - ne jamais capturer ni éteindre un simulateur de l'auteur ;
  - n'éteindre que ceux que tu as démarrés.
- **Disque** :
  - un seul jeu de caches (`$SCRATCH/{dd,spm,swiftpm}`), Release compris ;
  - `df -h /` avant chaque grosse compilation, arrêt sous 15 Gio.
- **Serveur Jellyfin de test** (`.env.local`) : au plus **une** tentative de connexion réelle. Ne jamais afficher ni commiter ces valeurs.
- **Démos** : les lancements `-FlickDemo*` / `-FlickShowcase` n'écrivent jamais les vrais réglages.
- **Textes** : `L("…")` pour tout texte d'interface ; `noBareLiteralReachesSwiftUI` doit rester vert.
- **Commits** :
  - en anglais, terminés par `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` ;
  - ce Mac n'a pas de clé GPG : commits non signés, comme d'habitude ici ;
  - pousser après chaque lot de correctifs.

## 4. À demander à l'auteur (ne pas trancher seul)

- La fusion dans `main`, et chaque envoi TestFlight.
- La cible Top Shelf et les démarches de compte (A4).
- Ajouter `MicroGamepad` à `GCSupportedGameControllers` si la Siri Remote n'est pas vue par `RemoteTouchSurface` (A3, ligne Final 5 : règle de l'App Store sur les manettes).
- Les décisions prises sur le PC sans lui, listées dans HANDOFF §3 « Décisions du plan (chantier 6) » et « (chantier 7) ». Les lui montrer avec les captures, en particulier :
  - grille tvOS à 7 affiches ;
  - commandes du lecteur tvOS au-dessus de la barre ;
  - schéma `flick://` déclaré sur toutes les plateformes ;
  - balayage de retour iPad au bord de la page ;
  - ligne des licences en texte simple dans À propos.

## 5. Quand tu as fini

- Mettre à jour `docs/HANDOFF.md` §0.00 : ce qui est compilé, vérifié, fusionné, envoyé.
- Mettre à jour `docs/MAC-CHECKLIST.md` : cocher ou retirer les parties faites.
- Dire à l'auteur ce qui reste pour le prochain passage, qu'il soit sur le PC ou sur le Mac.
