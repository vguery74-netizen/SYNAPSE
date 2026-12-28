//
//  Ecrans.swift
//  Les écrans du cœur de l'app : Accueil, Opérations, Comptes, Budget,
//  Charges fixes, Plus, Réglages, Données, Aide. Chacun est décrit à partir
//  du modèle ; les montants arrivent déjà mis en forme.
//

import Foundation

struct Screens {
    var ledger: Ledger
    var database: Database
    var readOnly: Bool

    func make(_ name: String, _ p: [String: J]) -> J {
        switch name {
        case "home": return home(p)
        case "operations": return operations(p)
        case "accounts": return accounts()
        case "account": return account(p.str("id"))
        case "budget": return budget(p)
        case "recurring": return recurring()
        case "more": return more()
        case "settings": return settings()
        case "data": return data()
        case "help": return help(p)
        case "helpTopic": return helpTopic(p.str("id"))
        default: return Extra(ledger: ledger, database: database, readOnly: readOnly).make(name, p) ?? fail("Écran inconnu.")
        }
    }

    // MARK: Briques communes

    func period(_ p: [String: J]) -> Period { ledger.periods.period(containing: p.opt("ref") ?? ledger.today) }

    func periodNav(_ screen: String, _ period: Period, _ p: [String: J]) -> J {
        func target(_ start: String?) -> J {
            var params = p
            if let start { params["ref"] = s(start) } else { params.removeValue(forKey: "ref") }
            return obj(["kind": s("open"), "screen": s(screen), "params": .object(params), "replace": b(true)])
        }
        let isCurrent = period.contains(ledger.today)
        return obj(["title": s(period.label), "previous": target(ledger.periods.previous(of: period).start),
                    "next": target(ledger.periods.next(of: period).start), "today": isCurrent ? nil : target(nil),
                    "badge": ledger.isClosed(period) ? s("clôturée") : nil])
    }

    func operationRow(_ flow: Flow, showsAccount: Bool = true, showsDate: Bool = true) -> J {
        var parts: [String] = []
        if showsDate { parts.append(Formats.day(flow.date)) }
        if flow.isTransfer {
            parts.append(flow.isIncome ? "Virement reçu" : "Virement émis")
        } else if let category = flow.category {
            parts.append(flow.subcategory.map { category + " › " + $0 } ?? category)
        } else {
            parts.append("Sans catégorie")
        }
        if showsAccount, let name = ledger.accountName(flow.accountID) { parts.append(name) }
        let tone = flow.isTransfer ? "soft" : (flow.isIncome ? "good" : (flow.category == nil ? "warn" : ""))
        let mark: J
        if flow.isTransfer { mark = badge(symbol: "transfer", tone: "soft") }
        else if flow.isIncome { mark = badge(symbol: "in", tone: "good") }
        else if let category = flow.category { mark = badge(category) }
        else { mark = badge(symbol: "question", tone: "warn") }
        return row(flow.title, detail: parts.joined(separator: " · "), value: Formats.signedEuros(flow.signedAmount), tone: tone, badge: mark,
                   checked: flow.cleared, action: readOnly ? nil : form("operation", ["id": s(flow.id)]))
    }

    var newOperation: J { obj(["title": s("Nouvelle opération"), "action": form("operation")]) }

    // MARK: Accueil

