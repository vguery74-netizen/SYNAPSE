//
//  Autres.swift
//  Les autres rubriques : Calendrier, Analyse, Patrimoine, Prêts et biens,
//  Portefeuille, Contrats, Impôts, Répartition du couple, Aides à domicile.
//  Elles se consultent ; les réglages de fond se font sur le Mac ou, en mode
//  « iPhone seul », viendront au fil des versions.
//

import Foundation

struct Extra {
    struct Entry { var title: String; var icon: String; var screen: String }
    static let entries: [Entry] = [
        Entry(title: "Calendrier", icon: "calendar", screen: "calendar"), Entry(title: "Analyse", icon: "chart", screen: "analysis"),
        Entry(title: "Patrimoine", icon: "bank", screen: "wealth"), Entry(title: "Prêts et biens", icon: "home", screen: "loans"),
        Entry(title: "Portefeuille", icon: "chart", screen: "portfolio"), Entry(title: "Marché et signaux", icon: "pulse", screen: "market"), Entry(title: "Contrats", icon: "doc", screen: "contracts"),
        Entry(title: "Impôts", icon: "percent", screen: "tax"), Entry(title: "Répartition du couple", icon: "people", screen: "sharing"),
        Entry(title: "Aides à domicile", icon: "shield", screen: "homeHelp")
    ]

    var ledger: Ledger
    var database: Database
    var readOnly: Bool

    private var core: Screens { Screens(ledger: ledger, database: database, readOnly: readOnly) }

    func make(_ name: String, _ p: [String: J]) -> J? {
        switch name {
        case "calendar": return calendar(p)
        case "analysis": return analysis(p)
        case "yearReport": return yearReport(p)
        case "wealth": return wealth()
        case "loans": return loans()
        case "portfolio": return portfolio()
        case "market": return market()
        case "stock": return stock(p)
        case "glossary": return glossary()
        case "contracts": return contracts()
        case "tax": return tax(p)
        case "sharing": return sharing(p)
        case "homeHelp": return homeHelp(p)
        default: return nil
        }
    }

