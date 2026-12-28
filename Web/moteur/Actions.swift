//
//  Actions.swift
//  Les formulaires et ce qu'ils déclenchent. Chaque action passe par les
//  mêmes fonctions du modèle que l'app Mac : mêmes contrôles, mêmes refus.
//

import Foundation

struct Forms {
    var ledger: Ledger
    var database: Database
    var readOnly: Bool

    private var accountOptions: [(String, String)] { ledger.accounts.filter { !$0.isInvestment }.map { ($0.id, $0.name) } }
    private var allAccountOptions: [(String, String)] { ledger.accounts.map { ($0.id, $0.name) } }

    /// Catégories et sous-catégories dans une seule liste ; la valeur sépare les deux par une tabulation.
    private func categoryOptions(isIncome: Bool, none: String = "Sans catégorie") -> [(String, String)] {
        var list: [(String, String)] = [("", none)]
        for name in database.categoryNames(isIncome: isIncome) {
            list.append((name, name))
            for sub in database.subcategories(of: name, isIncome: isIncome) { list.append((name + "\t" + sub, name + " › " + sub)) }
        }
        return list
    }

    private func categoryValue(_ category: String?, _ sub: String?) -> J {
        guard let category else { return s("") }
        return s(sub.map { category + "\t" + $0 } ?? category)
    }

    func make(_ name: String, _ p: [String: J]) -> J {
        switch name {
        case "operation": return operation(p)
        case "account": return account(p)
        case "envelope": return envelope(p)
        case "recurrence": return recurrence(p)
        case "category": return category(p)
        case "periodDay": return periodDay()
        case "rule":
            return formSheet("Nouvelle règle", fields: [
                field("match", "Le libellé contient", type: "text"),
                field("category", "Catégorie", type: "select", value: s(""), options: Array(categoryOptions(isIncome: false).dropFirst()) + Array(categoryOptions(isIncome: true).dropFirst()))
            ], submit: "rule.save")
        case "note": return note(p)
        default: return Extra(ledger: ledger, database: database, readOnly: readOnly).form(name, p) ?? fail("Formulaire inconnu.")
        }
    }

    func operation(_ p: [String: J]) -> J {
        let fallback = p.opt("account") ?? ledger.cashAccounts.first?.id ?? ledger.accounts.first?.id ?? ""
        var draft = OperationDraft(kind: OperationKind(rawValue: p.str("kind")) ?? .expense, date: p.opt("date") ?? ledger.today, accountID: fallback)
        var title = "Nouvelle opération"
        var params: [String: J] = [:]
        var extra: [J] = []
        if let id = p.opt("id"), let flow = database.flow(id: id) {
            draft = OperationDraft(flow: flow, in: database)
            if p.on("duplicate") {
                draft = draft.duplicated(on: ledger.today)
                title = "Dupliquer l'opération"
            } else {
                title = draft.kind == .transfer ? "Modifier le virement" : "Modifier l'opération"
                params["id"] = s(id)
                extra = [button(flow.cleared ? "Dépointer" : "Pointer", act("op.toggle", ["id": s(id)])),
                         button("Dupliquer", form("operation", ["id": s(id), "duplicate": b(true)])),
                         button("Supprimer", act("op.delete", ["id": s(id)], confirm: "L'opération part à la corbeille, où elle reste trente jours."), style: "danger")]
            }
        } else if let id = p.opt("recurrence"), let recurrence = ledger.recurrences.first(where: { $0.id == id }) {
            draft.kind = recurrence.kind == .transfer ? .transfer : (recurrence.kind == .income ? .income : .expense)
            draft.amount = recurrence.amount
            draft.label = recurrence.label
            draft.accountID = recurrence.accountID ?? fallback
            draft.destinationID = recurrence.destinationID
            draft.category = recurrence.category
            draft.subcategory = recurrence.subcategory
            params["recurrence"] = s(id)
            title = "Saisir « " + recurrence.label + " »"
        }
        let isEditing = params["id"] != nil
        var fields: [J] = []
        if isEditing {
            // La nature d'une opération existante ne change pas : on la supprime et on la ressaisit.
            fields.append(field("kind", "Nature", type: "hidden", value: s(draft.kind.rawValue)))
        } else {
            fields.append(field("kind", "Nature", type: "segment", value: s(draft.kind.rawValue),
                                options: [("expense", "Dépense"), ("income", "Revenu"), ("transfer", "Virement")]))
        }
        fields.append(field("amount", "Montant", type: "amount", value: s(draft.amount > 0 ? Formats.editable(draft.amount) : ""), hint: "Un calcul est accepté : 12,50+3"))
        fields.append(field("label", "Libellé", type: "text", value: s(draft.label)))
        fields.append(field("date", "Date", type: "date", value: s(draft.date)))
        fields.append(field("account", "Compte", type: "select", value: s(draft.accountID), options: allAccountOptions))
        fields.append(field("destination", "Vers le compte", type: "select", value: s(draft.destinationID ?? ""),
                            options: [("", "Choisir…")] + allAccountOptions, when: "kind=transfer"))
        fields.append(field("categoryOut", "Catégorie", type: "select", value: draft.kind == .income ? s("") : categoryValue(draft.category, draft.subcategory),
                            options: categoryOptions(isIncome: false), when: "kind=expense"))
        fields.append(field("categoryIn", "Catégorie", type: "select", value: draft.kind == .income ? categoryValue(draft.category, draft.subcategory) : s(""),
                            options: categoryOptions(isIncome: true), when: "kind=income"))
        fields.append(field("categoryMove", "Compte dans le budget comme", type: "select",
                            value: draft.kind == .transfer ? categoryValue(draft.category, draft.subcategory) : s(""),
                            options: categoryOptions(isIncome: false, none: "Rien : simple virement"), when: "kind=transfer"))
        fields.append(field("note", "Note", type: "text", value: s(draft.note)))
        if !readOnly { fields.append(field("cleared", "Pointée", type: "toggle", value: b(draft.cleared))) }
        let note = readOnly ? "L'opération part vers le Mac par le raccourci ; elle y sera validée." : ""
        return formSheet(title, fields: fields, submit: "op.save", params: params, submitTitle: readOnly ? "Envoyer au Mac" : "Enregistrer",
                         extra: readOnly ? [] : extra, note: note)
    }

