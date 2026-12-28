//
//  Help.swift
//  PRISM
//
//  L'aide intégrée : des réponses rédigées, propres à chaque écran, que l'on
//  retrouve par une recherche, et le circuit découverte. Tout est dans
//  l'application : rien ne part en ligne.
//

import Foundation

/// Une question et sa réponse.
nonisolated struct HelpTopic: Identifiable, Hashable, Sendable {
    var id: String
    /// Écran concerné (valeur brute de la rubrique), ou nil pour une question générale.
    var screen: String?
    var question: String
    var answer: String
    /// Mots que l'on peut taper sans qu'ils figurent dans la question.
    var keywords: String = ""
    /// Rubrique à ouvrir depuis la réponse, et l'intitulé du bouton.
    var link: String?
    var linkTitle: String?
}

nonisolated enum HelpLibrary {
    /// Mots trop courants pour départager deux réponses.
    private static let stopWords: Set<String> = ["les", "des", "une", "mon", "mes", "que", "qui", "est", "pas", "pour", "par", "sur", "dans", "avec",
                                                 "comment", "pourquoi", "quoi", "quel", "quelle", "faire", "peut", "sont", "ont", "mais", "son", "ses",
                                                 "aux", "cela", "cette", "ces", "elle", "ils", "moi", "veut", "dire", "fait"]

    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    }

    /// Les mots utiles d'une question : sans accents, sans mots vides, au moins trois lettres.
    static func words(_ text: String) -> [String] {
        fold(text).split { !$0.isLetter && !$0.isNumber }.map { String($0) }.filter { $0.count >= 3 && !stopWords.contains($0) }
    }

    /// Un mot en retrouve un autre s'ils commencent pareil : « enveloppes » trouve « enveloppe ».
    private static func hits(_ word: String, in haystack: [String]) -> Bool {
        let stem = word.count > 5 ? String(word.prefix(word.count - 2)) : word
        return haystack.contains { $0.hasPrefix(stem) || (stem.count >= 4 && stem.hasPrefix($0) && $0.count >= 4) }
    }

    /// Réponses les plus proches d'une question, la meilleure d'abord. L'écran ouvert départage les ex æquo.
    static func search(_ query: String, screen: String? = nil, limit: Int = 6) -> [HelpTopic] {
        let asked = words(query)
        guard !asked.isEmpty else { return [] }
        var scored: [(topic: HelpTopic, score: Int)] = []
        for topic in topics {
            let inQuestion = words(topic.question), inKeywords = words(topic.keywords), inAnswer = words(topic.answer)
            var score = 0
            for word in asked {
                if hits(word, in: inQuestion) { score += 5 } else if hits(word, in: inKeywords) { score += 4 } else if hits(word, in: inAnswer) { score += 1 }
            }
            if score > 0 {
                if let screen, topic.screen == screen { score += 1 }
                scored.append((topic, score))
            }
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.topic.id < $1.topic.id }
        return scored.prefix(limit).map { $0.topic }
    }

    static func topics(for screen: String) -> [HelpTopic] { topics.filter { $0.screen == screen } }

    static let popularIDs = ["ops-saisir", "home-reste", "budget-fixes", "loans-bien", "data-ou"]
    static var popular: [HelpTopic] { popularIDs.compactMap { id in topics.first { $0.id == id } } }

    static let topics: [HelpTopic] = [
        // Accueil
        HelpTopic(id: "home-reste", screen: "overview", question: "Comment est calculé le reste en fin de période ?",
                  answer: "PRISM part du solde de vos comptes courants aujourd'hui, puis ajoute ce qui est déjà prévu d'ici la fin de la période : les opérations datées dans le futur et les charges fixes pas encore passées. Quand un salaire tombe en fin de période, le reste se lit la veille de son arrivée, car ce salaire ouvre la période suivante. L'épargne et les placements ne comptent pas.",
                  keywords: "solde prévision baisse baissé restera veille salaire courbe", link: "recurring", linkTitle: "Ouvrir Charges fixes"),
        HelpTopic(id: "home-pastilles", screen: "overview", question: "Que veulent dire les pastilles des six périodes ?",
                  answer: "Chaque pastille est une période passée, d'un salaire à la veille du suivant. Elle est verte si la période a dégagé plus qu'elle n'a dépensé, rouge sinon.",
                  keywords: "balance positif négatif vert rouge mois"),
        HelpTopic(id: "home-modules", screen: "overview", question: "Ajouter, déplacer ou retirer un module de l'Accueil",
                  answer: "Cliquez sur « Personnaliser ». Chaque module se déplace en le faisant glisser, change de taille (S, M, L) et se retire. La galerie à droite propose les modules absents. « Rétablir » revient à la disposition d'origine.",
                  keywords: "personnaliser disposition widget carte taille"),
        HelpTopic(id: "home-clavier", screen: "overview", question: "Rechercher partout et naviguer au clavier",
                  answer: "⌘K ouvre la recherche globale : écrans, opérations (par mot ou par montant), comptes, charges fixes, contrats, objectifs et réponses de l'aide ; Entrée ouvre le premier résultat. ⌘1 à ⌘9 ouvrent les neuf premières rubriques de la barre latérale. ⌥⌘← et ⌥⌘→ reculent ou avancent d'une période. PRISM rouvre sur la rubrique où vous étiez, et les filtres des Opérations sont gardés.",
                  keywords: "raccourci clavier recherche trouver commande touche navigation"),
        HelpTopic(id: "home-masquer", screen: "overview", question: "Masquer les montants",
                  answer: "L'œil, en haut de la barre latérale, masque tous les montants de l'application. Un second clic les affiche. Utile avant une capture d'écran ou en déplacement.",
                  keywords: "cacher confidentialité oeil capture"),
        HelpTopic(id: "home-anneau", screen: "overview", question: "Pourquoi l'anneau des dépenses suit-il le Budget ?",
                  answer: "L'anneau compte les dépenses comme le Budget : charges fixes comprises, virements rangés dans une catégorie compris, remboursements déduits. Les deux écrans donnent ainsi le même total.",
                  keywords: "catégories camembert total différent", link: "budget", linkTitle: "Ouvrir le Budget"),

        // Opérations
        HelpTopic(id: "ops-saisir", screen: "operations", question: "Saisir une dépense, un revenu ou un virement",
                  answer: "Cliquez sur « + » ou tapez ⌘N. Choisissez la nature, le montant, la date, puis le libellé : dès trois lettres, PRISM propose une catégorie. Un virement demande le compte de départ et le compte d'arrivée.",
                  keywords: "ajouter nouvelle opération créer", link: "operations", linkTitle: "Ouvrir Opérations"),
        HelpTopic(id: "ops-proposition", screen: "operations", question: "D'où vient la proposition de catégorie ?",
                  answer: "D'abord de vos règles de catégorisation : si une règle correspond au libellé, elle s'applique d'elle-même. Sinon de votre historique : PRISM cherche les opérations au libellé proche et retient la catégorie la plus utilisée.",
                  keywords: "suggestion automatique règle classer", link: "settings", linkTitle: "Voir les règles dans Réglages"),
        HelpTopic(id: "ops-vite", screen: "operations", question: "Saisir plus vite",
                  answer: "Clic droit sur une opération : « Dupliquer… » en ouvre une copie datée d'aujourd'hui ; « Ajouter aux favoris » la range sous le bouton étoile, d'où elle se ressaisit en un clic ; « En faire une charge fixe… » en reprend le montant, le libellé et le jour ; « Toujours classer ce libellé ainsi » crée la règle de catégorie. Dans tout champ de montant, vous pouvez taper un calcul : 12,50+8 ou 3x4,5.",
                  keywords: "dupliquer copier favori modèle étoile règle charge fixe calcul addition rapide"),
        HelpTopic(id: "ops-plusieurs", screen: "operations", question: "Supprimer plusieurs opérations d'un coup",
                  answer: "Le bouton « Sélectionner » de la barre d'outils fait apparaître une case devant chaque opération. Cochez-en plusieurs, ou « Tout cocher » pour toutes celles affichées. « Modifier » les pointe, change leur catégorie ou leur compte d'un coup ; « Supprimer… » les supprime. La suppression est confirmée, puis définitive. Si l'une des opérations est dans une période clôturée, aucune n'est supprimée.",
                  keywords: "sélection multiple cocher effacer lot masse"),
        HelpTopic(id: "ops-pointer", screen: "operations", question: "Pointer une opération",
                  answer: "Le rond à droite de chaque ligne pointe ou dépointe l'opération, sans ouvrir sa fiche. Le filtre « À pointer » ne garde que celles qui ne le sont pas encore.",
                  keywords: "rapprocher rapprochement relevé cocher"),
        HelpTopic(id: "ops-chercher", screen: "operations", question: "Chercher une opération",
                  answer: "La recherche porte sur le libellé, la catégorie, le compte, la note et le montant. Elle se limite à la période affichée ; si rien ne correspond, un bouton l'étend à tout l'historique.",
                  keywords: "trouver retrouver filtre historique"),
        HelpTopic(id: "ops-apart", screen: "operations", question: "Pourquoi certaines opérations portent-elles « suivi à part » ?",
                  answer: "Elles viennent du compte d'un enfant ou d'un proche. Elles restent visibles, mais ne comptent dans aucun total du foyer. Les totaux ne les concernent que si vous filtrez sur ce compte.",
                  keywords: "enfant compte titulaire exclu total"),
        HelpTopic(id: "ops-ventiler", screen: "operations", question: "Répartir une opération entre plusieurs catégories",
                  answer: "Dans la fiche de l'opération, « Ventiler » découpe le montant en plusieurs parts, chacune avec sa catégorie. Les parts restent liées : le budget les compte séparément, les charges fixes les reconnaissent ensemble.",
                  keywords: "ventilation split diviser partager"),
        HelpTopic(id: "ops-virement", screen: "operations", question: "Faire compter un virement dans le budget",
                  answer: "Un virement qui part d'un compte courant peut porter une catégorie de budget, par exemple Épargne. Sa sortie compte alors dans l'enveloppe comme une dépense ; l'arrivée sur l'autre compte reste neutre.",
                  keywords: "épargne transfert catégorie enveloppe"),

        // Budget
        HelpTopic(id: "budget-enveloppe", screen: "budget", question: "Comment fonctionne une enveloppe ?",
                  answer: "Une enveloppe est un plafond pour une catégorie, par période ou par semaine. Sa jauge se remplit avec vos dépenses ; elle passe à l'orange près du plafond et au rouge au-delà. Cliquez une enveloppe pour voir ses opérations.",
                  keywords: "plafond jauge dépassé catégorie limite"),
        HelpTopic(id: "budget-fixes", screen: "budget", question: "Pourquoi mes charges fixes apparaissent-elles dans les enveloppes ?",
                  answer: "Chaque charge fixe se range dans l'enveloppe de sa catégorie, sous « Récurrentes ». Le total affiché les inclut, mais le « reste » ne porte que sur les dépenses non récurrentes : une charge fixe est engagée, pas pilotable. Sans enveloppe pour sa catégorie, elle figure sous « Charges fixes sans enveloppe ».",
                  keywords: "récurrentes loyer abonnement engagé", link: "recurring", linkTitle: "Ouvrir Charges fixes"),
        HelpTopic(id: "budget-reconnue", screen: "budget", question: "Comment une opération est-elle reconnue comme le paiement d'une charge fixe ?",
                  answer: "Il faut le même compte, une échéance due ce mois-là, un montant à 10 % près, un libellé compatible, et la même catégorie quand les deux en ont une. Un prélèvement passé à sept jours au plus de l'échéance du mois voisin la règle aussi. Une opération ventilée compte par son total, ou par une seule part si c'est elle qui a le bon montant. Si une opération n'est pas reconnue, rattachez-la à la main depuis Charges fixes : son libellé réel est alors retenu, et les suivantes au même libellé, sur le même compte, seront reconnues toutes seules, même avec un montant différent (jusqu'à moitié en plus ou en moins) ou une autre catégorie.",
                  keywords: "rapprochement payée attente reconnaissance rattacher fin mois"),
        HelpTopic(id: "budget-revenu", screen: "budget", question: "D'où vient le revenu attendu du budget ?",
                  answer: "De vos revenus récurrents, saisis dans Charges fixes, sauf si vous avez fixé un montant à la main. Enregistrer une fiche de paie peut aligner le revenu récurrent « Salaire » sur le net à payer.",
                  keywords: "salaire revenus fiche paie", link: "tax", linkTitle: "Ouvrir Paie et impôt"),
        HelpTopic(id: "budget-semaine", screen: "budget", question: "À quelle période une semaine est-elle rattachée ?",
                  answer: "Une enveloppe hebdomadaire rattache chaque semaine à la période où tombe son lundi. Une dépense faite jusqu'à six jours après la fin d'une période peut donc encore compter dans celle-ci.",
                  keywords: "hebdomadaire lundi semaines"),

        // Calendrier, Analyse
        HelpTopic(id: "cal-lire", screen: "calendar", question: "Que montre le calendrier ?",
                  answer: "Le mois jour par jour : les opérations passées, les échéances de charges fixes pas encore réglées, et les dates limites de vos contrats.",
                  keywords: "mois jour échéance date"),
        HelpTopic(id: "ana-mois", screen: "analysis", question: "Quel calendrier suivent l'analyse et les autres écrans ?",
                  answer: "Un seul : celui que vous avez choisi dans Réglages › Périodes. « Ce mois-ci » désigne partout la période en cours ; en salaire calendaire, la période ouverte par la paie de fin novembre est décembre. Charges fixes, calendrier, répartition, analyse et bilan annuel comptent par période, chacune désignée par son mois ; les périodes n'ont donc pas toutes la même durée. Restent en dates réelles : les impôts et l'emploi à domicile (année civile), le patrimoine, les prêts et la bourse. En mois civil, rien ne change.",
                  keywords: "tendance taux épargne période différent calendrier unique mois civil année"),

        // Charges fixes
        HelpTopic(id: "rec-creer", screen: "recurring", question: "Créer une charge fixe",
                  answer: "Cliquez sur « + » : nature (dépense, revenu ou virement), montant, libellé, compte, jour du mois et fréquence. Le libellé compte : il sert à reconnaître le prélèvement réel.",
                  keywords: "ajouter récurrence abonnement loyer prélèvement"),
        HelpTopic(id: "rec-attente", screen: "recurring", question: "Pourquoi une charge fixe est-elle « en attente » ?",
                  answer: "Son échéance est passée et aucune opération du mois ne lui correspond. Soit le prélèvement n'a pas eu lieu, soit l'opération a un autre compte, un libellé différent ou un montant qui s'écarte de plus de 10 %. Dans ce cas, « Déjà payée ? Rattacher une opération… » sous l'échéance permet de la désigner parmi toutes les opérations de la période, et de la précédente tant qu'elle n'est pas clôturée : virements compris, et même celles déjà rattachées à une autre charge fixe, qui la perd alors (un champ de recherche filtre la liste). PRISM retient le libellé réel de l'opération choisie : le mois suivant, l'opération au même libellé sera rattachée sans intervention. On peut aussi désigner la charge fixe au moment de saisir ou de modifier une opération : « Règle la charge fixe », dans la fenêtre de l'opération. Les libellés retenus figurent dans la fiche de la charge fixe (« Modifier… »), où « Oublier » en retire un ; détacher l'opération l'oublie aussi.",
                  keywords: "retard pas payée non reconnue", link: "operations", linkTitle: "Ouvrir Opérations"),
        HelpTopic(id: "rec-periode", screen: "recurring", question: "Dans quelle période compte une charge fixe ?",
                  answer: "Chaque échéance appartient à une période, et l'opération qui la règle compte dans cette même période, même si elle passe un jour ou deux avant ou après. En salaire calendaire, les échéances se suivent, une par période : une charge qui tombe à partir du jour habituel de la paie compte dans le mois que cette paie finance (le loyer du 30 novembre compte dans décembre), quel que soit le jour où le salaire est réellement arrivé. Ce choix se voit et se change dans la fenêtre de la charge, rubrique « Période » ; « période à vérifier » signale une charge dont le jour est à trois jours ou moins de celui de la paie. Une période clôturée garde ses chiffres.",
                  keywords: "période échéance mois précédent suivant dernier jour loyer salaire décalage"),
        HelpTopic(id: "ops-periode", screen: "operations", question: "Compter une opération dans la période voisine",
                  answer: "Une dépense ou un revenu compte dans la période de sa date. Dans sa fenêtre, « Compte dans la période » permet de la ranger dans la période précédente ou suivante : sa date ne change pas, seuls le budget et la synthèse de la période en tiennent compte. Impossible vers une période clôturée.",
                  keywords: "déplacer période précédente suivante ranger compter date"),
        HelpTopic(id: "rec-abonnements", screen: "recurring", question: "Que montrent les abonnements ?",
                  answer: "Pour chaque charge fixe, les prélèvements réellement retrouvés dans vos opérations. Vous y voyez une hausse de tarif, ou un abonnement qui n'est plus prélevé.",
                  keywords: "hausse augmentation tarif prix"),

        // Comptes, Patrimoine
        HelpTopic(id: "acc-absent", screen: "accounts", question: "Pourquoi un compte n'apparaît-il pas dans Comptes ?",
                  answer: "Il est peut-être plus bas dans la liste. Un compte commun, ou celui d'un autre membre du foyer, est rangé sous « Hors de cette vue ». Le compte d'un enfant ou d'un proche est sous « Suivis à part ».",
                  keywords: "manquant enfant à part", link: "wealth", linkTitle: "Ouvrir Patrimoine"),
        HelpTopic(id: "acc-commun", screen: "accounts", question: "Pourquoi le compte commun n'est-il pas compté ?",
                  answer: "PRISM s'ouvre sur vos comptes à vous : soldes, prévisions, budget, bilans et patrimoine ne comptent ni le compte commun, ni celui d'un autre membre du foyer. Le menu « Mes comptes », en haut de la fenêtre, permet de les ajouter. Un compte est reconnu commun d'après son titulaire ou son nom ; vous pouvez le changer dans sa fiche, avec « Compte commun ». L'impôt et le découpage des périodes ne changent pas avec la vue.",
                  keywords: "joint commun vue mes comptes foyer conjoint total exclu"),
        HelpTopic(id: "acc-placement", screen: "accounts", question: "Comment un compte de placement est-il valorisé ?",
                  answer: "S'il est suivi ligne par ligne dans Portefeuille et que tous ses titres ont un cours, il vaut ses titres au dernier cours plus ses liquidités. Sinon, il vaut la valeur que vous avez saisie sur le compte.",
                  keywords: "valeur PEA assurance vie cours", link: "portfolio", linkTitle: "Ouvrir Portefeuille"),
        HelpTopic(id: "wealth-net", screen: "wealth", question: "Comment est calculé le patrimoine net ?",
                  answer: "Liquidités, épargne, placements et biens, moins le capital restant dû de vos prêts. Pour un bien acheté à deux, seules votre part du bien et votre part des prêts comptent.",
                  keywords: "total actifs dettes immobilier"),
        HelpTopic(id: "wealth-releve", screen: "wealth", question: "À quoi sert le relevé hebdomadaire ?",
                  answer: "PRISM enregistre votre patrimoine une fois par semaine, à l'ouverture de l'application, avec la valeur de chaque placement. La courbe d'évolution apparaît dès le deuxième relevé. Une semaine sans ouverture n'a pas de point.",
                  keywords: "courbe évolution historique semaine suivi"),
        HelpTopic(id: "wealth-reserve", screen: "wealth", question: "Qu'est-ce que la réserve de sécurité ?",
                  answer: "Votre épargne disponible rapportée à vos dépenses mensuelles moyennes : elle dit combien de mois vous tiendriez sans revenu. Le nombre de mois visé se règle dans Réglages.",
                  keywords: "précaution matelas mois couverts", link: "settings", linkTitle: "Ouvrir Réglages"),

        // Prêts
        HelpTopic(id: "loans-bien", screen: "loans", question: "Regrouper des prêts dans un bien",
                  answer: "Un prêt saisi seul apparaît comme un bien à lui tout seul, avec un bouton « Créer le bien… ». Créez le bien, puis ouvrez chaque autre prêt et choisissez ce bien dans « Bien financé ». La propriété, les apports et la clé se règlent alors une fois, sur le bien.",
                  keywords: "maison plusieurs deux rattacher immobilier"),
        HelpTopic(id: "loans-equilibre", screen: "loans", question: "Qu'est-ce que la part d'équilibre ?",
                  answer: "C'est la part des prêts que vous devez porter pour que votre apport et vos remboursements financent exactement votre part du bien. Elle vaut : (votre part du coût − votre apport) ÷ capitaux empruntés. Vous pouvez lui préférer une clé convenue entre vous.",
                  keywords: "clé répartition apport quote-part 50"),
        HelpTopic(id: "loans-avance", screen: "loans", question: "Que veut dire « avance » ?",
                  answer: "Ce que vous avez financé (apport et capital remboursé) au-delà de ce que votre part de propriété appelait. Elle est indicative : ce qu'elle vaut entre vous dépend de votre régime et de l'acte, et se règle chez le notaire.",
                  keywords: "créance apport dû trop payé"),
        HelpTopic(id: "loans-anticipe", screen: "loans", question: "Simuler ou enregistrer un remboursement anticipé",
                  answer: "Dans le détail du prêt, saisissez un montant : PRISM affiche les intérêts économisés, la durée gagnée ou la nouvelle échéance, et le plafond légal de l'indemnité. « Enregistrer ce remboursement » l'inscrit dans le tableau d'amortissement.",
                  keywords: "rembourser avant indemnité pénalité économie"),
        HelpTopic(id: "loans-revente", screen: "loans", question: "Simuler la revente d'un bien",
                  answer: "La carte « Si le bien était vendu aujourd'hui » rembourse d'abord la banque, puis partage le reste. Vous choisissez la situation (acte, clause de reprise des apports, concubins, PACS, mariage) et le sort des apports et des remboursements. PRISM applique la règle choisie ; il ne dit pas laquelle s'impose à vous.",
                  keywords: "vente partage prix apport récupérer notaire"),

        // Portefeuille, Contrats
        HelpTopic(id: "pf-cours", screen: "portfolio", question: "Mettre à jour les cours",
                  answer: "Le bouton de mise à jour interroge un service de cours en ligne pour vos titres. C'est la seule fonction de PRISM qui utilise Internet ; seuls les codes des titres sont envoyés, jamais vos montants.",
                  keywords: "bourse actualiser prix titres internet"),
        HelpTopic(id: "pf-signaux", screen: "portfolio", question: "Que veulent dire la tendance et les signaux ?",
                  answer: "L'onglet « Marchés et signaux » lit les cours de clôture. La tendance compte cinq critères : cours au-dessus de ses moyennes 20 et 200 séances, moyenne 50 au-dessus de la 200, MACD au-dessus de son signal, RSI au-dessus de 50. Un signal marque un franchissement récent : croisement de moyennes, retournement du MACD, RSI sous 30 ou au-dessus de 70, sortie des bandes de Bollinger, plus haut ou plus bas d'un an. Ils décrivent le passé récent ; ce ne sont pas des conseils.",
                  keywords: "rsi macd bollinger moyenne mobile achat vente indice cac bourse trading technique"),
        HelpTopic(id: "pf-lecture", screen: "portfolio", question: "Comment lire le bureau des marchés ?",
                  answer: "En haut de « Marchés et signaux », choisissez un titre ou un indice. Trois cartes le résument : le biais du jour (cinq critères, un mot), la direction du cours sur cinq horizons, et les niveaux clés rangés autour du cours. En dessous, chaque règle simple est rejouée sur un an, cinq ans, dix ans ou tout l'historique (vingt ans au plus), face à « acheter et garder ». L'interrupteur « Aide à la lecture » affiche sous chaque carte comment la lire, et un lexique en bas de page.",
                  keywords: "biais niveaux support résistance backtest rejeu lexique aide lecture tendance horizon"),
        HelpTopic(id: "pf-ia", screen: "portfolio", question: "Faire analyser une société par l'IA",
                  answer: "Dans le détail d'un titre, « Lancer l'analyse… » demande à l'IA une synthèse de l'actualité de la société, de ses comptes et des avis d'analystes, avec ses sources. Il faut une clé API, à enregistrer dans Réglages, volet « Analyse par l'IA ». L'analyse ne se lance que sur votre demande et consomme des tokens facturés. Sans clé, « Copier le dossier » prépare la même demande à coller dans Claude.",
                  keywords: "intelligence artificielle analyste actualité rapport clé api tokens", link: "settings", linkTitle: "Ouvrir Réglages"),
        HelpTopic(id: "ct-echeance", screen: "contracts", question: "Suivre l'échéance d'un contrat",
                  answer: "Saisissez l'échéance, le préavis et la reconduction : PRISM calcule le dernier jour pour résilier et le signale dans le Calendrier. Un contrat peut être lié à sa charge fixe.",
                  keywords: "résilier préavis assurance reconduction"),

        // Foyer
        HelpTopic(id: "tax-fiche", screen: "tax", question: "Que se passe-t-il quand je saisis une fiche de paie ?",
                  answer: "La fiche alimente l'estimation de l'impôt. Elle peut aussi créer l'opération de salaire et aligner le revenu récurrent « Salaire », d'où le budget tire son revenu attendu. La répartition du couple vous propose ensuite ce montant, sans l'appliquer d'office.",
                  keywords: "salaire bulletin net payer"),
        HelpTopic(id: "tax-fiable", screen: "tax", question: "L'impôt estimé est-il fiable ?",
                  answer: "C'est une estimation : le barème appliqué à vos fiches de paie projetées sur l'année, avec votre quotient familial et les crédits tirés des opérations marquées d'une case fiscale. Elle ne remplace pas le simulateur officiel.",
                  keywords: "estimation barème tranche prélèvement source"),
        HelpTopic(id: "share-calcul", screen: "sharing", question: "Comment la part de chacun est-elle calculée ?",
                  answer: "Chaque bloc de dépenses a sa règle : au prorata des revenus, moitié chacun, tout pour l'un, montants fixes, ou égalisation du reste à vivre. PRISM en déduit ce que chacun doit verser au compte commun.",
                  keywords: "couple prorata moitié commun reste à vivre"),
        HelpTopic(id: "share-versement", screen: "sharing", question: "Créer l'opération du versement au compte commun",
                  answer: "Le bouton « Créer l'opération… », dans la Répartition comme dans la barre d'outils des Opérations, enregistre ce que vous versez au compte commun : une dépense du montant calculé, ventilée en une sous-ligne par charge de la répartition, à son libellé. La catégorie de chaque charge se choisit dans sa ligne de répartition ; à défaut, PRISM la devine d'après le libellé. Relancer le bouton pour le même mois remplace l'opération au lieu de la doubler.",
                  keywords: "virement joint commun ventiler automatique dépense split parts", link: "operations", linkTitle: "Ouvrir Opérations"),
        HelpTopic(id: "help-cout", screen: "homeHelp", question: "Comment est calculé le coût réel d'un emploi à domicile ?",
                  answer: "Salaires et cotisations, moins les aides, moins le crédit d'impôt. Le crédit dépend de vos revenus d'il y a deux ans, que PRISM reprend de l'estimation d'impôt.",
                  keywords: "garde nounou ménage crédit impôt aides"),

        // Réglages, Données
        HelpTopic(id: "set-periodes", screen: "settings", question: "Choisir le découpage des périodes",
                  answer: "Trois découpages : le mois civil, un jour fixe du mois, ou le salaire calendaire. En salaire calendaire, chaque salaire finance un mois, quelle que soit sa date : celui de fin novembre finance décembre. Le premier salaire rattaché à un mois ouvre la période de ce mois, qui dure jusqu'à la veille du premier salaire du mois suivant, et se prolonge tant que celui-ci n'est pas saisi. Le budget et la clôture sont rangés par mois : corriger la date d'un salaire ne les déplace plus.",
                  keywords: "mois salaire jour début fin calendaire paie"),
        HelpTopic(id: "set-profils", screen: "settings", question: "Créer des profils et choisir qui voit quoi",
                  answer: "Réglages › Profils. Sans profil, PRISM s'ouvre directement. Dès qu'un profil existe, l'ouverture demande un code à douze chiffres : un administrateur voit ensuite toutes les vignettes et peut entrer dans n'importe laquelle ; un adulte ou un enfant ne voit que la sienne. Un adulte voit ses comptes personnels et les comptes communs (ceux qui n'appartiennent à personne) ; un enfant ne voit que ses comptes, sur un écran simplifié, sans rien pouvoir modifier. Réglages, Données, Patrimoine, Prêts, Paie et impôt, Répartition et Emploi à domicile sont réservés aux administrateurs. Le premier profil est forcément un administrateur, et il en reste toujours un.",
                  keywords: "profil profils enfant adulte administrateur vignette code douze chiffres famille accès"),
        HelpTopic(id: "set-profils-code", screen: "settings", question: "Code oublié, et ce que le code protège",
                  answer: "PRISM ne garde qu'une empreinte du code : il ne peut pas vous le rappeler. Sur l'écran d'ouverture, « Code oublié ? » ouvre les vignettes avec Touch ID ou le mot de passe de la session du Mac ; choisissez ensuite un nouveau code dans Réglages › Profils. Cinq codes faux de suite imposent une attente. Le code protège l'affichage dans l'app, pas le fichier de données, qui n'est pas chiffré : gardez votre session du Mac verrouillée.",
                  keywords: "code oublié touch id mot de passe sécurité chiffré empreinte verrouiller"),
        HelpTopic(id: "set-salaire-mois", screen: "settings", question: "Choisir le mois que finance un salaire",
                  answer: "PRISM propose le mois qui suit celui du dernier salaire de la même paie (même compte, même libellé) ; pour un premier salaire, le mois suivant s'il arrive à partir du 15. La proposition sert tout de suite et reste « à confirmer » : validez-la ou corrigez-la dans Réglages › Périodes, ou dans la fenêtre du salaire, à la ligne « Finance le mois ». Deux salaires rattachés au même mois partagent la même période : le premier arrivé l'ouvre.",
                  keywords: "salaire mois rattacher confirmer proposé conjoint deux paie finance"),
        HelpTopic(id: "set-salaire-conversion", screen: "settings", question: "Passer de l'ancien découpage « arrivée du salaire » au salaire calendaire",
                  answer: "L'ancien découpage reste en service tant que vous ne changez rien. Dans Réglages › Périodes, choisir « Salaire calendaire » le convertit : une copie des données est gardée avant, chaque salaire reçoit le mois de la période qu'il ouvrait, et les périodes gardent leurs dates. Les périodes déjà clôturées ne sont pas touchées ; le bouton « Convertir », sur chacune, la recalcule selon le salaire calendaire puis la clôture de nouveau avec son mois. La conversion s'annule par Édition › Annuler.",
                  keywords: "convertir conversion ancien arrivée salaire clôturée transformer format"),
        HelpTopic(id: "set-cloture", screen: "settings", question: "Clôturer une période",
                  answer: "Une période clôturée ne peut plus être modifiée : ses opérations sont verrouillées. Vous pouvez la rouvrir à tout moment depuis Réglages.",
                  keywords: "verrouiller fermer bloquer modifier"),
        HelpTopic(id: "set-import", screen: "settings", question: "Importer un relevé bancaire",
                  answer: "Dans Réglages, l'import lit un fichier CSV de votre banque. Vous indiquez les colonnes (date, libellé, montant), PRISM écarte les opérations déjà présentes et applique vos règles de catégorisation.",
                  keywords: "csv banque fichier relevé doublon"),
        HelpTopic(id: "set-iphone", screen: "settings", question: "Saisir une opération depuis l'iPhone",
                  answer: "Un raccourci de l'iPhone dépose un petit fichier par opération dans un dossier iCloud Drive. PRISM relit ce dossier à l'ouverture, vous montre les opérations reçues, et efface chaque fichier une fois l'opération enregistrée ou écartée. Le dossier se désigne dans Réglages, volet « Saisie depuis l'iPhone ».",
                  keywords: "téléphone raccourci dépôt icloud mobile ajouter"),
        HelpTopic(id: "data-ou", screen: "data", question: "Où sont mes données ?",
                  answer: "Dans un fichier sur ce Mac, dans le dossier privé de l'application. Rien n'est envoyé en ligne. La seule connexion possible est la mise à jour des cours de bourse, à votre demande.",
                  keywords: "confidentialité sécurité fichier sauvegarde cloud internet"),
        HelpTopic(id: "data-annuler", screen: "data", question: "Annuler une erreur",
                  answer: "Trois filets, du plus proche au plus lointain. Édition › Annuler (⌘Z) défait la dernière modification, et les vingt précédentes, tant que PRISM reste ouvert. La corbeille, dans l'écran Données, garde trente jours les opérations supprimées : « Remettre » les replace. Enfin PRISM garde une copie de vos données à la première ouverture de chaque jour, les dix dernières : « Restaurer… » revient à l'état de ce jour-là.",
                  keywords: "annuler undo défaire corbeille supprimé récupérer sauvegarde restaurer erreur"),
        HelpTopic(id: "data-repartir", screen: "data", question: "Repartir d'un nouvel export de Balance",
                  answer: "L'écran Données permet de réimporter un fichier d'export. Attention : il remplace toutes les données de PRISM, y compris ce que vous y avez saisi depuis.",
                  keywords: "réimporter remplacer export balance google"),
        HelpTopic(id: "recurring-groupe", screen: "recurring", question: "Saisir d'un coup les charges fixes en attente",
                  answer: "Quand des échéances du mois sont passées sans opération reconnue, une barre orange apparaît en tête de l'écran Charges fixes. Son bouton crée une opération par échéance, datée du jour de l'échéance, au montant de la charge fixe, et rattachée à elle. ⌘Z annule l'ensemble. Si l'opération existe déjà sous un autre libellé, préférez « Rattacher une opération… » par clic droit.",
                  keywords: "attente retard saisir toutes groupée lot échéances", link: "recurring", linkTitle: "Ouvrir les Charges fixes"),
        HelpTopic(id: "settings-cloture-guidee", screen: "settings", question: "Que vérifier avant de clôturer une période ?",
                  answer: "Réglages › Périodes › « Clôturer… » ouvre un contrôle : période terminée, opérations pointées, opérations sans catégorie, charges fixes passées, opérations de l'iPhone en attente. Chaque point ouvert indique où le régler. Vous pouvez clôturer quand même : une clôture se rouvre à tout moment.",
                  keywords: "clôture clôturer contrôle vérification fin de mois pointage", link: "settings", linkTitle: "Ouvrir les Réglages"),
        HelpTopic(id: "overview-rappels", screen: "overview", question: "À quoi servent les bandeaux en tête de l'Accueil ?",
                  answer: "Ils rappellent ce qui attend un geste ce mois-ci : le versement au compte commun tant que son opération n'est pas créée (le bouton la crée, avec une sous-ligne par charge), et les charges fixes dont l'échéance est passée sans opération reconnue. Ils disparaissent d'eux-mêmes une fois le geste fait, et ne s'affichent que sur la période en cours.",
                  keywords: "rappel bandeau versement compte commun attente alerte", link: nil, linkTitle: nil),
        HelpTopic(id: "budget-reconduire", screen: "budget", question: "Faut-il reconduire le budget chaque mois ?",
                  answer: "Non. Une enveloppe vaut pour la période où vous la fixez et pour toutes les suivantes, jusqu'à ce que vous la changiez. Modifier une enveloppe ne touche pas les périodes passées.",
                  keywords: "reconduire recopier copier mois suivant report enveloppes"),
        HelpTopic(id: "settings-alertes", screen: "settings", question: "Recevoir des notifications du Mac",
                  answer: "Réglages › Alertes. Une fois activées (macOS demande l'autorisation), PRISM signale une enveloppe dépassée, une charge fixe dont l'échéance est passée depuis cinq jours sans opération reconnue, et la date limite d'un contrat qui approche. Les alertes sont calculées quand PRISM s'ouvre ou revient au premier plan : PRISM fermé, rien n'est envoyé. Chacune ne part qu'une fois ; cliquer dessus ouvre la rubrique concernée. Montants masqués, elles n'en contiennent aucun. L'icône du Dock porte aussi le nombre d'opérations reçues de l'iPhone.",
                  keywords: "notification alerte rappel prévenir pastille dock badge dépassement", link: "settings", linkTitle: "Ouvrir les Réglages"),
        HelpTopic(id: "settings-format-banque", screen: "settings", question: "Ma banque a des colonnes que PRISM ne reconnaît pas",
                  answer: "Dans Réglages › Import bancaire, une fois le fichier choisi, la section « Colonnes du fichier » montre ce que PRISM a compris : indiquez quelle colonne porte la date, le libellé, le montant (ou le débit et le crédit). À l'import, ce format est retenu avec le compte : le prochain relevé aux mêmes colonnes sera lu de la même façon, sans rien régler.",
                  keywords: "csv relevé colonnes format banque mémoriser correspondance import", link: "settings", linkTitle: "Ouvrir les Réglages"),
        HelpTopic(id: "operations-export", screen: "operations", question: "Exporter les opérations vers un tableur",
                  answer: "Dans Opérations, le bouton « Exporter en CSV » de la barre d'outils enregistre la liste affichée, telle que filtrée : période, compte, recherche. Le fichier s'ouvre dans Numbers ou Excel, et se relit par l'import de PRISM.",
                  keywords: "export csv excel numbers tableur enregistrer liste sortir", link: "operations", linkTitle: "Ouvrir Opérations"),
        HelpTopic(id: "analysis-bilan", screen: "analysis", question: "Imprimer le bilan d'une année",
                  answer: "Dans Analyse, le bouton « Bilan annuel » résume une année : revenus, dépenses, épargne, mois par mois, par catégorie, et les plus grosses dépenses. « Ouvrir pour imprimer » ouvre la page dans le navigateur, où ⌘P l'imprime ou l'enregistre en PDF ; « Enregistrer… » en garde le fichier. La page reste sur ce Mac.",
                  keywords: "bilan annuel année imprimer pdf rapport résumé", link: "analysis", linkTitle: "Ouvrir l'Analyse"),
        HelpTopic(id: "operations-piece-jointe", screen: "operations", question: "Joindre une facture ou un reçu à une opération",
                  answer: "Clic droit sur l'opération, « Joindre un fichier… ». Le fichier est copié dans le dossier privé de PRISM, sur ce Mac ; un trombone le signale sur la ligne. Le même menu l'ouvre ou le retire (il part alors à la corbeille du Mac). Les pièces jointes ne font pas partie de la sauvegarde quotidienne, qui ne garde que les données.",
                  keywords: "pièce jointe facture reçu justificatif fichier pdf photo trombone", link: "operations", linkTitle: "Ouvrir Opérations"),
        HelpTopic(id: "accounts-note", screen: "accounts", question: "Garder une note sur un compte, un contrat ou un bien",
                  answer: "Une ligne « note » figure dans le volet d'un compte, dans la fiche d'un contrat et en tête d'un bien : numéro de client, nom du conseiller, date à retenir. « Ajouter une note… » ouvre une bulle pour l'écrire ; la note s'enregistre aussitôt.",
                  keywords: "note mémo remarque commentaire conseiller numéro client"),
        HelpTopic(id: "portfolio-colonnes", screen: "portfolio", question: "Alléger un tableau : choisir les colonnes",
                  answer: "Dans Portefeuille, le bouton à curseurs en haut de chaque compte masque la courbe sur un an, le poids ou la plus-value. Dans Opérations, le bouton « Colonnes » de la barre d'outils masque la catégorie ou le compte de chaque ligne. Le choix est retenu d'une ouverture à l'autre.",
                  keywords: "colonnes masquer afficher tableau dense alléger personnaliser"),
        HelpTopic(id: "settings-copie-iphone", screen: "settings", question: "Consulter mes comptes sur l'iPhone",
                  answer: "Dans Réglages › Saisie depuis l'iPhone, « Y déposer une copie des données » écrit le fichier PRISM-donnees.json dans le dossier de dépôt, à l'ouverture de PRISM et chaque fois que vous le quittez. L'app de l'iPhone le charge par « Actualiser depuis le Mac ». Le Mac reste seul à écrire : l'iPhone consulte, et renvoie ses saisies une par une. Ce fichier contient toutes vos données et passe par iCloud ; le réglage est désactivé par défaut.",
                  keywords: "iphone téléphone copie synchroniser consulter mobile icloud", link: "settings", linkTitle: "Ouvrir les Réglages"),
        HelpTopic(id: "portfolio-suivre", screen: "portfolio", question: "Suivre une action que je ne détiens pas",
                  answer: "Dans Portefeuille, onglet « Marché et signaux », le bouton « Suivre un titre » demande un nom et un code (AI.PA pour Paris, AAPL pour New York). Le titre rejoint la barre des titres : tendance, niveaux, signaux et stratégies se lisent comme pour une ligne détenue, sans rien changer à votre portefeuille ni à votre patrimoine. Ses cours sont relevés avec les autres. « Ne plus suivre » le retire ; ses cours déjà relevés sont gardés.",
                  keywords: "suivre surveiller action titre liste watchlist hors portefeuille marché signaux", link: "portfolio", linkTitle: "Ouvrir le Portefeuille"),
        HelpTopic(id: "portfolio-graphique", screen: "portfolio", question: "Choisir les indicateurs tracés sur le graphique d'un titre",
                  answer: "Dans Portefeuille, onglet « Marché et signaux », le graphique du titre choisi se règle par deux commandes : la période (3 mois, 6 mois, 1 an, 5 ans, tout) et le menu « Indicateurs ». Sur le cours : moyennes 20, 50 et 200 séances, bandes de Bollinger, niveaux clés, entrées et sorties de la meilleure règle. Sous le cours : RSI et MACD. Le choix est retenu.",
                  keywords: "graphique courbe cours indicateurs moyenne bollinger rsi macd superposer période", link: "portfolio", linkTitle: "Ouvrir le Portefeuille"),
        HelpTopic(id: "portfolio-alerte", screen: "portfolio", question: "Que signifie « Signal d'achat validé » ?",
                  answer: "PRISM rejoue plusieurs règles simples sur l'historique du titre et retient celle qui a le plus rapporté. Quand cette règle vient de passer à l'achat ou à la vente, à l'une des cinq dernières clôtures, un bandeau vert ou rouge l'annonce au-dessus du graphique, et le titre figure dans « Signaux validés par la meilleure règle ». Le bandeau compare toujours la règle à « Acheter et garder » : si elle n'a pas fait mieux, il le dit. Une règle qui a marché hier peut échouer demain ; ce n'est pas un conseil.",
                  keywords: "alerte signal achat vente règle stratégie meilleure validé bandeau", link: "portfolio", linkTitle: "Ouvrir le Portefeuille"),
        HelpTopic(id: "portfolio-decision", screen: "portfolio", question: "Comment PRISM arrive à « achat », « vente » ou « attendre »",
                  answer: "Dans « Marché et signaux », la carte « Décision du jour » fait voter tous les outils : la tendance, la règle la plus performante sur l'historique, les figures validées récemment (double sommet, double creux, tête-épaules, triangles, canaux, drapeaux, cassures, divergences), la force relative face à l'indice, et, quand les séances complètes sont relevées, l'ADX, Ichimoku, le SAR, le stochastique, le volume et les chandeliers. Chaque outil a un poids ; une figure pèse selon ce qu'elle a donné par le passé sur ce titre, et ne pèse pas si elle y a surtout échoué. Il faut un score d'au moins 3 et 40 % des voix dans le même sens pour sortir de « Attendre ». La carte donne alors un stop (deux fois l'amplitude moyenne, ou le niveau qui invalide la figure), un objectif et le rapport gain pour risque. Ces poids et seuils sont des conventions de PRISM : la synthèse décrit le passé des cours, ce n'est pas un conseil d'investissement.",
                  keywords: "décision achat vente attendre synthèse vote stop objectif risque trader signal", link: "portfolio", linkTitle: "Ouvrir le Portefeuille"),
        HelpTopic(id: "portfolio-figures", screen: "portfolio", question: "Voir les figures (M, W, tête-épaules…) et les chandeliers sur le graphique",
                  answer: "Sur le graphique d'un titre, le menu « Indicateurs » propose une section « Analyse graphique » : chandeliers (sur un an au plus), figures, retracements de Fibonacci, Ichimoku et SAR parabolique ; et sous le cours : volume, stochastique et ADX. Une figure est tracée en pointillés, verte pour un signal d'achat, rouge pour une vente, avec son nom à la séance où elle a été validée et son objectif théorique. La carte « Figures et outils de trader » donne le détail et, pour chaque figure, ce qu'elle a donné sur ce titre vingt séances après sa validation. Chandeliers, volume, ATR, ADX, Ichimoku, SAR et stochastique demandent les séances complètes : « Mettre à jour les cours » les télécharge, sur vingt ans la première fois.",
                  keywords: "figure chartiste double sommet creux tête épaules triangle canal drapeau chandelier bougie fibonacci ichimoku sar adx atr stochastique volume",
                  link: "portfolio", linkTitle: "Ouvrir le Portefeuille"),
        HelpTopic(id: "portfolio-recherche", screen: "portfolio", question: "Trouver dans un indice les actions bien orientées",
                  answer: "Dans Portefeuille, onglet « Marché et signaux », « Rechercher dans un indice » passe au crible un indice : à Paris le CAC 40, le CAC Next 20, le CAC Mid 60, le SBF 120, le CAC Small ou tout le CAC All-Tradable (215 actions) ; ailleurs l'AEX, le BEL 20, le DAX ou l'Euro Stoxx 50. Un grand indice demande quelques minutes la première fois. PRISM relève les cours de chaque action, puis garde celles qui réunissent au moins 3, 4 ou 5 critères haussiers sur 5 et dont la règle la plus performante sur leur historique est aujourd'hui à l'achat. Les signaux d'achat tout frais viennent en tête. « Suivre » ajoute l'action à « Marché et signaux ». L'option « Éligibles au PEA » est une indication tirée de la place de cotation, à vérifier auprès de votre banque. La composition d'un indice change plusieurs fois par an : « Corriger la composition… » permet de la mettre à jour.",
                  keywords: "recherche crible screener indice cac dax stoxx pea haussier action sélection", link: "portfolio", linkTitle: "Ouvrir le Portefeuille"),
        HelpTopic(id: "tour-relancer", screen: nil, question: "Relancer le circuit découverte",
                  answer: "En bas du panneau d'aide, « Circuit découverte » relance la visite en huit étapes. Vous pouvez la quitter à tout moment et la reprendre là où vous l'aviez laissée.",
                  keywords: "visite tour guide présentation démarrage")
    ]
}

