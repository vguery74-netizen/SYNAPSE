# SYNAPSE

Le cerveau central du Mac : un point d'entrée unique pour ouvrir apps, adresses web, scripts et routines.

## Ouvrir l'aperçu ou l'app

- Aperçu dans un navigateur, sans rien lancer : `npm install`, puis `npm run dev`.
- App Mac, en développement : installer Rust (rustup.rs) et les outils Xcode, puis `npm run tauri dev`.
- Fichier d'installation : `npm run tauri build`. Sur GitHub, l'action « SYNAPSE » produit l'app (puce Apple) à chaque envoi qui touche ce dossier.

L'app n'est pas signée par un compte développeur Apple. Au premier lancement, macOS demande de l'autoriser dans Réglages Système, Confidentialité et sécurité.

## Où est quoi

| Fichier | Rôle |
|---|---|
| `src/brain.ts` | Le cerveau 3D : construction, rendu, impulsions, arcs |
| `src/App.tsx` | Les deux modes, la recherche, les routines, les réglages |
| `src/config.ts` | Le modèle de `config.json`, la recherche, la géométrie |
| `src/backend.ts` | Le lien entre l'interface et le Mac |
| `src-tauri/src/store.rs` | Lecture, écriture et contrôle de `config.json` |
| `src/TextPanel.tsx` | Travailler un texte : résumer, reformuler, corriger |
| `src/BudgetCard.tsx` | Le coup d'œil sur Budget |
| `src-tauri/budget/main.swift` | Le module qui lit PRISM, compilé avec `PRISM/Modele` |
| `src-tauri/ia/main.swift` | Le module qui interroge le modèle d'Apple, sur le Mac |
| `src-tauri/src/ia.rs` | Le lien entre SYNAPSE et ce module |
| `src-tauri/src/lib.rs` | Fenêtre, raccourci global, démarrage, barre des menus, lancements |

Réglages : `~/Library/Application Support/Synapse/config.json`, lisible par vous seul.

## Règles de sécurité

- L'interface ne transmet qu'un identifiant d'outil. La cible est relue dans `config.json` et contrôlée côté Mac.
- Aucune ligne de commande libre : apps et adresses passent par `open`, les scripts sont des fichiers existants.
- Adresses limitées à `http` et `https`. Connexions réseau : actualités, suivi La Poste, mises à jour et fenêtre Courses U, rien d'autre.
- L'IA est celle d'Apple, sur le Mac (macOS 26, Apple Intelligence activé). Elle ne reçoit que le texte collé, 5 000 caractères au plus ; ni texte ni réponse ne sont gardés.
- Au survol de Budget, SYNAPSE lit les données de PRISM, sans jamais les modifier ni les copier, et n'en garde que le coup d'œil affiché. Il n'y a pas de verrouillage : choix de l'utilisateur, seul à utiliser ce Mac. Aucune autre donnée d'outil n'est lue.
- Ne jamais mettre de mot de passe ou de clé dans `config.json`.

## Écarts avec le cahier des charges

- Angles de Comms (115) et Savoir (165) remplacés par 46 et 140 : les valeurs du fichier contredisaient le texte (Sud-Est et Sud-Ouest).
- IA à 4 au lieu de 15, pour laisser la place à Comms.
- Au départ, seulement Budget et Bourse : les outils et routines cités dans le cahier des charges sont des exemples, à ajouter par l'utilisateur.
- Ajouts : préférence « Masquer après un lancement », icône des routines, clic droit pour modifier un outil.

## Particularités du Mac

- La fenêtre passe au-dessus du Dock et de la barre des menus (`cover_screen`).
- Le moteur d'affichage est celui de Safari : une couleur doit sortir du rendu 3D avec une opacité suffisante, sinon rien ne s'affiche.

## Tests

`npm test` (interface) et `cargo test` dans `src-tauri` (partie Mac).

## Mises à jour

- Paramètres, « Mises à jour » : se connecter à GitHub une fois, puis « Rechercher » et « Installer ». Le même bouton met à jour PRISM puis SYNAPSE. Rien ne s'installe sans un clic. PRISM doit être fermée : SYNAPSE ne la ferme jamais elle-même.
- L'outil officiel de GitHub (licence MIT) est livré dans l'app par `src-tauri/github/telecharger.sh`, qui vérifie la signature de GitHub. Il garde lui-même la clé de connexion ; SYNAPSE ne la lit pas.
- Chaque fusion dans `main` qui touche SYNAPSE crée une version « synapse-N » dans les Releases du dépôt.
- Contrôles avant remplacement : empreinte du fichier, intégrité et identifiant de l'app. L'ancienne version est gardée dans `~/Library/Application Support/Synapse/` (`version-precedente.zip`, `prism-precedente.zip`). Les données de PRISM ne sont ni lues ni touchées par la mise à jour.

### Identité stable

- Sans certificat, macOS prend chaque version pour une nouvelle app et oublie l'accès au calendrier. « Créer mon certificat » (`src-tauri/src/identite.rs`) fabrique une clé sur le Mac, l'envoie chiffrée dans les secrets du dépôt (`SIGNATURE_P12`, `SIGNATURE_MDP`), puis l'efface du Mac.
- `outils/signer.sh` signe SYNAPSE et PRISM avec ce certificat, sur `main` seulement. Sans secret, la signature reste locale.
- Le certificat n'est pas celui d'Apple : macOS demande toujours « Ouvrir quand même » au premier lancement d'une app téléchargée à la main.

## Widgets et routines

