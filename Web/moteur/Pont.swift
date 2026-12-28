//
//  Pont.swift
//  Le pont entre la page et le modèle de PRISM. La page demande un écran, un
//  formulaire ou une action ; le modèle répond par une description (titres,
//  lignes, montants déjà mis en forme) que la page n'a plus qu'à dessiner.
//  Aucune règle de calcul n'est réécrite côté page.
//

import Foundation

typealias J = JSONValue

/// Ce que le moteur garde entre deux appels.
struct Session {
    var database: Database?
    var today = "2026-01-01"
    /// Mode « avec le Mac » : l'iPhone consulte, et n'écrit que des opérations à déposer.
    var readOnly = false
    private var cached: Ledger?
    private var cachedDay = ""
    /// Teinte de chaque catégorie de dépense.
    var hues: [String: Int] = [:]

    mutating func ledger() -> Ledger? {
        guard let database else { return nil }
        if let cached, cachedDay == today { return cached }
        let fresh = Ledger(database: database, today: today)
        cached = fresh
        cachedDay = today
        return fresh
    }

    mutating func replace(_ new: Database?) {
        database = new
        cached = nil
        hues = [:]
        for (index, name) in (new?.categoryNames(isIncome: false) ?? []).sorted().enumerated() { hues[name] = index % 8 }
    }
}

var session = Session()

// MARK: Petites briques de description

func obj(_ pairs: [String: J?]) -> J {
    var fields: [String: J] = [:]
    for (key, value) in pairs { if let value { fields[key] = value } }
    return .object(fields)
}
func s(_ text: String) -> J { .string(text) }
func n(_ value: Double) -> J { .number(value) }
func b(_ value: Bool) -> J { .bool(value) }

/// Une action déclenchée par un toucher : ouvrir un écran, un formulaire, ou agir.
func open(_ screen: String, _ params: [String: J] = [:]) -> J { obj(["kind": s("open"), "screen": s(screen), "params": .object(params)]) }
func form(_ name: String, _ params: [String: J] = [:]) -> J { obj(["kind": s("form"), "form": s(name), "params": .object(params)]) }
func act(_ name: String, _ params: [String: J] = [:], confirm: String? = nil) -> J {
    obj(["kind": s("do"), "name": s(name), "params": .object(params), "confirm": confirm.map { s($0) }])
}

func row(_ title: String, detail: String = "", value: String = "", tone: String = "", icon: String = "", badge: J? = nil, checked: Bool = false, action: J? = nil) -> J {
    obj(["type": s("row"), "title": s(title), "detail": detail.isEmpty ? nil : s(detail), "value": value.isEmpty ? nil : s(value),
         "tone": tone.isEmpty ? nil : s(tone), "icon": icon.isEmpty ? nil : s(icon), "badge": badge, "checked": checked ? b(true) : nil, "action": action])
}

