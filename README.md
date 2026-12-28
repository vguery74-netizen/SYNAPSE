# SYNAPSE et PRISM

Tous droits réservés : le code est lisible, mais aucune licence de réutilisation n'est accordée, sauf pour les éléments de tiers, sous leur propre licence.

## PRISM

Application personnelle de gestion des finances pour Mac (puis iPhone), écrite en SwiftUI.
Elle reprend les données de l'appli Balance (Google Sheets + Apps Script).

Le dossier `SYNAPSE/` contient le lanceur « cerveau central » du Mac, un projet à part avec son propre `README.md`.

Le dossier `BOURSE/` contient l'app « PRISM Bourse » : une deuxième cible du même projet Xcode, qui partage les écrans et les calculs de PRISM mais garde ses données à part. PRISM lui passe les comptes de placement par un fichier (Données › App Bourse) ; les valeurs sont comparées au centime avant la reprise.

## Où en est le projet

| Lot | Contenu | État |
|---|---|---|
| 1 | Import de l'export complet, comptes, opérations | Fait |
| 2 | Saisie et modification des opérations | Fait |
| 3a | Périodes, bilan de la période, charges fixes | Fait |
| 3b | Budget par enveloppes, prévision de fin de période | Fait |
| 4 | Patrimoine, prêts, objectifs, réserve, portefeuille, contrats | Fait |
| 5 | Paie, impôt sur le revenu, foyer fiscal, répartition du couple | Fait |
| 6 | Abonnements, clôture, réglages, règles, import de relevés | Fait |
| 7 | Prêts modifiables, sauvegarde | Fait |
| 8 | Emploi à domicile : coût réel, CMG, crédit d'impôt, obligations | Fait |
| 9 | Ordres et cours du portefeuille, ventilation, étiquette fiscale | Fait |
| 10 | Calendrier et analyse | Fait |
| 11 | Mise à jour des cours du portefeuille | Fait |
| 12 | Nouvelle interface : Accueil modulaire, barre latérale, Budget | Fait |
| 13 | Nouvelle interface des Opérations, proposition de catégorie à la saisie | Fait |
| 14 | Cohérence : charges fixes dans le budget, rapprochement unique, dépenses alignées | Fait |
| 15 | Cohérence : placements valorisés par le portefeuille, relevé hebdomadaire du patrimoine | Fait |
| 16 | Cohérence : la fiche de paie alimente l'opération, le revenu récurrent et la répartition | Fait |
| 17 | Prêts : tableau au centime, différé, assurance, taux, remboursement anticipé, coût, prêt porté à deux, simulations | Fait |
| 18 | Biens : un bien regroupe ses prêts ; propriété, apports et clé réglés sur le bien, part d'équilibre sur l'ensemble | Fait |
| 19 | Revente : règles de partage au choix selon la situation (acte, clause de reprise, concubins, PACS, mariage) | Fait |
| 20 | Aide intégrée et circuit découverte, premier démarrage en quatre étapes | Fait |
| 21 | Nouvelle interface : Comptes, Patrimoine, Charges fixes | Fait |
| 22 | Nouvelle interface : Portefeuille, Contrats, Réglages | Fait |
| 23 | Nouvelle interface : Calendrier, Analyse, Paie et impôt, Répartition, Emploi à domicile | Fait |
| 24 | Cohérence, suite : période partagée avec Opérations, clôtures à deux dates étendues au budget, renommage des catégories, objectifs avancés par les virements, emploi à domicile prévu et réel | Fait |
| 25 | Charges fixes : échéance réglée de l'autre côté de la fin du mois, rattachement manuel d'une opération | Fait |
| 26 | Saisie depuis l'iPhone : dossier de dépôt iCloud Drive, validation sur le Mac avec la fiche de saisie complète, fichiers effacés après import | Fait |
| 27 | Passerelles d'une enveloppe et d'une charge fixe vers leurs opérations ; objectif corrigé quand son virement est modifié ou supprimé | À vérifier |
| 28 | Portefeuille : marchés et signaux (indices, moyennes mobiles, RSI, MACD, Bollinger), analyse d'une société par l'IA à la demande | À vérifier |
| 29 | Bureau des marchés : biais, direction par horizon, niveaux clés, signaux rejoués sur l'historique, aide à la lecture et lexique | À vérifier |
| 30 | Vingt ans d'historique de cours, rangés en format compact ; signaux rejoués sur 1, 5, 10 ans ou tout | À vérifier |
| 31 | Versement au compte commun : opération créée depuis la répartition, ventilée par catégorie, depuis Répartition et Opérations | À vérifier |
| 32 | Opérations : sélection multiple et suppression groupée ; sous-lignes du versement au libellé de chaque charge | À vérifier |
| 33 | Sécurité des données : annuler et rétablir (⌘Z), corbeille de trente jours, sauvegarde automatique quotidienne | À vérifier |
| 34 | Saisie rapide : dupliquer, favoris, règle et charge fixe depuis une opération, modification groupée, calcul dans le montant | À vérifier |
| 35 | Navigation : recherche globale (⌘K), raccourcis des rubriques et des périodes, rubrique et filtres mémorisés | À vérifier |
| 36 | Automatismes du mois : rappels sur l'Accueil (versement au compte commun, charges fixes en attente), saisie groupée des charges fixes, contrôle avant clôture | À vérifier |
| 37 | Alertes : notifications du Mac (enveloppe dépassée, charge fixe en attente, date limite de contrat), pastille du Dock pour les opérations de l'iPhone | À vérifier |
| 38 | Import et export : format de relevé retenu par banque (colonnes réglables), export CSV de la liste affichée, bilan annuel à imprimer | À vérifier |
| 39 | Confort : pièces jointes sur une opération, note sur un compte, un contrat ou un bien, choix des colonnes (Portefeuille, Opérations) | À vérifier |
| 40 | iPhone, prototype : app web hors ligne dont le moteur est le modèle Swift compilé (dossier `Web/`), modes « iPhone seul » et « avec le Mac » | Prototype vérifié |
| 41 | Copie des données déposée pour l'app de l'iPhone (réglage désactivé par défaut) | À vérifier |
| 42 | iPhone : application web complète (dossier `Web/`), seize rubriques, deux modes, hors ligne | Vérifié ici, à essayer sur l'iPhone |
| 43 | iPhone : nouvelle apparence (spectre des dépenses, pastilles de catégorie, graphiques), catégorie devinée, règles, clôture, contrats, objectifs | Vérifié ici, à essayer sur l'iPhone |
| 44 | iPhone : direction visuelle « Carte » (comptes en cartes à facettes, actions directes, tuiles, police Manrope embarquée) | Vérifié ici, à essayer sur l'iPhone |
| 45 | iPhone : visite guidée, annulation d'un envoi au Mac (jeton de dépôt côté Mac), rubrique Marché et signaux | iPhone vérifié ici ; Mac à vérifier |
| 46 | Mac : suivre dans « Marché et signaux » un titre hors portefeuille (liste partagée avec l'iPhone) | À vérifier |
| 47 | Mac : graphique du cours avec indicateurs au choix, alerte de la meilleure règle (achat ou vente validé) | À vérifier |
| 48 | Mac : recherche dans un indice (CAC 40, DAX, Euro Stoxx 50) des actions à 3 critères haussiers ou plus et dont la meilleure règle est à l'achat ; option PEA indicative | À vérifier |
| 49 | Mac : recherche élargie à dix indices (CAC Next 20, Mid 60, SBF 120, Small, All-Tradable, AEX, BEL 20), relevés six titres à la fois ; PEA indicatif affiné (foncières, sièges hors d'Europe) | À vérifier |
| 50 | Vitesse et contrôle : dates calculées sans le calendrier du système, historiques de cours et synthèses mémorisés, rapprochement des charges fixes allégé ; remise à la date du jour quand l'app reste ouverte la nuit | À vérifier |
| 51 | Analyse technique étendue : séances complètes (ouverture, plus haut, plus bas, volume), figures chartistes rejouées, chandeliers, ATR, ADX, stochastique, Ichimoku, SAR, volume, Fibonacci, force relative ; décision du jour avec stop et objectif | À vérifier |
| 52 | Charges fixes : rattachement parmi toutes les opérations libres de la période ouverte (avec recherche), échéance choisie respectée, libellés réels retenus pour un rattachement automatique les mois suivants | À vérifier |
| 53 | Charges fixes : sélecteur étendu à toutes les opérations de la période (virements, opérations déjà rattachées) ; choix de la charge fixe à la saisie ou à la modification d'une opération | À vérifier |
| 54 | Périodes, lot 1 : « salaire calendaire » à la place de « arrivée du salaire » (chaque salaire finance un mois, proposé à la suite et confirmé), budget et clôture rangés par mois, conversion avec copie préalable, périodes clôturées intactes et convertibles une à une | À vérifier |
| 55 | Périodes, lot 2 : chaque échéance d'une charge fixe appartient à une période (à la suite, une par période en salaire calendaire), l'opération qui la règle compte dans cette période, déplacement manuel d'une opération vers la période voisine, rangement figé à la clôture | À vérifier |
| 56 | Périodes, lot 3 : calendrier unique. « Ce mois-ci » est la période en cours ; charges fixes, calendrier, répartition, analyse, bilan annuel et comptes suivent le découpage choisi. Impôts et emploi à domicile restent en année civile ; patrimoine, prêts et bourse en dates réelles | À vérifier |
| 57 | Profils : écran d'ouverture à vignettes, code à douze chiffres (empreinte seulement), rôles administrateur / adulte / enfant, comptes personnels et communs, écran simplifié de l'enfant, rubriques du foyer réservées aux administrateurs | À vérifier |

Compilé et testé sur GitHub à chaque lot. Les lots 31 à 49, fusionnés sans compilation en novembre 2026
(quota de compilation épuisé), ont été compilés et testés ensemble le 1er décembre 2026 : l'app se construit
et tous les tests passent. Les écrans des lots 3b à 12 restent à
vérifier à l'usage sur le Mac.

### Pas encore fait

- iPhone et synchronisation.

## Installer

Chaque changement de `main` crée une version `prism-N` dans les « Releases » : `PRISM.zip`, à ouvrir puis à glisser dans Applications. L'app garde ses données d'une version à l'autre.

## Organisation

- `PRISM/Modele` : lecture de l'export, comptes, opérations, calculs de solde.
- `PRISM/Stockage` : chargement et conservation des données.
- `PRISM/Vues` : les écrans.
- `PRISMTests` : vérification automatique des calculs.

## Données personnelles

Le fichier `balance-export-….json` contient des données financières. Il ne doit jamais
être placé dans ce dossier : `.gitignore` l'exclut par précaution.