    func account(_ p: [String: J]) -> J {
        let existing = p.opt("id").flatMap { ledger.account(id: $0) }
        var fields: [J] = [field("name", "Nom", type: "text", value: s(existing?.name ?? ""))]
        if existing == nil || existing?.isInvestment == false {
            fields.append(field("type", "Nature", type: "segment", value: s(existing?.type == "Épargne" ? "Épargne" : "Courant"),
                                options: [("Courant", "Courant"), ("Épargne", "Épargne")]))
        }
        fields.append(field("start", existing?.isInvestment == true ? "Montant investi" : "Solde de départ", type: "amount",
                            value: s(existing.map { Formats.editable($0.start) } ?? ""), hint: "Le solde avant la première opération saisie"))
        return formSheet(existing == nil ? "Nouveau compte" : "Modifier le compte", fields: fields, submit: "account.save",
                         params: existing.map { ["id": s($0.id)] } ?? [:])
    }

    func envelope(_ p: [String: J]) -> J {
        let ref = p.opt("ref") ?? ledger.today
        let key = ledger.periods.period(containing: ref).key
        let line = ledger.budgetConfig(key).lines.first { $0.id == p.str("id") }
        var params: [String: J] = ["ref": s(ref)]
        var extra: [J] = []
        if let line {
            params["id"] = s(line.id)
            extra = [button("Supprimer l'enveloppe", act("budget.delete", ["id": s(line.id), "ref": s(ref)], confirm: "L'enveloppe est retirée de cette période et des suivantes."), style: "danger")]
        }
        return formSheet(line == nil ? "Nouvelle enveloppe" : "Modifier l'enveloppe", fields: [
            field("category", "Catégorie", type: "select", value: categoryValue(line?.category, line?.subcategory),
                  options: Array(categoryOptions(isIncome: false).dropFirst())),
            field("amount", "Montant", type: "amount", value: s(line.map { Formats.editable($0.amount) } ?? "")),
            field("cadence", "Rythme", type: "segment", value: s(line?.isWeekly == true ? "week" : "month"), options: [("month", "Par période"), ("week", "Par semaine")])
        ], submit: "budget.save", params: params, extra: extra, note: "Une enveloppe vaut pour cette période et pour toutes les suivantes, jusqu'à ce que vous la changiez.")
    }