/// Une étape du circuit découverte : l'écran à ouvrir, et ce qu'il faut y voir.
nonisolated struct TourStep: Identifiable, Hashable, Sendable {
    var id: Int
    var screen: String
    var title: String
    var text: String
}

nonisolated enum Tour {
    static let steps: [TourStep] = [
        TourStep(id: 0, screen: "overview", title: "L'Accueil",
                 text: "Tout tient ici en un regard : ce qu'il vous restera en fin de période, la courbe du solde, le budget, ce qui arrive. « Personnaliser » permet de composer votre propre Accueil."),
        TourStep(id: 1, screen: "operations", title: "Les opérations",
                 text: "Vos opérations, jour par jour. « + » ou ⌘N en saisit une ; dès trois lettres de libellé, PRISM propose sa catégorie. Le rond à droite d'une ligne la pointe."),
        TourStep(id: 2, screen: "budget", title: "Le budget",
                 text: "Chaque enveloppe est un plafond. Sa jauge se remplit avec vos dépenses, et les charges fixes s'y rangent d'elles-mêmes. Cliquez une enveloppe pour voir ses opérations."),
        TourStep(id: 3, screen: "recurring", title: "Les charges fixes",
                 text: "Loyer, abonnements, salaire, épargne programmée : ce qui revient chaque mois. PRISM reconnaît les prélèvements réels et prévoit ceux qui restent à venir."),
        TourStep(id: 4, screen: "accounts", title: "Les comptes",
                 text: "Vos comptes par type, avec leur solde. Les comptes d'un enfant ou d'un proche sont suivis à part et ne comptent dans aucun calcul."),
        TourStep(id: 5, screen: "wealth", title: "Le patrimoine",
                 text: "Ce que vous possédez moins ce que vous devez. PRISM en fait un relevé chaque semaine pour tracer son évolution."),
        TourStep(id: 6, screen: "loans", title: "Les biens et leurs prêts",
                 text: "Un bien regroupe les prêts qui le financent. Pour un achat à deux, la propriété, les apports et la clé s'y règlent une fois ; PRISM en déduit la part de chacun."),
        TourStep(id: 7, screen: "overview", title: "L'aide reste à portée",
                 text: "Le bouton « Aide », en haut à droite, répond aux questions de l'écran ouvert et permet de relancer ce circuit. Bonne découverte.")
    ]
}

