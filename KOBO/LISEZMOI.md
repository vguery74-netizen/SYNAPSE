# Kobo Manager 2.0

> Dans SYNAPSE, rien à installer ni à lancer : cliquez sur Kobo dans le dock ou sur son widget. Ce qui suit décrit l'app seule. Le service de SYNAPSE est `service.py`, assemblé par `construire.sh` ; les essais sont dans `test/`.

Gérer sa liseuse Kobo depuis le Mac, comme une vraie bibliothèque : étagères en bois, livres présentés par leur dos, fiches modifiables, recherche des métadonnées en ligne, suggestions de lecture et thèmes de saison.

## Lancer

1. Décompressez le dossier où vous voulez (par exemple dans Applications).
2. Branchez la Kobo et touchez **Connecter** sur la liseuse.
3. Double-cliquez sur **Kobo Manager.command**. Une fenêtre Terminal s'ouvre (laissez-la ouverte), puis l'interface s'affiche dans votre navigateur.

**La première fois, macOS bloque le fichier** (« Apple n'a pas pu confirmer que… ne contenait pas de logiciel malveillant ») parce que Kobo Manager n'est pas signé par un développeur enregistré chez Apple. Deux solutions :

- **Autoriser le fichier une fois** : cliquez sur **Terminé** (pas sur « Placer dans la corbeille »), puis ouvrez **Réglages Système → Confidentialité et sécurité**. Dans la section **Sécurité**, cliquez sur **Ouvrir quand même** à côté de « Kobo Manager.command » et confirmez. Relancez ensuite le fichier par double-clic et choisissez **Ouvrir**.
- **Ou lancer depuis le Terminal** : ouvrez Terminal, tapez `cd ` (avec un espace), glissez le dossier « Kobo Manager » dans la fenêtre, appuyez sur Entrée, puis tapez `python3 kobo_manager.py` et appuyez sur Entrée.

N'autorisez ainsi que des fichiers dont vous connaissez l'origine. Si macOS demande ensuite si le Terminal peut accéder aux fichiers d'un volume amovible, répondez **OK**.

Si Python 3 n'est pas installé, macOS proposera d'installer les « outils de ligne de commande » d'Apple : acceptez, puis relancez.

Pour quitter, fermez la fenêtre Terminal.

## La bibliothèque

- **Étagères** : une bibliothèque en bois avec un casier par collection. Les livres sont présentés par leur dos, à la couleur de leur vraie couverture, avec une étiquette de cote (trois premières lettres de l'auteur). Dans chaque casier, ils sont rangés par nom d'auteur, puis par tome dans la série.
  - **Ranger par** : *Collections* (un casier par collection) ou *Auteurs A–Z* (un grand rayonnage avec des intercalaires A, B, C…).
  - Un ruban marque-page dépasse des livres en cours. Les livres pas encore importés ont un contour en pointillés.
- **Couvertures** et **Liste** : les deux autres vues, avec tri au choix.
- **Plaque dorée d'un casier** : ouvre la grande bibliothèque de la collection. Un clic sur un livre l'ouvre à l'écran.
- **Clic sur un livre** (dos, couverture ou ligne) : le livre s'ouvre à l'écran avec ses informations modifiables.
- **⌘-clic** : sélectionne un livre et affiche sa fiche à droite. **⌘-clic, ⇧-clic ou ⌘A** sur plusieurs livres : une barre apparaît pour les ranger dans des collections ou les supprimer.

## Le livre ouvert : modifier les informations

Les deux pages du livre ouvert sont modifiables : titre, auteur(s) (plusieurs auteurs séparés par « & »), série et tome, résumé, éditeur, année, langue, ISBN et couverture.

**Enregistrer** écrit les changements à deux endroits, comme Calibre : dans le fichier du livre et dans la base de la Kobo. Les changements sont ainsi visibles tout de suite sur la liseuse et survivent à une réimportation. Après un changement de couverture, la Kobo recrée ses vignettes.

- Livres pas encore importés : seul le fichier est modifié.
- Livres achetés sur la boutique Kobo : seules les informations affichées par la liseuse changent, le fichier protégé n'est pas touché.
- PDF et autres formats : seules les informations de la base Kobo changent.

## Fonctions en ligne (désactivées par défaut)

Un interrupteur, en bas de la barre latérale, les active. Kobo Manager demande d'abord votre accord.

- **Compléter depuis Internet** (dans le livre ouvert) : recherche l'édition dans le **catalogue de la BnF**, la meilleure source pour les éditions françaises, puis dans **Open Library**. Vous choisissez l'édition. Les champs remplis apparaissent surlignés pour que vous les vérifiiez avant d'enregistrer. Un résumé existant n'est jamais écrasé.
- **Suggestions de lecture** (bandeau en bas) : d'après toute la bibliothèque, une collection ou un livre. Les règles sont simples, sans IA :
  - suite d'une série que vous lisez ;
  - autres livres d'un auteur que vous avez ;
  - livres proches du genre de vos collections, reconnu à leur nom : science-fiction, policier, fantasy, jeunesse, classiques, BD…

  Les livres que vous avez déjà, et ceux qui n'existent pas dans votre langue, ne sont pas proposés. « Pas pour moi » retire une suggestion pour de bon.

**Ce qui est envoyé** : des titres, des noms d'auteurs et de séries, des genres et des ISBN, jamais votre liste complète ni votre progression de lecture. Les réponses sont gardées 7 jours sur votre Mac, pour limiter les requêtes. Les requêtes vers Open Library sont espacées d'une seconde, comme le demande le service. La première série de suggestions peut donc prendre une dizaine de secondes.

## Thèmes

Cinq choix dans la barre du haut :
- **Auto** : le thème suit la saison (Noël du 1er décembre au 6 janvier, Hiver jusqu'au 19 mars, Automne du 22 septembre au 30 novembre, Classique le reste de l'année).
- **Classique**.
- **Noël** : guirlande lumineuse, flocons et étoiles.
- **Automne** : feuilles qui tombent.
- **Hiver** : nuit d'hiver et neige.

L'interrupteur « Animations saisonnières » coupe les animations. Elles s'arrêtent aussi d'elles-mêmes si le Mac est réglé sur « Réduire les animations ».

## Envoyer des livres, collections, éjection

- **Envoyer** : glissez des fichiers dans la fenêtre, ou cliquez sur **Ajouter des livres**. Les EPUB sont convertis en kepub si l'option est cochée. Les doublons sont signalés.
- **Envoyer directement dans une collection** : ouvrez-la dans la barre latérale, puis déposez les fichiers.
- **Gérer les collections** : **+** pour créer, crayon et croix (au survol) pour renommer et supprimer.
- **Ranger des livres** : glissez-les sur le nom d'une collection, sur sa plaque dorée ou dans son casier.
- **Éjecter** : supprime les fichiers « ._ » laissés par macOS (ils créent des livres fantômes sur la Kobo), puis éjecte proprement.

## Compatibilité

| Logiciel de la liseuse | Ce que fait Kobo Manager |
|---|---|
| Kobo 4.x (jusqu'à 4.45) | Tout fonctionne. |
| Kobo 5.x (dérivé de Tolino) | Tout fonctionne, avec un avertissement. |
| Kobo 6.0 (bêta « Kobo OS ») | Tout fonctionne. Les collections sont vérifiées et réappliquées à chaque branchement. |
| Version plus récente, inconnue | Lecture seule (transferts possibles). On peut forcer, après une sauvegarde complète automatique. |
| Base endommagée | Lecture seule : restaurez une sauvegarde. |

Ces règles reprennent celles du pilote Kobo de Calibre (versions connues jusqu'à la 6.0.279225, format de base 222).

## Sauvegardes et sécurité

- **Sauvegarde automatique** de la base de la Kobo avant toute modification (les 10 dernières sont gardées). **Sauvegardes → Sauvegarder maintenant** fait une sauvegarde complète : base, réglages et liste des livres en CSV. **Restaurer** remet une sauvegarde en place.
- Les fichiers modifiés (métadonnées, couverture) sont réécrits dans un fichier temporaire, puis remplacés d'un seul coup : en cas d'erreur, l'original reste intact.
- Le logiciel de la liseuse n'est jamais touché.
- L'application ne fonctionne que sur votre Mac (adresse 127.0.0.1). Ses commandes sont protégées par un jeton propre à chaque lancement. Elle n'utilise aucune police ni aucun script venu d'Internet.
- Réglages, sauvegardes et cache : `~/Library/Application Support/Kobo Manager/`.

## À savoir

- Fermez Calibre pendant l'utilisation.
- Les noms de fichiers sur la Kobo sont écrits sans accents. Les titres affichés gardent les leurs.
- Testé sur des Kobo simulées et avec des réponses BnF et Open Library simulées : faites une sauvegarde complète avant le premier essai sur votre liseuse. La BnF a changé de format de catalogage en juin 2026. Si la recherche BnF ne donne rien, Open Library prend le relais.

Lancement manuel : `python3 kobo_manager.py` (options : `--port`, `--no-browser`, `--kobo /Volumes/KOBOeReader`).