    func home(_ p: [String: J]) -> J {
        let period = period(p)
        let isCurrent = period.contains(ledger.today)
        let summary = ledger.summary(of: period)
        var sections: [J] = []
        // En tête : les comptes, chacun sur sa carte ; la première est celle que l'on regarde.
        func card(_ account: Account, _ style: String) -> J {
            let flows = ledger.flows.filter { $0.accountID == account.id }
            let uncleared = flows.filter { !$0.cleared }.count
            let last = flows.filter { $0.cleared }.map { $0.date }.max()
            let left = last.map { "Pointé au " + Formats.day($0) } ?? (ledger.bank(of: account)?.name ?? account.type)
            let right = uncleared == 0 ? "tout est pointé" : (uncleared == 1 ? "1 à pointer" : "\(uncleared) à pointer")
            return obj(["name": s(account.name), "value": s(Formats.euros(ledger.worth(of: account))), "left": s(left),
                        "right": account.isInvestment ? nil : s(right), "style": s(style), "action": open("account", ["id": s(account.id)])])
        }
        var cards: [J] = ledger.cashAccounts.map { card($0, "cash") }
        cards.append(contentsOf: ledger.savingsAccounts.map { card($0, "savings") })
        cards.append(contentsOf: ledger.investmentAccounts.map { card($0, "invest") })
        sections.append(section("", [obj(["type": s("cards"), "cards": .array(cards)])]))
        sections.append(section("", [obj(["type": s("actions"), "actions": .array([
            obj(["title": s("Dépense"), "icon": s("out"), "action": form("operation", ["kind": s("expense")]), "strong": b(true)]),
            obj(["title": s("Revenu"), "icon": s("up"), "action": form("operation", ["kind": s("income")])]),
            obj(["title": s("Virement"), "icon": s("transfer"), "action": form("operation", ["kind": s("transfer")])])
        ])])]))

        // Le mois en une barre : où est passé l'argent, et ce qu'il reste du budget.
        let spending = summary.byCategory.filter { $0.amount > 0.004 }
        let spent = spending.reduce(0) { $0 + $1.amount }
        let report = ledger.budgetReport(of: period)
        let planned = report.envelopeTotal
        let scale = max(planned, spent, 0.01)
        var bands: [J] = spending.prefix(4).map {
            obj(["name": s($0.name), "ratio": n($0.amount / scale), "hue": n(Double(hue(for: $0.name))), "value": s(Formats.euros($0.amount))])
        }
        let rest = spending.dropFirst(4).reduce(0) { $0 + $1.amount }
        if rest > 0.004 { bands.append(obj(["name": s("Le reste"), "ratio": n(rest / scale), "hue": n(-1), "value": s(Formats.euros(rest))])) }
        let side: String
        if planned > 0.004 {
            let left = planned - report.spentInEnvelopes
            side = left >= 0 ? Formats.euros(left) + " restants" : Formats.euros(-left) + " de trop"
        } else {
            side = Formats.euros(spent) + " dépensés"
        }
        sections.append(section("", [obj([
            "type": s("month"), "title": s(planned > 0.004 ? "Budget de la période" : "Dépenses de la période"), "side": s(side), "bands": .array(bands),
            "empty": s("Aucune dépense sur cette période."), "action": open("budget", p.opt("ref").map { ["ref": s($0)] } ?? [:]),
            "figures": .array([figure("Revenus", Formats.euros(summary.income), tone: "good"), figure("Dépenses", Formats.euros(summary.expenses)),
                               figure("Solde", Formats.signedEuros(summary.net), tone: summary.net < -0.004 ? "bad" : "")])
        ])]))

        if isCurrent {
            var reminders: [J] = []
            let month = ledger.currentMonth
            let schedule = ledger.schedule(of: ledger.periods.current)
            let waiting = schedule.entries(.waiting)
            if !waiting.isEmpty {
                let names = waiting.prefix(3).map { $0.recurrence.label }.joined(separator: ", ")
                reminders.append(row(waiting.count == 1 ? "1 charge fixe en attente" : "\(waiting.count) charges fixes en attente",
                                     detail: names + (waiting.count > 3 ? "…" : ""), tone: "warn", icon: "clock", action: open("recurring")))
            }
            if let due = database.jointPaymentDue(month: month, data: ledger.sharing(month: month).data) {
                reminders.append(row("Versement au compte commun", detail: "Pas encore saisi pour " + Formats.monthLabel(month),
                                     value: Formats.euros(due), tone: "accent", icon: "people", action: open("sharing")))
            }
            if summary.uncategorizedCount > 0 {
                reminders.append(row(summary.uncategorizedCount == 1 ? "1 opération sans catégorie" : "\(summary.uncategorizedCount) opérations sans catégorie",
                                     tone: "warn", icon: "question", action: open("operations", ["filter": s("uncat")])))
            }
            sections.append(section("À faire", reminders))
            let forecast = ledger.forecast(until: period)
            sections.append(section("Fin de période", [
                row("Solde prévu", detail: "au " + Formats.day(period.end) + ", courants et épargne",
                    value: Formats.euros(forecast.projected), tone: forecast.projected < -0.004 ? "bad" : "")
            ]))
        }

        let recent = summary.flows.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id > $1.id }.prefix(6)
        var recentRows = recent.map { operationRow($0) }
        if summary.flows.count > 6 {
            recentRows.append(button("Toutes les opérations", open("operations", p.opt("ref").map { ["ref": s($0)] } ?? [:])))
        }
        if recentRows.isEmpty { recentRows = [text("Aucune opération sur cette période.")] }
        sections.append(section("Dernières opérations", recentRows))
        return screen("Mes comptes", nav: periodNav("home", period, p), sections)
    }

    // MARK: Opérations

    func operations(_ p: [String: J]) -> J {
        let period = period(p)
        let everything = p.on("all") || p.opt("account") != nil && p.on("all")
        var filter = OperationFilter()
        filter.accountID = p.opt("account")
        filter.query = p.str("query")
        let chosen = p.opt("filter") ?? "all"
        filter.onlyUncleared = chosen == "uncleared"
        filter.onlyUncategorized = chosen == "uncat"
        if chosen == "expense" { filter.kind = .expense }
        if chosen == "income" { filter.kind = .income }
        if chosen == "transfer" { filter.kind = .transfer }
        if !everything {
            filter.start = period.start
            filter.end = period.end
        }
        let shown = filter.apply(to: ledger.flows) { ledger.accountName($0) }
        let apart = ledger.separateAccountIDs
        let counted = filter.accountID != nil ? shown : shown.filter { !apart.contains($0.accountID) }
        var entered = 0.0, spent = 0.0
        for flow in counted where !flow.isTransfer { if flow.isIncome { entered += flow.amount } else { spent += flow.amount } }

        func chip(_ title: String, _ key: String, _ value: String?) -> J {
            var params = p
            if let value { params[key] = s(value) } else { params.removeValue(forKey: key) }
            let isOn = (p.opt(key) ?? (key == "filter" ? "all" : "")) == (value ?? (key == "filter" ? "all" : ""))
            return obj(["title": s(title), "on": b(isOn),
                        "action": obj(["kind": s("open"), "screen": s("operations"), "params": .object(params), "replace": b(true)])])
        }
        var chips: [J] = [chip("Toutes", "filter", nil), chip("Dépenses", "filter", "expense"), chip("Revenus", "filter", "income"),
                          chip("Virements", "filter", "transfer"), chip("À pointer", "filter", "uncleared"), chip("Sans catégorie", "filter", "uncat")]
        var scope = p
        if everything { scope.removeValue(forKey: "all") } else { scope["all"] = b(true) }
        chips.append(obj(["title": s("Tout l'historique"), "on": b(everything),
                          "action": obj(["kind": s("open"), "screen": s("operations"), "params": .object(scope), "replace": b(true)])]))

        var sections: [J] = [section("", [
            figures([figure(shown.count == 1 ? "1 opération" : "\(shown.count) opérations", Formats.signedEuros(entered - spent)),
                     figure("Entrées", Formats.euros(entered), tone: "good"), figure("Sorties", Formats.euros(spent))]),
            obj(["type": s("chips"), "chips": .array(chips)])
        ])]
        if let account = filter.accountID, let name = ledger.accountName(account) {
            var cleared = p
            cleared.removeValue(forKey: "account")
            sections.append(section("", [row("Compte : " + name, detail: "Toucher pour voir tous les comptes", icon: "filter",
                                             action: obj(["kind": s("open"), "screen": s("operations"), "params": .object(cleared), "replace": b(true)]))]))
        }
        let limit = 250
        let groups = Ledger.groupByDay(Array(shown.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id > $1.id }.prefix(limit)))
        for group in groups {
            sections.append(section(Formats.day(group.date), group.flows.map { operationRow($0, showsAccount: filter.accountID == nil, showsDate: false) }))
        }
        if shown.isEmpty { sections.append(section("", [text("Aucune opération ne correspond.")])) }
        if shown.count > limit { sections.append(section("", [text("Les \(limit) plus récentes sont affichées. Affinez avec la recherche ou un filtre.")])) }
        return screen("Opérations", nav: everything ? nil : periodNav("operations", period, p), primary: newOperation, search: p.str("query"), sections)
    }

    // MARK: Comptes

    func accounts() -> J {
        func rows(_ list: [Account]) -> [J] {
            list.map { account in
                let bank = ledger.bank(of: account)?.name ?? ""
                return row(account.name, detail: bank, value: Formats.euros(ledger.worth(of: account)), action: open("account", ["id": s(account.id)]))
            }
        }
        let worth = ledger.netWorth
        var sections: [J] = [section("", [figures([
            figure("Disponible", Formats.euros(worth.cash)), figure("Épargne", Formats.euros(worth.savings)),
            figure("Placements", Formats.euros(worth.investments))
        ])])]
        sections.append(section("Comptes courants", rows(ledger.cashAccounts)))
        sections.append(section("Épargne", rows(ledger.savingsAccounts)))
        sections.append(section("Placements", rows(ledger.investmentAccounts)))
        sections.append(section("Suivis à part", rows(ledger.separateAccounts), note: "Comptes d'un enfant ou d'un proche : ils ne comptent dans aucun total du foyer."))
        return screen("Comptes", primary: readOnly ? nil : obj(["title": s("Nouveau compte"), "action": form("account")]), sections)
    }

    func account(_ id: String) -> J {
        guard let account = ledger.account(id: id) else { return fail("Compte introuvable.") }
        let flows = ledger.flows.filter { $0.accountID == id }.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id > $1.id }
        let uncleared = flows.filter { !$0.cleared }.count
        var top: [J] = [figures([figure("Aujourd'hui", Formats.euros(ledger.worth(of: account))),
                                 figure("À pointer", String(uncleared), tone: uncleared > 0 ? "warn" : "")])]
        if account.isInvestment && ledger.isValuedByPortfolio(account) {
            top.append(text("Valeur calculée d'après le portefeuille : titres au dernier cours connu, liquidités comprises."))
        }
        var sections: [J] = [section("", top)]
        let note = database.note(Database.noteKey("account", id))
        sections.append(section("Note", [row(note.isEmpty ? "Aucune note" : note, tone: note.isEmpty ? "soft" : "", icon: "note",
                                             action: readOnly ? nil : form("note", ["key": s(Database.noteKey("account", id))]))]))
        var recent = flows.prefix(12).map { operationRow($0, showsAccount: false) }
        if flows.count > 12 { recent.append(button("Toutes ses opérations", open("operations", ["account": s(id), "all": b(true)]))) }
        if recent.isEmpty { recent = [text("Aucune opération.")] }
        sections.append(section("Dernières opérations", recent))
        if !readOnly { sections.append(section("", [button("Modifier le compte", form("account", ["id": s(id)]))])) }
        let bank = ledger.bank(of: account)?.name ?? ""
        return screen(account.name, subtitle: [bank, account.type].filter { !$0.isEmpty }.joined(separator: " · "),
                      primary: obj(["title": s("Nouvelle opération"), "action": form("operation", ["account": s(id)])]), sections)
    }

    // MARK: Budget

    func budget(_ p: [String: J]) -> J {
        let period = period(p)
        let report = ledger.budgetReport(of: period)
        let locked = database.budgetIsLocked(period.key)
        var sections: [J] = []
        let left = report.envelopeTotal - report.spentInEnvelopes
        sections.append(section("", [figures([
            figure("Prévu", Formats.euros(report.envelopeTotal)), figure("Dépensé", Formats.euros(report.spentInEnvelopes)),
            figure("Reste", Formats.euros(left), tone: left < -0.004 ? "bad" : "good")
        ])]))
        let canEdit = !readOnly && !locked
        var rows: [J] = report.rows.map { entry in
            let name = entry.line.subcategory.map { entry.line.category + " › " + $0 } ?? entry.line.category
            let over = entry.spent > entry.envelope + 0.004
            let detail = entry.isActive
                ? Formats.euros(entry.spent) + " sur " + Formats.euros(entry.envelope) + (entry.line.isWeekly ? " · par semaine" : "")
                : "inactive ce mois-ci"
            return bar(name, detail: detail, value: entry.isActive ? Formats.euros(entry.remaining) : "", ratio: entry.ratio,
                       tone: over ? "bad" : (entry.ratio > 0.85 ? "warn" : ""), hue: hue(for: entry.line.category), action: canEdit ? form("envelope", ["id": s(entry.line.id), "ref": s(period.start)]) : nil)
        }
        if rows.isEmpty { rows = [text("Aucune enveloppe. Une enveloppe fixe ce que vous comptez dépenser dans une catégorie ; elle vaut pour cette période et les suivantes.")] }
        sections.append(section("Enveloppes", rows))
        var outside = report.outside.map { row($0.name, value: Formats.euros($0.amount), badge: badge($0.name)) }
        if report.uncategorized > 0.004 { outside.append(row("Sans catégorie", value: Formats.euros(report.uncategorized), tone: "warn")) }
        sections.append(section("Hors enveloppe", outside))
        let fixed = report.fixed.map { entry in
            row(entry.recurrence.label, detail: entry.paid.isEmpty ? "pas encore passée" : "passée", value: Formats.euros(entry.planned), tone: entry.paid.isEmpty ? "soft" : "")
        }
        sections.append(section("Charges fixes de la période", fixed))
        if locked { sections.append(section("", [text("Période clôturée : son budget ne se modifie plus tant qu'elle n'est pas rouverte.")])) }
        return screen("Budget", nav: periodNav("budget", period, p),
                      primary: canEdit ? obj(["title": s("Nouvelle enveloppe"), "action": form("envelope", ["ref": s(period.start)])]) : nil, sections)
    }

    // MARK: Charges fixes

    func recurring() -> J {
        let month = ledger.currentMonth
        let schedule = ledger.schedule(of: ledger.periods.current)
        let active = ledger.recurrences.filter { $0.isActive }
        let monthly = active.filter { $0.kind == .expense }.reduce(0) { $0 + $1.monthlyAmount }
        func dueRow(_ entry: FixedSchedule.Entry) -> J {
            let tone = entry.status == .waiting ? "warn" : ""
            let mark = badge(symbol: entry.status == .paid ? "check" : "clock", tone: entry.status == .paid ? "good" : (entry.status == .waiting ? "warn" : "soft"))
            let action: J? = entry.status == .paid ? nil : form("operation", ["recurrence": s(entry.recurrence.id), "date": s(min(entry.date, ledger.today))])
            return row(entry.recurrence.label.isEmpty ? "Sans libellé" : entry.recurrence.label, detail: Formats.day(entry.date),
                       value: Formats.signedEuros(entry.signed), tone: tone, badge: mark, action: action)
        }
        var sections: [J] = [section("", [figures([
            figure("Dépenses fixes par mois", Formats.euros(monthly)),
            figure("Passées", "\(schedule.entries(.paid).count) sur \(schedule.entries.count)"),
            figure("En attente", String(schedule.entries(.waiting).count), tone: schedule.entries(.waiting).isEmpty ? "" : "warn")
        ])])]
        var waiting = schedule.entries(.waiting).map { dueRow($0) }
        if !waiting.isEmpty && !readOnly {
            let count = waiting.count
            waiting.append(button(count == 1 ? "Saisir cette opération" : "Saisir les \(count) opérations", act("rec.book", [:],
                confirm: "Chaque opération est créée à la date de son échéance, au montant de la charge fixe."), style: "accent"))
        }
        sections.append(section("En attente", waiting, note: waiting.isEmpty ? "" : "Échéance passée sans opération reconnue. Toucher une ligne pour saisir la sienne."))
        sections.append(section("À venir sur cette période", schedule.entries(.upcoming).map { dueRow($0) }))
        sections.append(section("Passées sur cette période", schedule.entries(.paid).map { dueRow($0) }))
        func all(_ kind: Recurrence.Kind) -> [J] {
            ledger.recurrences.filter { $0.kind == kind && $0.isActive }.sorted { $0.monthlyAmount > $1.monthlyAmount }.map { recurrence in
                row(recurrence.label.isEmpty ? "Sans libellé" : recurrence.label, detail: recurrence.frequencyLabel + " · le \(recurrence.day)",
                    value: Formats.euros(recurrence.amount), action: readOnly ? nil : form("recurrence", ["id": s(recurrence.id)]))
            }
        }
        sections.append(section("Dépenses", all(.expense)))
        sections.append(section("Épargne programmée", all(.transfer)))
        sections.append(section("Revenus", all(.income)))
        let inactive = ledger.recurrences.filter { !$0.isActive }.map {
            row($0.label, detail: "inactive", value: Formats.euros($0.amount), tone: "soft", action: readOnly ? nil : form("recurrence", ["id": s($0.id)]))
        }
        sections.append(section("Inactives", inactive))
        if ledger.recurrences.isEmpty { sections.append(section("", [text("Loyer, abonnements, salaire, épargne programmée : ajoutez ici ce qui revient chaque mois.")])) }
        return screen("Charges fixes", subtitle: Formats.monthLabel(month).capitalized,
                      primary: readOnly ? nil : obj(["title": s("Nouvelle charge fixe"), "action": form("recurrence")]), sections)
    }

    // MARK: Plus, Réglages, Données, Aide

    func more() -> J {
        var first: [J] = [row("Comptes", icon: "wallet", action: open("accounts")), row("Charges fixes", icon: "repeat", action: open("recurring"))]
        first.append(contentsOf: Extra.entries.map { row($0.title, icon: $0.icon, action: open($0.screen)) })
        return screen("Plus", [
            section("Rubriques", first),
            section("Application", [row("Réglages", icon: "gear", action: open("settings")), row("Données", icon: "data", action: open("data")),
                                    row("Aide", icon: "help", action: open("help"))])
        ])
    }

    func settings() -> J {
        let config = ledger.periods.config
        func mode(_ title: String, _ detail: String, _ value: PeriodConfig.Mode) -> J {
            row(title, detail: detail, icon: config.mode == value ? "check" : "dot",
                action: readOnly ? nil : act("period.set", ["mode": s(value.rawValue)]))
        }
        var periods: [J] = [mode("Mois civil", "du 1er au dernier jour", .calendar), mode("Jour fixe", "le même jour chaque mois", .fixed),
                            mode("Salaire calendaire", "chaque paie ouvre le mois qu'elle finance", .payMonth)]
        if config.mode == .salary {
            periods.append(text("Votre découpage actuel, « arrivée du salaire », n'est plus proposé. Choisir « Salaire calendaire » le convertit : chaque salaire reçoit son mois, et les périodes clôturées gardent leurs bornes."))
        }
        if config.mode == .payMonth {
            let pending = database.payMonthChoices.filter { !$0.isConfirmed }
            for choice in database.payMonthChoices.suffix(6).reversed() {
                periods.append(row(choice.label, detail: Formats.day(choice.date) + " · finance " + Formats.monthLabel(choice.month) + (choice.isConfirmed ? "" : " (proposé)"),
                                   value: Formats.euros(choice.amount), tone: choice.isConfirmed ? "" : "warn"))
            }
            if !pending.isEmpty && !readOnly {
                periods.append(button("Confirmer les \(pending.count) mois proposés", act("paymonth.confirm")))
            }
        }
        if config.mode == .fixed && !readOnly { periods.append(button("Commence le \(config.anchorDay) : changer", form("periodDay"))) }
        periods.append(text("Période en cours : " + ledger.periods.current.label + "."))
        func categories(_ isIncome: Bool) -> [J] {
            var rows = database.categoryNames(isIncome: isIncome).map { name -> J in
                let subs = database.subcategories(of: name, isIncome: isIncome)
                return row(name, detail: subs.joined(separator: ", "))
            }
            if !readOnly { rows.append(button("Ajouter une catégorie", form("category", ["income": b(isIncome)]))) }
            return rows
        }
        var rules: [J] = ledger.rules.map { rule in
            row("« " + rule.match + " »", detail: rule.subcategory.map { rule.category + " › " + $0 } ?? rule.category, badge: badge(rule.category),
                action: readOnly ? nil : act("rule.delete", ["id": s(rule.id)], confirm: "Supprimer la règle « " + rule.match + " » ?"))
        }
        if !readOnly { rules.append(button("Ajouter une règle", form("rule"))) }
        func closing(_ period: Period, _ title: String) -> J {
            let isClosed = ledger.isClosed(period)
            let check = ClosingCheck(period: period, flows: ledger.periodFlows, recurrences: ledger.recurrences, matching: ledger.matching, today: ledger.today, plan: ledger.plan)
            let open = check.items.filter { !$0.isDone }.map { $0.id == "end" ? "la période n'est pas terminée" : "\($0.count) · " + $0.title.lowercased() }
            let warning = open.isEmpty ? "Tout est en ordre : la période sera verrouillée." : "Points encore ouverts : " + open.joined(separator: " ; ") + ". Vous pouvez clôturer quand même."
            return row(title, detail: period.label, value: isClosed ? "clôturée" : "ouverte", tone: isClosed ? "good" : "soft",
                       action: readOnly ? nil : act("period.close", ["start": s(period.start), "closed": b(!isClosed)],
                                                    confirm: isClosed ? "Rouvrir cette période ? Ses opérations et son budget redeviennent modifiables." : warning))
        }
        let current = ledger.periods.current
        return screen("Réglages", [
            section("Mode", [obj(["type": s("app"), "what": s("mode")])]),
            section("Affichage", [obj(["type": s("app"), "what": s("hide")])]),
            section("Découpage des périodes", periods, note: readOnly ? "Dans ce mode, le découpage se règle sur le Mac." : ""),
            section("Clôture", [closing(current, "Période en cours"), closing(ledger.periods.previous(of: current), "Période précédente")],
                    note: "Une période clôturée est verrouillée : ses opérations et son budget ne se modifient plus tant qu'elle n'est pas rouverte."),
            section("Règles de catégorisation", rules, note: "Une opération dont le libellé contient le texte d'une règle reçoit sa catégorie. Sans règle, PRISM reprend la catégorie de vos opérations semblables."),
            section("Catégories de dépense", categories(false)),
            section("Catégories de revenu", categories(true))
        ])
    }

    func data() -> J {
        let trash = database.trash
        var trashRows: [J] = trash.prefix(30).compactMap { entry in
            guard let flow = entry.main else { return nil }
            return row(flow.title, detail: "supprimée le " + Formats.day(entry.deletedOn), value: Formats.signedEuros(flow.signedAmount), icon: "trash",
                       action: readOnly ? nil : act("trash.restore", ["id": s(entry.id)], confirm: "Remettre cette opération à sa place ?"))
        }
        if !trash.isEmpty && !readOnly {
            trashRows.append(button("Vider la corbeille", act("trash.empty", [:], confirm: "Les opérations de la corbeille seront définitivement perdues."), style: "danger"))
        }
        return screen("Données", [
            section("Ce que contient l'app", [figures([figure("Comptes", String(database.accounts.count)), figure("Opérations", String(database.flows.count)),
                                                      figure("Charges fixes", String(ledger.recurrences.count))])],
                    note: "Tout est gardé sur ce téléphone. Rien n'est envoyé en ligne."),
            section("Copie de secours", [obj(["type": s("app"), "what": s("backup")])]),
            section("Corbeille", trashRows, note: "Une opération supprimée y reste trente jours. Toucher pour la remettre."),
            section("Zone sensible", [obj(["type": s("app"), "what": s("reset")])])
        ])
    }

    func help(_ p: [String: J]) -> J {
        let query = p.str("query")
        let topics = query.isEmpty ? HelpLibrary.popular : HelpLibrary.search(query, limit: 12)
        var rows = topics.map { row($0.question, icon: "help", action: open("helpTopic", ["id": s($0.id)])) }
        if rows.isEmpty { rows = [text("Aucune réponse pour « " + query + " ». Essayez un autre mot.")] }
        return screen("Aide", search: query, [
            section(query.isEmpty ? "Visite guidée" : "", query.isEmpty ? [obj(["type": s("app"), "what": s("tour")])] : []),
            section(query.isEmpty ? "Questions fréquentes" : "Réponses", rows,
                    note: "Ces réponses décrivent PRISM sur Mac ; l'essentiel vaut aussi ici, mais certains boutons n'existent que sur le Mac.")
        ])
    }

    func helpTopic(_ id: String) -> J {
        guard let topic = HelpLibrary.topics.first(where: { $0.id == id }) else { return fail("Réponse introuvable.") }
        return screen("Aide", [section(topic.question, [text(topic.answer, style: "body")])])
    }
}