/// Ce qu'un fichier d'export contient, pour le montrer avant de l'adopter.
nonisolated struct ImportSummary: Equatable, Sendable {
    var accounts: Int
    var banks: Int
    var flows: Int
    var firstDate: String?
    var lastDate: String?
    var recurrences: Int
    var loans: Int
    var uncategorized: Int

    init(database: Database) {
        accounts = database.accounts.count
        banks = database.banks.count
        flows = database.flows.count
        firstDate = database.flows.map { $0.date }.min()
        lastDate = database.flows.map { $0.date }.max()
        recurrences = database.recurrences.count
        loans = database.loans.count
        uncategorized = database.flows.filter { !$0.isTransfer && $0.category == nil }.count
    }
}

nonisolated extension Database {
    /// Une base vide, pour partir de zéro.
    static func empty(today: String) -> Database {
        Database(export: ExportFile(format: ExportFile.expectedFormat, version: 1, exportedAt: nil, today: nil, timeZone: nil, sheets: [:]),
                 importedAt: today)
    }

    /// Crée le premier compte d'une base vide, avec sa banque si elle est nommée.
    mutating func addFirstAccount(name: String, bank: String, balance: Double) {
        var bankID: String?
        let bankName = bank.trimmingCharacters(in: .whitespaces)
        if !bankName.isEmpty, let created = Bank(record: ["id": .string(Identifiers.make("bk")), "name": .string(bankName)]) {
            banks.append(created)
            bankID = created.id
        }
        var record: [String: JSONValue] = ["id": .string(Identifiers.make("ac")), "name": .string(name), "type": .string("Courant"),
                                           "start": .number(balance)]
        if let bankID { record["bank"] = .string(bankID) }
        if let account = Account(record: record) { accounts.append(account) }
    }

    mutating func setPeriodConfig(_ config: PeriodConfig) {
        setMeta("periodCfg", .object(["mode": .string(config.mode.rawValue), "anchorDay": .number(Double(config.anchorDay))]))
    }
}