    func recurrence(_ p: [String: J]) -> J {
        let existing = ledger.recurrences.first { $0.id == p.str("id") }
        var extra: [J] = []
        if let existing {
            extra = [button("Supprimer", act("rec.delete", ["id": s(existing.id)], confirm: "La charge fixe est supprimée. Ses opérations déjà saisies restent."), style: "danger")]
        }
        let kind = existing?.kind ?? .expense
        return formSheet(existing == nil ? "Nouvelle charge fixe" : "Modifier la charge fixe", fields: [
            field("kind", "Nature", type: "segment", value: s(kind.rawValue), options: [("out", "Dépense"), ("in", "Revenu"), ("tr", "Épargne")]),
            field("label", "Libellé", type: "text", value: s(existing?.label ?? "")),
            field("amount", "Montant", type: "amount", value: s(existing.map { Formats.editable($0.amount) } ?? "")),
            field("account", "Compte", type: "select", value: s(existing?.accountID ?? ledger.cashAccounts.first?.id ?? ""), options: allAccountOptions),
            field("destination", "Vers le compte", type: "select", value: s(existing?.destinationID ?? ""), options: [("", "Choisir…")] + allAccountOptions, when: "kind=tr"),
            field("categoryOut", "Catégorie", type: "select", value: kind == .income ? s("") : categoryValue(existing?.category, existing?.subcategory),
                  options: categoryOptions(isIncome: false), when: "kind!=in"),
            field("categoryIn", "Catégorie", type: "select", value: kind == .income ? categoryValue(existing?.category, existing?.subcategory) : s(""),
                  options: categoryOptions(isIncome: true), when: "kind=in"),
            field("frequency", "Rythme", type: "segment", value: s(existing?.frequency ?? "monthly"),
                  options: [("monthly", "Mensuel"), ("quarterly", "Trimestriel"), ("yearly", "Annuel")]),
            field("day", "Jour du mois", type: "number", value: s(String(existing?.day ?? 1))),
            field("active", "Active", type: "toggle", value: b(existing?.isActive ?? true))
        ], submit: "rec.save", params: existing.map { ["id": s($0.id)] } ?? [:], extra: extra)
    }

    func category(_ p: [String: J]) -> J {
        let isIncome = p.on("income")
        return formSheet(isIncome ? "Nouvelle catégorie de revenu" : "Nouvelle catégorie de dépense", fields: [
            field("name", "Nom", type: "text"),
            field("parent", "Sous-catégorie de", type: "select", value: s(""),
                  options: [("", "Aucune : catégorie principale")] + database.categoryNames(isIncome: isIncome).map { ($0, $0) })
        ], submit: "category.add", params: ["income": b(isIncome)])
    }

    func periodDay() -> J {
        formSheet("Jour de début", fields: [field("day", "Chaque période commence le", type: "number", value: s(String(ledger.periods.config.anchorDay)))],
                  submit: "period.day")
    }

    func note(_ p: [String: J]) -> J {
        let key = p.str("key")
        return formSheet("Note", fields: [field("text", "Note", type: "area", value: s(database.note(key)))], submit: "note.save", params: ["key": s(key)],
                         note: "Laissez vide pour retirer la note.")
    }
}

struct Actions {
    var ledger: Ledger
    var database: Database
    var readOnly: Bool
    var today: String

    private var now: String { today + "T00:00:00Z" }

    private func split(_ value: String) -> (String?, String?) {
        guard !value.isEmpty else { return (nil, nil) }
        let parts = value.split(separator: "\t", maxSplits: 1).map { String($0) }
        return (parts.first, parts.count > 1 ? parts[1] : nil)
    }

