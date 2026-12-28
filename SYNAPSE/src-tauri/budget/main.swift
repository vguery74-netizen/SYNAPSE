// Le module Budget et Bourse de SYNAPSE : il lit les données de PRISM, sans jamais les modifier, et rend un coup d'œil.
// Compilé avec le modèle de PRISM (PRISM/Modele) : les chiffres viennent du même calcul.
//
// Sortie : une ligne JSON {"glance":{…}}, {"stocks":{…}} ou {"error":"…"}.
// `--bourse` : la bourse, prise dans PRISM Bourse, sinon dans PRISM. `--donnees chemin` sert aux essais.

import Foundation

struct Answer: Encodable { var glance: BudgetGlance?; var stocks: StockGlance?; var error: String? }

func finish(_ answer: Answer) -> Never {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    FileHandle.standardOutput.write((try? encoder.encode(answer)) ?? Data("{}".utf8))
    exit(0)
}

let home = FileManager.default.homeDirectoryForCurrentUser
let arguments = CommandLine.arguments
let isStocks = arguments.contains("--bourse")
func file(_ id: String, _ name: String) -> (String, URL) {
    (name, home.appendingPathComponent("Library/Containers/\(id)/Data/Library/Application Support/\(name)/prism.json"))
}
var places = [file("MyFrBudget.PRISM", "PRISM")]
if isStocks { places.insert(file("MyFrBudget.BOURSE", "PRISM Bourse"), at: 0) }
if let index = arguments.firstIndex(of: "--donnees"), index + 1 < arguments.count { places = [("PRISM", URL(fileURLWithPath: arguments[index + 1]))] }

var refused = false
var isRead = false
for (name, place) in places {
    do {
        let data = try Data(contentsOf: place)
        guard let database = try? JSONDecoder().decode(Database.self, from: data) else {
            finish(Answer(error: "Les données de \(name) viennent d'une autre version. Mettez SYNAPSE à jour."))
        }
        isRead = true
        let ledger = Ledger(database: database, today: Formats.todayISO(), hiding: database.hiddenAccountIDs(scope: .mine, viewer: nil))
        if !isStocks { finish(Answer(glance: BudgetGlance(ledger: ledger))) }
        if let stocks = StockGlance(ledger: ledger, source: name) { finish(Answer(stocks: stocks)) }
    } catch let error as CocoaError where error.code == .fileReadNoPermission {
        refused = true
    } catch {
        continue
    }
}
finish(Answer(error: refused ? "Autorisez SYNAPSE à lire les données de PRISM dans Réglages Système, Confidentialité et sécurité, Fichiers et dossiers."
                             : isRead ? "Aucun compte suivi titre par titre." : "PRISM n'a pas encore de données sur ce Mac."))