- Neuf widgets en mode HUD : agenda, mail, colis, administratif, maison, kobo, budget, bourse, actualités.
- Clic droit sur un widget, ou Paramètres, « Widgets et actualités », « Déplacer et redimensionner » : glisser pour déplacer, tirer un bord ou un coin pour changer largeur et hauteur (au clavier : flèches, et Majuscule avec les flèches), masquer, ajouter. Les calculs sont dans `src/layout.ts` : grille de 12 points accrochée aux deux bords, jamais de superposition, recherche et dock toujours libres. La disposition est gardée dans `config.json`.
- Agenda et mail : `src-tauri/mac/main.swift`, en lecture seule. macOS ne demande l'accès qu'après un clic sur « Activer ». Le widget Mail ne lit jamais le contenu des mails.
- Colis : `src-tauri/src/colis.rs` et `src-tauri/mac/colis.js`. Après un accord à part, lit dans la boîte de réception les mails de commande et de livraison des 30 derniers jours, par des règles fixes, sans IA. Le contenu n'est lu qu'une fois et n'est pas gardé. `colis.json` (lisible par l'utilisateur seul) garde marchand, transporteur, numéro, étapes et identifiants des mails, 60 jours au plus.
  - Aucun lien reçu par mail n'est ouvert : les pages de suivi sont construites sur les sites officiels. Un mail au nom d'un transporteur mais envoyé d'une autre adresse est écarté et compté.
  - Statut direct des Colissimo et Chronopost par le service « Suivi v2 » de La Poste, si l'utilisateur donne une clé. Elle est rangée dans le trousseau par `/usr/bin/security` : un autre programme de la même session pourrait la relire par le même outil. Seuls les numéros de colis sont envoyés.
- Budget et bourse : le module de PRISM, sur les cours déjà relevés. Aucun téléchargement de cours.
- Maison : les raccourcis rangés dans le dossier « Maison » de l'app Raccourcis, et seulement ceux-là. Aucune confirmation : n'y rangez pas l'ouverture d'une porte.
- Administratif : `src-tauri/src/admin.rs`, `src/admin.ts`, `src/AdminPanel.tsx`. Trois onglets.
  - Factures : trouvées par des règles fixes, sans IA, dans les mails des 90 derniers jours, après un accord à part. Le contenu du mail et le nom des pièces jointes sont lus une fois ; le PDF n'est extrait qu'au clic sur « Ranger ». Il est ajouté au dossier choisi sous le nom « date fournisseur montant ». SYNAPSE n'y modifie, n'y renomme et n'y supprime jamais rien.
  - Contrats : mêmes règles d'échéance que PRISM, régularisations, documents. Reprise de PRISM en lecture seule.
  - Déclarations : des rappels. SYNAPSE ne déclare rien.
  - `administratif.json` (lisible par l'utilisateur seul) est la seule source des contrats et des déclarations : une copie par jour, dix gardées dans `Sauvegardes`.
- Actualités : par des flux RSS en https. C'est le seul widget qui utilise Internet, avec Colis si une clé La Poste est enregistrée.
- Rien n'est écrit sur le disque, sauf le suivi des colis : les données des widgets restent en mémoire et ne sont pas relues quand SYNAPSE est masqué.
- Routine Matin : agenda, mails, budget et actualités mis en avant, avec un résumé assemblé sans IA. Elle ouvre Mail en arrière-plan si besoin.

## Kobo

- Kobo Manager (`KOBO/`) s'ouvre dans sa propre fenêtre. Son moteur et ses règles d'écriture sont ceux de la version 2.0 ; sauvegardes et réglages restent dans `~/Library/Application Support/Kobo Manager`.
- `synapse-kobo` est fabriqué avec PyInstaller, figé par empreintes. Il écoute sur 127.0.0.1 le temps de la fenêtre, avec un jeton par lancement, et finit l'écriture en cours avant de s'arrêter.
- Le widget lit la base sans rien y écrire. Ouvrir Kobo Manager peut en revanche réappliquer des collections en attente, après sauvegarde.

## Courses

- `src-tauri/src/courses.rs`, `src/courses.ts`, `src/CoursesPanel.tsx`. Les tickets de caisse de Courses U et le prix de chaque article, par des règles fixes, sans IA.
- La fenêtre Courses U affiche le site. L'utilisateur s'y connecte et télécharge lui-même ses tickets ; SYNAPSE n'y clique sur rien et ne lit pas le mot de passe. Chaque PDF téléchargé est lu, puis ajouté au sous-dossier « Courses » du dossier des factures. « Me déconnecter du site » efface les cookies, gardés à part.
- Un ticket est reconnu par son numéro de caisse : le même ne compte jamais deux fois. Un PDF déposé à la main dans le sous-dossier est lu aussi.
- La somme des lignes est comparée au total ; un écart est signalé.
- La contenance vient du libellé (`500G`, `6X25CL`, `X6`), corrigeable par l'utilisateur. Le prix suivi est celui du rayon, avant remise.
- Chaque ligne d'un ticket est modifiable (`courses_edit`). Un ticket corrigé garde ses lignes, même relu ; `courses_reread` revient à la lecture du PDF, qui n'est jamais modifié.
- Le rayon vient du ticket ; celui choisi par l'utilisateur vaut pour l'article sur tous les tickets. Une évolution ne compare que des prix du même magasin.
- `courses.json`, lisible par l'utilisateur seul, non chiffré par SYNAPSE : articles, montants, dates et corrections. Ni numéro de carte, ni solde, ni moyen de paiement.
- Mise en forme des articles au poids et des remises : supposée, aucun exemple réel à ce jour.
