# PRISM sur iPhone

Une application web installée sur l'écran d'accueil, sans signature Apple ni expiration. Ses calculs sont faits
par le modèle Swift de l'app Mac (`PRISM/Modele`), compilé en WebAssembly : un seul code pour les deux appareils.

Deux modes, au choix au premier lancement :
- **iPhone seul** : toutes les données restent sur le téléphone.
- **Avec PRISM sur Mac** : le Mac reste seul à écrire. Il dépose `PRISM-donnees.json` dans le dossier de dépôt ;
  l'iPhone le charge, consulte, et renvoie ses saisies une par une par le raccourci « PRISM Dépôt ».

## Organisation

- `moteur/` : le pont entre la page et le modèle. `Pont.swift` (entrée, briques de description), `Ecrans.swift`
  (Accueil, Opérations, Comptes, Budget, Charges fixes, Réglages, Données, Aide), `Autres.swift` (Calendrier, Analyse,
  Patrimoine, Prêts et biens, Portefeuille, Contrats, Impôts, Répartition, Aides à domicile), `Actions.swift`
  (formulaires et actions), `WebShim.swift` (formats français, réseau absent).
- `app/` : la page. Elle ne calcule rien : elle dessine ce que le moteur décrit, range les données sur le
  téléphone, fonctionne hors ligne, appelle le raccourci.
- `outils/` : `build.sh` (compilation, chaîne SwiftWasm 5.10), `wasmtests.sh` (tests du modèle sur le moteur
  compilé), `essai-moteur.mjs` (écrans, formulaires et actions des deux modes), `site.sh` (assemblage du site).

## Publier une version

1. `outils/build.sh`, puis `node outils/essai-moteur.mjs <prism.wasm>` et `outils/wasmtests.sh`.
2. `outils/site.sh <version>` : le numéro de version fait télécharger la mise à jour aux téléphones.
3. Contrôler ce qui part (aucun nom, adresse, jeton ni donnée), puis pousser le site dans le dépôt public `prism-app`.

`prism.wasm` n'est pas versionné ici. Aucune donnée personnelle ne figure dans ce dossier.