    func run(_ name: String, _ p: [String: J], _ v: [String: J]) -> J {
        if readOnly && name != "op.save" { return fail("Dans ce mode, les modifications se font sur le Mac.") }
        var data = database
        do {
            switch name {
            case "op.save": return try saveOperation(&data, p, v)
            case "op.delete":
                guard let flow = data.flow(id: p.str("id")) else { return fail("Opération introuvable.") }
                try data.requireUnlocked([flow.date], today: today)
                try data.requireCountedUnlocked(flow, today: today)
                data.delete(flow, today: today)
                return saved(data, message: "Opération mise à la corbeille")
            case "op.toggle":
                guard let flow = data.flow(id: p.str("id")) else { return fail("Opération introuvable.") }
                try data.requireUnlocked([flow.date], today: today)
                data.toggleCleared(flowID: flow.id)
                return saved(data)
            case "account.save": return try saveAccount(&data, p, v)
            case "budget.save", "budget.delete": return try saveEnvelope(&data, p, v, deletes: name == "budget.delete")
            case "rec.save": return saveRecurrence(&data, p, v)
            case "rec.delete":
                data.deleteRow(sheet: "Recurrences", id: p.str("id"))
                return saved(data, message: "Charge fixe supprimée")
            case "rec.book":
                let schedule = ledger.schedule(of: ledger.periods.current)
                let count = try data.book(schedule.entries(.waiting), today: today, now: now)
                return saved(data, message: count == 1 ? "1 opération créée" : "\(count) opérations créées", close: false)
            case "category.add":
                let name = v.str("name")
                guard !name.isEmpty else { return fail("Donnez un nom à la catégorie.") }
                if let parent = v.opt("parent") { data.addCategory(name: parent, sub: name, isIncome: p.on("income")) }
                else { data.addCategory(name: name, sub: nil, isIncome: p.on("income")) }
                return saved(data)
            case "period.set":
                var config = ledger.periods.config
                let chosen = PeriodConfig.Mode(rawValue: p.str("mode")) ?? .calendar
                if chosen == .payMonth && config.mode == .salary {
                    // De l'ancien découpage au salaire calendaire : les périodes passées gardent leurs bornes.
                    data.adoptPayMonths(today: ledger.today)
                } else {
                    config.mode = chosen
                    data.setPeriodConfig(config)
                }
                return saved(data, close: false)
            case "rule.save":
                let match = v.str("match")
                let chosen = split(v.str("category"))
                guard !match.isEmpty, let category = chosen.0 else { return fail("Indiquez le texte à reconnaître et sa catégorie.") }
                data.saveRule(Rule(id: Identifiers.make("ru"), match: match, category: category, subcategory: chosen.1))
                return saved(data)
            case "rule.delete":
                data.deleteRow(sheet: "Rules", id: p.str("id"))
                return saved(data, close: false)
            case "paymonth.confirm":
                data.confirmPayMonths()
                return saved(data, close: false)
            case "period.close":
                let period = ledger.periods.period(containing: p.str("start"))
                data.setClosed(period, p.on("closed"), today: ledger.today)
                return saved(data, message: p.on("closed") ? "Période clôturée" : "Période rouverte", close: false)
            case "period.day":
                var config = ledger.periods.config
                config.anchorDay = max(1, min(31, Int(v.str("day")) ?? 1))
                data.setPeriodConfig(config)
                return saved(data)
            case "note.save":
                data.setNote(p.str("key"), v.str("text"), now: now)
                return saved(data)
            case "trash.restore":
                _ = try data.restoreFromTrash(p.str("id"))
                return saved(data, message: "Opération remise à sa place", close: false)
            case "trash.empty":
                data.emptyTrash()
                return saved(data, close: false)
            default:
                if let result = try Extra(ledger: ledger, database: database, readOnly: readOnly).run(name, p, v, today: today) { return result }
                return fail("Action inconnue.")
            }
        } catch {
            return fail(Actions.describe(error))
        }
    }

    static func describe(_ error: Error) -> String {
        if let known = error as? LocalizedError, let text = known.errorDescription { return text }
        return "\(error)"
    }

    private func saveOperation(_ data: inout Database, _ p: [String: J], _ v: [String: J]) throws -> J {
        let kind = OperationKind(rawValue: v.str("kind")) ?? .expense
        guard let amount = v.amount("amount"), amount > 0 else { return fail("Indiquez un montant.") }
        let chosen = split(v.str(kind == .income ? "categoryIn" : (kind == .transfer ? "categoryMove" : "categoryOut")))
        if readOnly {
            // Le Mac reste seul à écrire : l'opération lui part sous la forme d'un petit fichier.
            var item: [String: J] = ["type": s(kind == .income ? "revenu" : (kind == .transfer ? "virement" : "depense")),
                                     "montant": n(amount), "date": s(v.opt("date") ?? today), "libelle": s(v.str("label")),
                                     "compte": s(ledger.accountName(v.str("account")) ?? "")]
            if kind == .transfer { item["vers"] = s(ledger.accountName(v.str("destination")) ?? "") }
            if let category = chosen.0 { item["categorie"] = s(category) }
            if let note = v.opt("note") { item["note"] = s(note) }
            return obj(["ok": b(true), "deposit": .object(item), "close": b(true)])
        }
        var draft = OperationDraft(kind: kind, date: v.opt("date") ?? today, accountID: v.str("account"))
        if let id = p.opt("id"), let flow = data.flow(id: id) {
            draft = OperationDraft(flow: flow, in: data)
            draft.date = v.opt("date") ?? draft.date
            draft.accountID = v.str("account")
        }
        draft.amount = amount
        draft.label = v.str("label")
        draft.note = v.str("note")
        draft.cleared = v.on("cleared")
        draft.category = chosen.0
        draft.subcategory = chosen.1
        // Sans catégorie choisie : celle d'une règle, sinon celle des opérations semblables.
        var guessed = ""
        if draft.category == nil, kind != .transfer, p.opt("id") == nil, let suggestion = data.suggestion(label: draft.label, kind: kind) {
            draft.category = suggestion.category
            draft.subcategory = suggestion.subcategory
            guessed = " · classée en " + suggestion.category
        }
        draft.destinationID = kind == .transfer ? v.opt("destination") : nil
        if let recurrence = p.opt("recurrence") { draft.recurrenceID = recurrence }
        if let problem = draft.validationError(in: data) { return fail(problem) }
        try data.save(draft, now: now)
        return saved(data, message: p.opt("id") == nil ? "Opération enregistrée" + guessed : "Opération modifiée")
    }