    /// Navigation de mois en mois (ou d'année en année).
    private func stepNav(_ screenName: String, title: String, _ p: [String: J], key: String, previous: String, next: String, current: String?) -> J {
        func target(_ value: String?) -> J {
            var params = p
            if let value { params[key] = s(value) } else { params.removeValue(forKey: key) }
            return obj(["kind": s("open"), "screen": s(screenName), "params": .object(params), "replace": b(true)])
        }
        return obj(["title": s(title), "previous": target(previous), "next": target(next), "today": current == nil ? nil : target(nil)])
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded())) %" }

    /// Un graphique en colonnes : revenus et dépenses de chaque mois, à la même échelle.
    private func columns(_ months: [MonthTotals]) -> J {
        let scale = max(months.map { max($0.income, $0.expenses) }.max() ?? 0, 0.01)
        return obj(["type": s("columns"), "bars": .array(months.map {
            obj(["label": s(String(Formats.monthLabel($0.month).prefix(3))), "a": n($0.income / scale), "b": n($0.expenses / scale),
                 "title": s(Formats.monthLabel($0.month) + " : revenus " + Formats.euros($0.income) + ", dépenses " + Formats.euros($0.expenses))])
        }), "legend": .array([s("Revenus"), s("Dépenses")])])
    }

    // MARK: Calendrier

    func calendar(_ p: [String: J]) -> J {
        let current = ledger.currentMonth
        let month = p.opt("month") ?? current
        let period = ledger.periods.period(forMonth: month)
        let calendar = ledger.calendar(of: period)
        var sections: [J] = []
        var entered = 0.0, spent = 0.0, expected = 0.0
        for day in calendar.days where !day.flows.isEmpty || !day.events.contains(where: { !$0.isExpected }) == false || !day.events.isEmpty {
            var rows: [J] = []
            for event in day.events where event.isExpected {
                if let amount = event.amount, amount < 0 { expected += -amount }
                rows.append(row(event.label, detail: "attendu", value: event.amount.map { Formats.signedEuros($0) } ?? "", tone: "soft", icon: "clock"))
            }
            for flow in day.flows {
                if !flow.isTransfer { if flow.isIncome { entered += flow.amount } else { spent += flow.amount } }
                rows.append(core.operationRow(flow, showsDate: false))
            }
            if rows.isEmpty { continue }
            let mark = day.date == ledger.today ? " · aujourd'hui" : ""
            sections.append(section(Formats.longDay(day.date) + mark, rows))
        }
        let top = section("", [figures([figure("Entrées", Formats.euros(entered), tone: "good"), figure("Sorties", Formats.euros(spent)),
                                         figure("Encore attendu", Formats.euros(expected), tone: "soft")])])
        if sections.isEmpty { sections = [section("", [text("Rien sur cette période.")])] }
        return screen("Calendrier", nav: stepNav("calendar", title: period.mode == .calendar ? Formats.monthLabel(month).capitalized : period.label, p, key: "month",
                                                 previous: Dates.addMonths(month, -1), next: Dates.addMonths(month, 1), current: month == current ? nil : current),
                      [top] + sections)
    }

    // MARK: Analyse

    func analysis(_ p: [String: J]) -> J {
        let count = Int(p.str("count")) ?? 6
        let analysis = ledger.analysis(count: count)
        func span(_ value: Int) -> J {
            obj(["title": s("\(value) mois"), "on": b(value == count),
                 "action": obj(["kind": s("open"), "screen": s("analysis"), "params": .object(["count": s(String(value))]), "replace": b(true)])])
        }
        var sections: [J] = [section("", [
            figures([figure("Revenus par mois", Formats.euros(analysis.averageIncome), tone: "good"), figure("Dépenses par mois", Formats.euros(analysis.averageExpenses)),
                     figure("Taux d'épargne", analysis.savingsRate.map { percent($0) } ?? "—")]),
            obj(["type": s("chips"), "chips": .array([span(3), span(6), span(12)])])
        ])]
        let scale = max(analysis.months.map { max($0.income, $0.expenses) }.max() ?? 0, 0.01)
        if analysis.months.count > 1 { sections.append(section("Revenus et dépenses", [columns(analysis.months)])) }
        sections.append(section("Mois par mois", analysis.months.reversed().map { month in
            bar(Formats.monthLabel(month.month).capitalized, detail: "revenus " + Formats.euros(month.income) + " · dépenses " + Formats.euros(month.expenses),
                value: Formats.signedEuros(month.net), ratio: month.expenses / scale, tone: month.net < -0.004 ? "bad" : "")
        }, note: analysis.months.isEmpty ? "L'analyse porte sur les mois complets : il en faut au moins un." : "La barre montre les dépenses du mois."))
        let top = max(analysis.categories.first?.total ?? 0, 0.01)
        sections.append(section("Par catégorie", analysis.categories.prefix(14).map { entry in
            let change = entry.change.map { " · " + ($0 > 0 ? "+" : "") + percent($0) + " sur la durée précédente" } ?? ""
            return bar(entry.name, detail: Formats.euros(entry.monthly) + " par mois" + change, value: Formats.euros(entry.total), ratio: entry.total / top, hue: hue(for: entry.name))
        }))
        let years = ledger.reportYears
        sections.append(section("Bilan annuel", years.prefix(6).map { row("Année " + $0, icon: "doc", action: open("yearReport", ["year": s($0)])) }))
        return screen("Analyse", sections)
    }

    func yearReport(_ p: [String: J]) -> J {
        let year = p.opt("year") ?? String(ledger.currentMonth.prefix(4))
        let report = ledger.yearReport(year)
        var sections: [J] = [section("", [figures([
            figure("Revenus", Formats.euros(report.income), tone: "good"), figure("Dépenses", Formats.euros(report.expenses)),
            figure("Mis de côté", Formats.euros(report.saved), note: report.savingsRate.map { "taux " + percent($0) } ?? "", tone: report.saved < -0.004 ? "bad" : "")
        ])], note: report.isPartial ? "Année en cours : \(report.months.count) mois à ce jour." : "")]
        if let start = report.worthStart, let end = report.worthEnd {
            sections.append(section("Patrimoine net", [row("Du premier au dernier relevé", value: Formats.euros(start) + " → " + Formats.euros(end))]))
        }
        let scale = max(report.months.map { max($0.income, $0.expenses) }.max() ?? 0, 0.01)
        if report.months.count > 1 { sections.append(section("Revenus et dépenses", [columns(report.months)])) }
        sections.append(section("Mois par mois", report.months.map {
            bar(Formats.monthLabel($0.month).capitalized, detail: "revenus " + Formats.euros($0.income) + " · dépenses " + Formats.euros($0.expenses),
                value: Formats.signedEuros($0.net), ratio: $0.expenses / scale, tone: $0.net < -0.004 ? "bad" : "")
        }))
        let top = max(report.categories.first?.amount ?? 0, 0.01)
        sections.append(section("Dépenses par catégorie", report.categories.map {
            bar($0.name, detail: report.expenses > 0.004 ? percent($0.amount / report.expenses) + " des dépenses" : "", value: Formats.euros($0.amount), ratio: $0.amount / top, hue: hue(for: $0.name))
        }))
        sections.append(section("Revenus par catégorie", report.incomes.map { row($0.name, value: Formats.euros($0.amount), tone: "good") }))
        sections.append(section("Les plus grosses dépenses", report.largest.map { core.operationRow($0) }))
        return screen("Bilan " + year, sections)
    }

    // MARK: Patrimoine

    func wealth() -> J {
        let worth = ledger.netWorth
        var sections: [J] = [section("", [figures([figure("Patrimoine net", Formats.euros(worth.total)), figure("Financier", Formats.euros(worth.financial))])])]
        var parts: [J] = [row("Comptes courants", value: Formats.euros(worth.cash)), row("Épargne", value: Formats.euros(worth.savings)),
                          row("Placements", value: Formats.euros(worth.investments))]
        if worth.assets > 0.004 { parts.append(row("Biens", value: Formats.euros(worth.assets))) }
        if worth.debts > 0.004 { parts.append(row("Capital restant dû", value: Formats.signedEuros(-worth.debts), tone: "bad")) }
        sections.append(section("Composition", parts))
        let reserve = ledger.reserve
        if reserve.averageExpenses > 0.004 {
            let months = reserve.coverage ?? 0
            let ratio = reserve.needed > 0.004 ? reserve.available / reserve.needed : 0
            sections.append(section("Réserve de sécurité", [
                bar("Couvre " + Formats.decimal(months) + " mois de dépenses", detail: Formats.euros(reserve.available) + " disponibles · objectif \(reserve.config.target) mois",
                    value: reserve.gap > 0.004 ? "manque " + Formats.euros(reserve.gap) : "atteinte", ratio: ratio, tone: ratio < 0.5 ? "warn" : "")
            ]))
        }
        var goals: [J] = ledger.goals.map { goal in
            let ratio = goal.target > 0.004 ? goal.saved / goal.target : 0
            return bar(goal.name, detail: Formats.euros(goal.saved) + " sur " + Formats.euros(goal.target), value: percent(min(1, ratio)), ratio: ratio, hue: 3,
                       action: readOnly ? nil : formAction("goal", ["id": s(goal.id)]))
        }
        if !readOnly { goals.append(button("Nouvel objectif", formAction("goal"))) }
        sections.append(section("Objectifs d'épargne", goals))
        let curve = ledger.wealthHistory.sorted { $0.savedOn < $1.savedOn }.suffix(52).map { n($0.net) }
        if curve.count > 2 { sections.append(section("Sur un an", [obj(["type": s("spark"), "values": .array(Array(curve))])])) }
        let history = ledger.wealthHistory.sorted { $0.savedOn > $1.savedOn }.prefix(12)
        sections.append(section("Relevés hebdomadaires", history.map { row("Semaine du " + Formats.day($0.week), value: Formats.euros($0.net)) },
                                note: readOnly ? "Le relevé est pris par le Mac, une fois par semaine." : ""))
        return screen("Patrimoine", sections)
    }

    // MARK: Prêts et biens

    func loans() -> J {
        var sections: [J] = []
        var debt = 0.0, monthly = 0.0
        for report in ledger.propertyReports {
            var rows: [J] = []
            if let value = report.property.value { rows.append(row("Valeur estimée", value: Formats.euros(value))) }
            for item in report.items {
                debt += item.state.remaining
                monthly += item.monthly
                let left = item.state.monthsLeft
                let years = left >= 12 ? "\(left / 12) an\(left >= 24 ? "s" : "")" + (left % 12 > 0 ? " \(left % 12) mois" : "") : "\(left) mois"
                rows.append(row(item.loan.name, detail: Formats.decimal(item.loan.rate) + " % · " + Formats.euros(item.monthly) + " par mois · encore " + years,
                                value: Formats.euros(item.state.remaining)))
            }
            if let value = report.property.value {
                let owed = report.items.reduce(0) { $0 + $1.state.remaining }
                rows.append(row("Valeur nette", detail: "valeur moins capital restant dû", value: Formats.euros(value - owed), tone: "good"))
            }
            sections.append(section(report.property.name, rows))
        }
        let top = section("", [figures([figure("Capital restant dû", Formats.euros(debt)), figure("Mensualités", Formats.euros(monthly), note: "assurance comprise")])])
        if sections.isEmpty { sections = [section("", [text("Aucun prêt. Les prêts et les biens se créent sur le Mac.")])] }
        return screen("Prêts et biens", [top] + sections + [section("", [text("Tableau d'amortissement, remboursements anticipés et partage entre co-emprunteurs se consultent sur le Mac.")])])
    }

    // MARK: Portefeuille

    func portfolio() -> J {
        let portfolios = ledger.portfolios
        var sections: [J] = []
        var total = 0.0, latent = 0.0
        for account in portfolios {
            total += account.value
            var rows: [J] = []
            for line in account.lines.sorted(by: { ($0.value ?? 0) > ($1.value ?? 0) }) where line.position.quantity > 0 {
                let gain = line.latent ?? 0
                latent += gain
                var detail = Formats.quantity(line.position.quantity) + " × " + (line.price.map { Formats.euros($0) } ?? "cours inconnu")
                if let date = line.priceDate { detail += " · " + Formats.day(date) }
                rows.append(row(line.holding.name, detail: detail + " · " + Formats.signedEuros(gain), value: line.value.map { Formats.euros($0) } ?? "—",
                                tone: gain < -0.004 ? "bad" : (gain > 0.004 ? "good" : "")))
            }
            if abs(account.cash) > 0.004 { rows.append(row("Liquidités", value: Formats.euros(account.cash), tone: "soft")) }
            sections.append(section(account.account.name + " · " + Formats.euros(account.value), rows))
        }
        let top = section("", [figures([figure("Valeur", Formats.euros(total)), figure("Plus-value latente", Formats.signedEuros(latent), tone: latent < -0.004 ? "bad" : "good")])])
        if sections.isEmpty { sections = [section("", [text("Aucun compte de placement suivi ligne à ligne.")])] }
        return screen("Portefeuille", [top] + sections + [section("", [row("Marché et signaux", detail: "Tendance, indicateurs et signaux de chaque titre", icon: "pulse", action: open("market")),
                                                                       text("Les cours sont ceux du dernier passage sur le Mac, ou ceux que vous saisissez.")])])
    }

    // MARK: Contrats

    func contracts() -> J {
        func status(_ contract: Contract, _ state: Contract.State) -> (String, String) {
            switch state.status {
            case .urgent: return (state.days <= 0 ? "dernier jour" : "plus que \(state.days) j", "bad")
            case .soon: return (contract.isWarranty ? "fin dans \(state.days) j" : "à décider dans \(state.days) j", "warn")
            case .fine: return (contract.isWarranty ? "sous garantie" : "rien à faire", "soft")
            case .done: return ("traité", "good")
            case .missed: return ("reconduit", "soft")
            case .ending: return ("prend fin", "soft")
            case .ended: return ("terminé", "soft")
            }
        }
        let list = ledger.contracts.map { ($0, $0.state(today: ledger.today)) }.sorted { $0.1.days < $1.1.days }
        func rows(_ wanted: (Contract.Status) -> Bool) -> [J] {
            list.filter { wanted($0.1.status) }.map { contract, state in
                let label = status(contract, state)
                var detail = "échéance le " + Formats.day(state.end)
                if let deadline = state.deadline, contract.notice > 0 { detail += " · résiliable jusqu'au " + Formats.day(deadline) }
                return row(contract.name, detail: detail, value: label.0, tone: label.1, badge: badge(symbol: contract.isWarranty ? "shield" : "doc", tone: label.1),
                           action: readOnly ? nil : formAction("contract", ["id": s(contract.id)]))
            }
        }
        var sections: [J] = [
            section("À décider", rows { $0 == .urgent || $0 == .soon }, note: readOnly ? "" : "Toucher un contrat pour le modifier ou le marquer comme traité."),
            section("En cours", rows { $0 == .fine || $0 == .done || $0 == .missed }),
            section("Terminés", rows { $0 == .ended || $0 == .ending })
        ]
        if list.isEmpty { sections = [section("", [text("Aucun contrat. Assurance, abonnement, garantie : PRISM vous rappelle la date limite pour résilier.")])] }
        return screen("Contrats", primary: readOnly ? nil : obj(["title": s("Nouveau contrat"), "action": formAction("contract")]), sections)
    }

    // MARK: Impôts

    func tax(_ p: [String: J]) -> J {
        let current = String(ledger.today.prefix(4))
        let year = p.opt("year") ?? current
        let report = ledger.taxReport(year: year)
        let number = Int(year) ?? 2026
        var sections: [J] = [section("", [figures([
            figure("Impôt estimé", Formats.euros(report.estimate.tax)), figure("Prélevé sur l'année", Formats.euros(report.withheldYear)),
            figure(report.balance >= 0 ? "À recevoir" : "À payer", Formats.euros(abs(report.balance)), tone: report.balance >= 0 ? "good" : "bad")
        ])], note: report.monthCount == 0 ? "Aucune fiche de paie pour cette année : l'estimation repose sur ce qui est déclaré." : "D'après \(report.monthCount) fiche\(report.monthCount > 1 ? "s" : "") de paie, projetées sur douze mois.")]
        sections.append(section("Calcul", [
            row("Revenu imposable", value: Formats.euros(report.estimate.taxableIncome)), row("Nombre de parts", value: Formats.decimal(report.estimate.parts)),
            row("Taux marginal", value: percent(report.estimate.marginalRate)), row("Taux moyen", value: percent(report.estimate.averageRate))
        ]))
        sections.append(section("Cases de la déclaration", report.cases.filter { $0.total > 0.004 }.map {
            row($0.definition.code + " · " + $0.definition.label, detail: $0.isCapped ? "plafonné" : "", value: Formats.euros($0.retained))
        }))
        sections.append(section("", [text("Estimation indicative. Fiches de paie, situation du foyer et cases se règlent sur le Mac.")]))
        return screen("Impôts", nav: stepNav("tax", title: "Revenus " + year, p, key: "year", previous: String(number - 1), next: String(number + 1),
                                           current: year == current ? nil : current), sections)
    }

    // MARK: Répartition du couple

    func sharing(_ p: [String: J]) -> J {
        let current = ledger.currentMonth
        let month = p.opt("month") ?? current
        let version = ledger.sharing(month: month)
        let result = SharingResult(version.data)
        let nav = stepNav("sharing", title: Formats.monthLabel(month).capitalized, p, key: "month", previous: Dates.addMonths(month, -1),
                          next: Dates.addMonths(month, 1), current: month == current ? nil : current)
        guard ledger.hasSharing else {
            return screen("Répartition du couple", nav: nav, [section("", [text("Aucune répartition enregistrée. Elle se règle sur le Mac : revenus de chacun, charges communes et clé de partage.")])])
        }
        let data = version.data
        var sections: [J] = [section("", [figures([
            figure(data.first.name.isEmpty ? "Vous" : data.first.name, Formats.euros(result.first), note: "part des charges"),
            figure(data.second.name.isEmpty ? "L'autre" : data.second.name, Formats.euros(result.second), note: "part des charges")
        ])], note: version.isOwn ? "" : (version.source.map { "Reprise de " + Formats.monthLabel($0) + "." } ?? ""))]
        let existing = database.jointPaymentFlows(month: month)
        let payment = database.jointPayment(month: month, data: data)
        var joint: [J] = [row("À verser au compte commun", detail: existing.isEmpty ? "pas encore saisi" : "opération créée le " + Formats.day(existing[0].date),
                              value: Formats.euros(payment.total), tone: existing.isEmpty ? "accent" : "good", icon: existing.isEmpty ? "people" : "check")]
        if !readOnly && payment.total > 0.004 {
            joint.append(button(existing.isEmpty ? "Créer l'opération" : "Mettre à jour l'opération", formAction("jointPayment", ["month": s(month)]), style: existing.isEmpty ? "accent" : "plain"))
        }
        sections.append(section("Versement", joint, note: "L'opération est une dépense ventilée : une sous-ligne par charge payée par le compte commun."))
        for block in result.blocks {
            sections.append(section(block.block.name, block.lines.map {
                row($0.line.label, detail: "votre part " + Formats.euros($0.first), value: Formats.euros($0.amount))
            }))
        }
        return screen("Répartition du couple", nav: nav, sections)
    }

    // MARK: Aides à domicile

    func homeHelp(_ p: [String: J]) -> J {
        let current = String(ledger.today.prefix(4))
        let year = p.opt("year") ?? current
        let number = Int(year) ?? 2026
        let summary = ledger.homeHelpSummary(year: year)
        var sections: [J] = [section("", [figures([
            figure("Payé", Formats.euros(summary.totalPaid)), figure("Aides reçues", Formats.euros(summary.totalAids), tone: "good"),
            figure("Crédit d'impôt", Formats.euros(summary.credit), tone: "good")
        ])])]
        sections.append(section("Par intervenant", summary.lines.map {
            row($0.person.name.isEmpty ? "Sans nom" : $0.person.name, detail: "payé " + Formats.euros($0.yearlyPaid) + " · aides " + Formats.euros($0.yearlyAids),
                value: Formats.euros($0.yearlyRemaining))
        }, note: "La colonne de droite est le reste à charge sur l'année, crédit d'impôt déduit."))
        if summary.lines.isEmpty { sections.append(section("", [text("Aucun intervenant pour cette année. Ils se déclarent sur le Mac.")])) }
        return screen("Aides à domicile", nav: stepNav("homeHelp", title: year, p, key: "year", previous: String(number - 1), next: String(number + 1),
                                                     current: year == current ? nil : current), sections)
    }

    // MARK: Formulaires et actions

    func form(_ name: String, _ p: [String: J]) -> J? {
        if name == "quote" { return quoteForm(p) }
        if name == "watch" {
            return formSheet("Suivre un titre", fields: [field("name", "Nom", type: "text"), field("ticker", "Code", type: "text", hint: "Par exemple AI.PA")],
                             submit: "watch.save", submitTitle: "Suivre", note: "Le code sert à retrouver le titre ; avec PRISM sur Mac, c'est celui qui sert à télécharger ses cours. Saisissez ensuite ses cours de clôture.")
        }
        if name == "contract" {
            let existing = ledger.contracts.first { $0.id == p.str("id") }
            var extra: [J] = []
            if let existing {
                let state = existing.state(today: ledger.today)
                if state.status == .soon || state.status == .urgent {
                    extra.append(button("Marquer comme traité", act("contract.done", ["id": s(existing.id), "end": s(state.end)])))
                }
                extra.append(button("Supprimer", act("contract.delete", ["id": s(existing.id)], confirm: "Le contrat est supprimé."), style: "danger"))
            }
            let kinds = Contract.kinds.map { ($0, $0) }
            return formSheet(existing == nil ? "Nouveau contrat" : "Modifier le contrat", fields: [
                field("name", "Nom", type: "text", value: s(existing?.name ?? "")),
                field("provider", "Fournisseur", type: "text", value: s(existing?.provider ?? "")),
                field("kindOf", "Nature", type: "select", value: s(existing?.kind ?? "Assurance"), options: kinds),
                field("end", "Prochaine échéance", type: "date", value: s(existing?.end ?? ledger.today)),
                field("notice", "Préavis, en mois", type: "number", value: s(String(existing?.notice ?? 2))),
                field("period", "Durée d'une période, en mois", type: "number", value: s(String(existing?.period ?? 12))),
                field("renews", "Reconduction tacite", type: "toggle", value: b(existing?.renews ?? true)),
                field("cost", "Montant", type: "text", value: s(existing.map { $0.amount > 0 ? Formats.editable($0.amount) : "" } ?? ""), hint: "Facultatif")
            ], submit: "contract.save", params: existing.map { ["id": s($0.id)] } ?? [:], extra: extra,
               note: "Pour une garantie, l'échéance est la fin de la garantie ; préavis et reconduction ne comptent pas.")
        }
        if name == "goal" {
            let existing = ledger.goals.first { $0.id == p.str("id") }
            let accounts = [("", "Aucun")] + ledger.savingsAccounts.map { ($0.id, $0.name) }
            return formSheet(existing == nil ? "Nouvel objectif" : "Modifier l'objectif", fields: [
                field("name", "Nom", type: "text", value: s(existing?.name ?? "")),
                field("target", "Montant visé", type: "text", value: s(existing.map { Formats.editable($0.target) } ?? "")),
                field("saved", "Déjà mis de côté", type: "text", value: s(existing.map { Formats.editable($0.saved) } ?? "")),
                field("account", "Compte d'épargne", type: "select", value: s(existing?.accountID ?? ""), options: accounts)
            ], submit: "goal.save", params: existing.map { ["id": s($0.id)] } ?? [:],
               extra: existing.map { [button("Supprimer", act("goal.delete", ["id": s($0.id)], confirm: "L'objectif est supprimé. L'argent mis de côté ne bouge pas."), style: "danger")] } ?? [],
               note: "Un virement vers un objectif se saisit sur le Mac ; ici, vous mettez à jour le montant mis de côté.")
        }
        guard name == "jointPayment" else { return nil }
        let month = p.opt("month") ?? ledger.currentMonth
        let payment = database.jointPayment(month: month, data: ledger.sharing(month: month).data)
        let day = month == ledger.currentMonth ? ledger.today : month + "-01"
        return formSheet("Versement au compte commun", fields: [
            field("account", "Depuis le compte", type: "select", value: s(ledger.cashAccounts.first?.id ?? ""), options: ledger.accounts.filter { !$0.isInvestment }.map { ($0.id, $0.name) }),
            field("date", "Date", type: "date", value: s(day))
        ], submit: "joint.create", params: ["month": s(month)], submitTitle: "Créer",
           note: Formats.euros(payment.total) + " en \(payment.parts.count) sous-ligne\(payment.parts.count > 1 ? "s" : "") : " + payment.parts.prefix(6).map { $0.label }.joined(separator: ", ") + ". Une opération déjà créée pour ce mois est remplacée.")
    }

    func run(_ name: String, _ p: [String: J], _ v: [String: J], today: String) throws -> J? {
        var data = database
        switch name {
        case "contract.done":
            guard var contract = data.contracts.first(where: { $0.id == p.str("id") }) else { return fail("Contrat introuvable.") }
            contract.doneFor = p.opt("end")
            data.saveContract(contract, now: today)
            return saved(data, message: "Contrat marqué comme traité", close: false)
        case "watch.save":
            guard !v.str("name").isEmpty else { return fail("Donnez un nom au titre.") }
            try data.watch(ticker: v.str("ticker"), name: v.str("name"))
            return saved(data, message: "Titre suivi")
        case "watch.remove":
            data.unwatch(p.str("ticker"))
            return saved(data, message: "Titre retiré")
        case "quote.save":
            guard let price = v.amount("price"), price > 0 else { return fail("Indiquez le cours.") }
            guard let date = v.opt("date"), Dates.parts(date) != nil, date <= today else { return fail("La date ne peut pas être dans le futur.") }
            data.setQuote(ticker: p.str("ticker"), date: date, price: price)
            return saved(data, message: "Cours enregistré")
        case "contract.save":
            let name = v.str("name")
            guard !name.isEmpty else { return fail("Donnez un nom au contrat.") }
            guard let end = v.opt("end"), Dates.parts(end) != nil else { return fail("Indiquez l'échéance.") }
            let existing = data.contracts.first { $0.id == p.str("id") }
            let contract = Contract(id: existing?.id ?? Identifiers.make("ct"), name: name, provider: v.opt("provider"), kind: v.opt("kindOf") ?? "Autre", end: end,
                                    notice: max(0, Int(v.str("notice")) ?? 0), period: max(1, Int(v.str("period")) ?? 12), renews: v.on("renews"),
                                    amount: v.amount("cost") ?? 0, recurrenceID: existing?.recurrenceID, doneFor: existing?.doneFor)
            data.saveContract(contract, now: today)
            return saved(data, message: existing == nil ? "Contrat créé" : "")
        case "contract.delete":
            data.deleteRow(sheet: "Contracts", id: p.str("id"))
            return saved(data, message: "Contrat supprimé")
        case "goal.save":
            let name = v.str("name")
            guard !name.isEmpty, let target = v.amount("target"), target > 0 else { return fail("Donnez un nom et un montant visé.") }
            data.saveGoal(id: p.opt("id") ?? Identifiers.make("go"), name: name, target: target, accountID: v.opt("account"), saved: v.amount("saved") ?? 0)
            return saved(data)
        case "goal.delete":
            data.deleteRow(sheet: "Goals", id: p.str("id"))
            return saved(data, message: "Objectif supprimé")
        case "joint.create":
            let month = p.opt("month") ?? ledger.currentMonth
            let payment = data.jointPayment(month: month, data: ledger.sharing(month: month).data)
            guard let account = v.opt("account") else { return fail("Choisissez un compte.") }
            _ = try data.createJointPayment(payment, accountID: account, date: v.opt("date") ?? today, now: today)
            return saved(data, message: "Versement créé")
        default:
            return nil
        }
    }
}