/// La teinte d'une catégorie : toujours la même pour le même nom, parmi les huit du spectre.
func hue(for name: String) -> Int {
    // Les catégories connues se partagent le spectre dans l'ordre alphabétique : deux voisines n'ont pas la même teinte.
    if let known = session.hues[name] { return known }
    var total = 7
    for scalar in name.unicodeScalars { total = (total &* 31 &+ Int(scalar.value)) % 100_003 }
    return total % 8
}
/// La pastille d'une ligne : une initiale sur la teinte de sa catégorie.
func badge(_ name: String) -> J {
    let letters = name.filter { $0.isLetter }
    let text = String(letters.prefix(1)).uppercased() + String(letters.dropFirst().prefix(1)).lowercased()
    return obj(["text": s(text.isEmpty ? "?" : text), "hue": n(Double(hue(for: name)))])
}
func badge(symbol: String, tone: String) -> J { obj(["symbol": s(symbol), "tone": s(tone)]) }
func bar(_ title: String, detail: String, value: String, ratio: Double, tone: String = "", hue: Int? = nil, action: J? = nil) -> J {
    obj(["type": s("bar"), "title": s(title), "detail": s(detail), "value": s(value), "ratio": n(max(0, min(1, ratio))),
         "tone": tone.isEmpty ? nil : s(tone), "hue": hue.map { n(Double($0)) }, "action": action])
}
func figure(_ title: String, _ value: String, note: String = "", tone: String = "") -> J {
    obj(["title": s(title), "value": s(value), "note": note.isEmpty ? nil : s(note), "tone": tone.isEmpty ? nil : s(tone)])
}
func figures(_ list: [J]) -> J { obj(["type": s("figures"), "figures": .array(list)]) }
func text(_ content: String, style: String = "note") -> J { obj(["type": s("text"), "text": s(content), "style": s(style)]) }
func button(_ title: String, _ action: J, style: String = "plain") -> J { obj(["type": s("button"), "title": s(title), "action": action, "style": s(style)]) }
func section(_ title: String = "", _ items: [J], note: String = "") -> J {
    obj(["title": title.isEmpty ? nil : s(title), "items": .array(items), "note": note.isEmpty ? nil : s(note)])
}
func screen(_ title: String, subtitle: String = "", nav: J? = nil, primary: J? = nil, search: String? = nil, _ sections: [J]) -> J {
    obj(["title": s(title), "subtitle": subtitle.isEmpty ? nil : s(subtitle), "nav": nav, "primary": primary,
         "search": search.map { s($0) }, "sections": .array(sections.filter { section in
             if case .object(let fields) = section, case .array(let items)? = fields["items"] { return !items.isEmpty }
             return true
         })])
}

// MARK: Champs de formulaire

func field(_ id: String, _ label: String, type: String, value: J = .string(""), options: [(String, String)] = [], hint: String = "", when: String = "") -> J {
    obj(["id": s(id), "label": s(label), "type": s(type), "value": value, "hint": hint.isEmpty ? nil : s(hint), "when": when.isEmpty ? nil : s(when),
         "options": options.isEmpty ? nil : .array(options.map { obj(["value": s($0.0), "label": s($0.1)]) })])
}
func formSheet(_ title: String, fields: [J], submit: String, params: [String: J] = [:], submitTitle: String = "Enregistrer", extra: [J] = [], note: String = "") -> J {
    obj(["title": s(title), "fields": .array(fields), "submit": s(submit), "params": .object(params), "submitTitle": s(submitTitle),
         "extra": extra.isEmpty ? nil : .array(extra), "note": note.isEmpty ? nil : s(note)])
}