    private func saveAccount(_ data: inout Database, _ p: [String: J], _ v: [String: J]) throws -> J {
        let name = v.str("name")
        guard !name.isEmpty else { return fail("Donnez un nom au compte.") }
        let start = v.amount("start") ?? 0
        if let id = p.opt("id"), var account = data.accounts.first(where: { $0.id == id }) {
            account.name = name
            if !account.isInvestment, let type = v.opt("type") { account.type = type }
            account.start = start
            data.saveAccount(account)
            return saved(data)
        }
        guard let account = Account(record: ["id": s(Identifiers.make("ac")), "name": s(name), "type": s(v.opt("type") ?? "Courant"), "start": n(start)]) else {
            return fail("Création impossible.")
        }
        data.saveAccount(account)
        return saved(data, message: "Compte créé")
    }

    private func saveEnvelope(_ data: inout Database, _ p: [String: J], _ v: [String: J], deletes: Bool) throws -> J {
        let key = ledger.periods.period(containing: p.opt("ref") ?? ledger.today).key
        let config = ledger.budgetConfig(key)
        var lines = config.lines
        if deletes {
            lines.removeAll { $0.id == p.str("id") }
        } else {
            let chosen = split(v.str("category"))
            guard let category = chosen.0 else { return fail("Choisissez une catégorie.") }
            guard let amount = v.amount("amount"), amount > 0 else { return fail("Indiquez un montant.") }
            let isWeekly = v.str("cadence") == "week"
            if let index = lines.firstIndex(where: { $0.id == p.str("id") }) {
                lines[index].category = category
                lines[index].subcategory = chosen.1
                lines[index].amount = amount
                lines[index].isWeekly = isWeekly
            } else {
                if lines.contains(where: { $0.category == category && $0.subcategory == chosen.1 }) { return fail("Cette catégorie a déjà son enveloppe.") }
                lines.append(BudgetLine(id: Identifiers.make("bl"), category: category, subcategory: chosen.1, isWeekly: isWeekly, amount: amount))
            }
        }
        try data.saveBudget(key: key, income: config.income, lines: lines, now: now)
        return saved(data)
    }

    private func saveRecurrence(_ data: inout Database, _ p: [String: J], _ v: [String: J]) -> J {
        let kind = Recurrence.Kind(rawValue: v.str("kind")) ?? .expense
        guard let amount = v.amount("amount"), amount > 0 else { return fail("Indiquez un montant.") }
        let label = v.str("label")
        guard !label.isEmpty else { return fail("Donnez un libellé.") }
        if kind == .transfer && v.opt("destination") == nil { return fail("Choisissez le compte d'arrivée.") }
        let chosen = split(v.str(kind == .income ? "categoryIn" : "categoryOut"))
        let existing = data.recurrences.first { $0.id == p.str("id") }
        let recurrence = Recurrence(
            id: existing?.id ?? Identifiers.make("rc"), kind: kind, amount: amount, label: label, category: chosen.0, subcategory: chosen.1,
            accountID: v.opt("account"), destinationID: kind == .transfer ? v.opt("destination") : nil, frequency: v.opt("frequency") ?? "monthly",
            day: max(1, min(31, Int(v.str("day")) ?? 1)), start: existing?.start ?? Dates.month(of: today), end: existing?.end, isActive: v.on("active"))
        data.saveRecurrence(recurrence)
        return saved(data, message: existing == nil ? "Charge fixe créée" : "")
    }
}
