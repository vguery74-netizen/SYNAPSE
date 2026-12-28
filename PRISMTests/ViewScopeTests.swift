//
//  ViewScopeTests.swift
//  PRISMTests
//
//  Par défaut, les écrans parlent des comptes de l'utilisateur. Données fictives.
//

import Foundation
import Testing
@testable import PRISM

struct ViewScopeTests {
    private let today = "2026-12-20"

    /// Mon compte (1 000 €), un compte commun (5 000 €) et celui d'un enfant, avec une dépense et une charge fixe sur chacun des deux premiers.
    private func database(common: String = "Compte joint", foyer: String = "") throws -> Database {
        let meta = foyer.isEmpty ? "" : #","Meta":{"columns":["key","value"],"rows":[["foyer","\#(foyer)"]]}"#
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Banks":{"columns":["id","name"],"rows":[["b1","Banque fictive"]]},
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc","b1","Compte courant","Courant",null,null,1000,null,null],
            ["cj","b1","\(common)","Courant",null,null,5000,null,null]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[["out","Courses",null],["out","Maison",null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[
            ["f1","2026-12-05","cc","out",100,"Courses",null,"À moi",null,null,null],
            ["f2","2026-12-06","cj","out",900,"Maison",null,"Commun",null,null,null],
            ["v1","2026-12-07","cc","out",200,"Virement",null,"Versement","t1",null,null],
            ["v2","2026-12-07","cj","in",200,"Virement",null,"Versement","t1",null,null]]},
          "Recurrences":{"columns":["id","type","amount","label","cat","sub","account","dest","freq","day","start","end","active","lastGen"],"rows":[
            ["r1","out",30,"Abonnement à moi","Courses",null,"cc",null,"monthly",28,"2026-10",null,true,null],
            ["r2","out",800,"Loyer commun","Maison",null,"cj",null,"monthly",28,"2026-10",null,true,null],
            ["r3","tr",50,"Versement prévu","Virement",null,"cc","cj","monthly",28,"2026-10",null,true,null]]},
          "Goals":{"columns":["id","name","target","accountId","saved","color"],"rows":[["g1","Vacances",500,"cj",100,null]]}\(meta)
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: today)
    }

    private func ledger(_ data: Database, _ scope: ViewScope = .mine, viewer: Profile? = nil) -> Ledger {
        Ledger(database: data, today: today, hiding: data.hiddenAccountIDs(scope: scope, viewer: viewer))
    }

    @Test func theCommonAccountIsOutOfBalanceAndForecast() throws {
        let data = try database()
        let mine = ledger(data)
        let curve = mine.balanceCurve(of: mine.periods.current)
        // 1 000 − 100 − 200 versés au commun ; restent à venir 30 d'abonnement et 50 de versement.
        #expect(abs(curve.todayValue - 700) < 0.001)
        #expect(abs(curve.endValue - 620) < 0.001)
        #expect(abs(mine.netWorth.cash - 700) < 0.001)
        #expect(abs(mine.summary(of: mine.periods.current).expenses - 100) < 0.001)
        #expect(mine.recurrences.map { $0.id }.sorted() == ["r1", "r3"])
        #expect(mine.goals.isEmpty)
        #expect(mine.hiddenAccounts.map { $0.id } == ["cj"])
        #expect(mine.separateAccounts.isEmpty)
    }

    @Test func theWiderViewIsExactlyTheFormerOne() throws {
        let data = try database()
        let before = Ledger(database: data, today: today), wide = ledger(data, .withCommon)
        #expect(wide.balanceCurve(of: wide.periods.current).endValue == before.balanceCurve(of: before.periods.current).endValue)
        #expect(wide.netWorth.total == before.netWorth.total)
        #expect(wide.recurrences.count == 3 && wide.goals.count == 1)
        #expect(abs(before.netWorth.cash - 5000) < 0.001)
    }