extension Dictionary where Key == String, Value == JSONValue {
    func str(_ key: String) -> String { self[key]?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    func opt(_ key: String) -> String? { let value = str(key); return value.isEmpty ? nil : value }
    func on(_ key: String) -> Bool { self[key]?.flag ?? false }
    func amount(_ key: String) -> Double? { Formats.amount(from: str(key)) }
}

func fail(_ message: String) -> J { obj(["error": s(message)]) }

/// Réponse à une action qui a modifié les données : la page les range aussitôt sur le téléphone.
func saved(_ database: Database, message: String = "", close: Bool = true) -> J {
    session.replace(database)
    guard let data = try? JSONEncoder().encode(database), let text = String(data: data, encoding: .utf8) else { return fail("Enregistrement impossible.") }
    return obj(["ok": b(true), "data": s(text), "message": message.isEmpty ? nil : s(message), "close": b(close)])
}

// MARK: Entrée

func handle(_ request: [String: J]) -> J {
    session.today = request["today"]?.text ?? session.today
    session.readOnly = request["mode"]?.text == "mac"
    Formats.hidesAmounts = request["hide"]?.flag ?? false
    var params: [String: J] = [:]
    if case .object(let given)? = request["params"] { params = given }
    var values: [String: J] = [:]
    if case .object(let given)? = request["values"] { values = given }
    switch request["op"]?.text ?? "" {
    case "ping":
        return obj(["ok": b(true)])
    case "load":
        guard let text = request["data"]?.text else { return fail("Données absentes.") }
        let data = Data(text.utf8)
        if let stored = try? JSONDecoder().decode(Database.self, from: data) {
            session.replace(stored)
        } else if let export = try? JSONDecoder().decode(ExportFile.self, from: data) {
            session.replace(Database(export: export, importedAt: session.today))
        } else {
            return fail("Ce fichier n'est ni une copie de PRISM ni un export de Balance.")
        }
        return obj(["ok": b(true), "flows": n(Double(session.database?.flows.count ?? 0)), "accounts": n(Double(session.database?.accounts.count ?? 0))])
    case "tokens":
        // Les dépôts que le Mac a déjà traités : l'app cesse de les montrer en attente.
        return obj(["ok": b(true), "tokens": .array((session.database?.inboxTokens ?? []).sorted().map { s($0) })])
    case "unload":
        session.replace(nil)
        return obj(["ok": b(true)])
    case "create":
        var fresh = Database.empty(today: session.today)
        fresh.addFirstAccount(name: values.opt("name") ?? "Compte courant", bank: values.str("bank"), balance: values.amount("balance") ?? 0)
        Starter.addCategories(to: &fresh)
        return saved(fresh)
    case "screen":
        guard let ledger = session.ledger(), let database = session.database else { return fail("Aucune donnée chargée.") }
        return Screens(ledger: ledger, database: database, readOnly: session.readOnly).make(request["name"]?.text ?? "home", params)
    case "form":
        guard let ledger = session.ledger(), let database = session.database else { return fail("Aucune donnée chargée.") }
        return Forms(ledger: ledger, database: database, readOnly: session.readOnly).make(request["name"]?.text ?? "", params)
    case "do":
        guard let ledger = session.ledger(), let database = session.database else { return fail("Aucune donnée chargée.") }
        return Actions(ledger: ledger, database: database, readOnly: session.readOnly, today: session.today)
            .run(request["name"]?.text ?? "", params, values)
    default:
        return fail("Demande inconnue.")
    }
}

/// Les catégories proposées à qui démarre sans Mac.
enum Starter {
    static let expenses = ["Logement", "Courses", "Transports", "Santé", "Loisirs", "Restaurants", "Abonnements", "Habillement", "Impôts", "Divers"]
    static let incomes = ["Salaire", "Remboursement", "Autres revenus"]
    static func addCategories(to database: inout Database) {
        for name in expenses { database.addCategory(name: name, sub: nil, isIncome: false) }
        for name in incomes { database.addCategory(name: name, sub: nil, isIncome: true) }
    }
}

@_cdecl("prism_alloc")
public func prismAlloc(_ size: Int32) -> UnsafeMutableRawPointer {
    UnsafeMutableRawPointer.allocate(byteCount: Int(max(size, 1)), alignment: 8)
}

@_cdecl("prism_free")
public func prismFree(_ pointer: UnsafeMutableRawPointer) {
    pointer.deallocate()
}

/// Reçoit une demande (JSON, UTF-8) ; rend un bloc : 4 octets de longueur, puis la réponse (JSON, UTF-8).
@_cdecl("prism_call")
public func prismCall(_ pointer: UnsafeRawPointer, _ length: Int32) -> UnsafeMutableRawPointer {
    let input = Data(bytes: pointer, count: Int(length))
    var answer = fail("Demande illisible.")
    if case .object(let request)? = try? JSONDecoder().decode(JSONValue.self, from: input) {
        answer = handle(request)
    }
    let bytes = Array(answer.jsonText.utf8)
    let block = UnsafeMutableRawPointer.allocate(byteCount: bytes.count + 4, alignment: 8)
    block.storeBytes(of: UInt32(bytes.count), as: UInt32.self)
    bytes.withUnsafeBytes { (block + 4).copyMemory(from: $0.baseAddress!, byteCount: bytes.count) }
    return block
}

/// Le même que `form`, pour les endroits où ce nom désigne déjà autre chose.
func formAction(_ name: String, _ params: [String: J] = [:]) -> J { form(name, params) }