    @Test func periodsAndTaxesDoNotDependOnTheView() throws {
        let data = try database()
        #expect(ledger(data).periods.current == ledger(data, .withCommon).periods.current)
        #expect(ledger(data).taxReport(year: "2026").cases.count == ledger(data, .withCommon).taxReport(year: "2026").cases.count)
        // Une charge du compte commun reste retrouvée par ce qui y est lié.
        #expect(ledger(data).recurrence(id: "r2")?.label == "Loyer commun")
    }

    @Test func aNameIsEnoughAndAChoiceWins() throws {
        for name in ["Compte joint", "COMMUN", "Livret (commun)"] { #expect(Database.soundsCommon(name)) }
        for name in ["Compte courant", "Conjoint", "Communication", ""] { #expect(!Database.soundsCommon(name)) }
        var data = try database()
        data.setCommon(false, accountID: "cj")
        #expect(data.hiddenAccountIDs(scope: .mine, viewer: nil).isEmpty)
        #expect(data.viewScopes(viewer: nil).isEmpty)
        data = try database(common: "Compte maison")
        #expect(data.hiddenAccountIDs(scope: .mine, viewer: nil).isEmpty)
        data.setCommon(true, accountID: "cj")
        #expect(data.hiddenAccountIDs(scope: .mine, viewer: nil) == ["cj"])
        #expect(data.viewScopes(viewer: nil) == [.mine, .withCommon])
        // Le choix survit à l'enregistrement.
        let again = try JSONDecoder().decode(Database.self, from: try JSONEncoder().encode(data))
        #expect(again.hiddenAccountIDs(scope: .mine, viewer: nil) == ["cj"])
    }

    @Test func holdersOfBalanceAreKnown() throws {
        func foyer(_ name: String) -> String {
            #"{\"nomDeclarant\":\"Marie\",\"nomConjoint\":\"Paul\",\"holders\":[{\"id\":\"h1\",\"name\":\"marie\"},{\"id\":\"h2\",\"name\":\"\#(name)\",\"scope\":\"foyer\"}],\"accountHolders\":{\"cc\":\"h1\",\"cj\":\"h2\"}}"#
        }
        let shared = try database(common: "Compte maison", foyer: foyer("Nous deux"))
        #expect(shared.viewScopes(viewer: nil) == [.mine, .withCommon])
        let spouse = try database(common: "Compte maison", foyer: foyer("Paul"))
        #expect(spouse.viewScopes(viewer: nil) == [.mine, .household])
        #expect(spouse.hiddenAccountIDs(scope: .withCommon, viewer: nil) == ["cj"])
    }

    @Test func profilesSayWhoOwnsWhat() throws {
        var data = try database(common: "Compte maison")
        var marie = Profile(id: "p1", name: "Marie", role: .admin)
        marie.accountIDs = ["cc"]
        try data.saveProfile(marie, code: "111111111111")
        // Ce qui n'est à personne est commun.
        #expect(data.hiddenAccountIDs(scope: .mine, viewer: data.profiles[0]) == ["cj"])
        #expect(data.hiddenAccountIDs(scope: .mine, viewer: nil) == ["cj"])
        var paul = Profile(id: "p2", name: "Paul", role: .adult)
        paul.accountIDs = ["cj"]
        try data.saveProfile(paul, code: "222222222222")
        #expect(data.viewScopes(viewer: data.profiles[0]) == [.mine, .household])
    }

    @Test func aViewIsNeverEmpty() throws {
        var data = try database()
        data.setCommon(true, accountID: "cc")
        #expect(data.hiddenAccountIDs(scope: .mine, viewer: nil).isEmpty)
    }

    @Test func pastWealthFollowsTheView() throws {
        var data = try database()
        let whole = Ledger(database: data, today: today)
        data.saveWealthPoint(whole.wealthPoint)
        let point = try #require(ledger(data).wealthHistory.last)
        #expect(abs(point.cash - 700) < 0.001)
        #expect(abs(try #require(ledger(data, .withCommon).wealthHistory.last).cash - 5000) < 0.001)
    }

    @Test func theGlanceOfSynapseIsPersonal() throws {
        let data = try database()
        let glance = BudgetGlance(ledger: ledger(data))
        #expect(glance.amount == Formats.euros(620.0))
        #expect(glance.next?.contains("commun") == false)
    }
}
