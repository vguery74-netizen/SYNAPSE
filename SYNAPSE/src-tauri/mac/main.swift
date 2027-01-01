// Le module Mac de SYNAPSE : l'agenda de Calendrier, les mails non lus de Mail et la Kobo branchée, en lecture seule.
//
//   synapse-mac agenda [--demander]
//   synapse-mac mail [--demander] [--ouvrir]
//   synapse-mac acces [--demander] [--ouvrir]   (l'accès à Mail seulement, pour le widget Colis)
//   synapse-mac kobo
//   synapse-mac ticket FICHIER.pdf   (le texte d'un ticket de caisse, ligne par ligne)
//
// Sans --demander, macOS ne pose jamais de question : le module répond {"state":"ask"} et SYNAPSE propose un bouton.
// Sortie : une ligne JSON, avec "state" = "ok", "ask", "denied", "closed" ou "error".

import AppKit
import ApplicationServices
import EventKit
import PDFKit
import SQLite3

func finish(_ answer: [String: Any]) -> Never {
    FileHandle.standardOutput.write((try? JSONSerialization.data(withJSONObject: answer, options: [.sortedKeys])) ?? Data("{}".utf8))
    exit(0)
}

let arguments = CommandLine.arguments
let asks = arguments.contains("--demander")

/// Le texte d'un PDF tel qu'on le lit : les caractères sont regroupés par ligne d'après leur place sur la page.
func ticket(_ path: String) -> [String: Any] {
    guard let document = PDFDocument(url: URL(fileURLWithPath: path)), document.pageCount <= 20 else { return ["state": "error"] }
    var lines: [String] = []
    for index in 0..<document.pageCount {
        guard let page = document.page(at: index), let text = page.string as NSString? else { continue }
        var rows: [(middle: CGFloat, height: CGFloat, marks: [(box: CGRect, text: String, place: Int)])] = []
        for place in 0..<min(text.length, 60_000) {
            let mark = text.substring(with: NSRange(location: place, length: 1)), box = page.characterBounds(at: place)
            guard mark.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil, box.width > 0, box.height > 0 else { continue }
            if let row = rows.lastIndex(where: { abs($0.middle - box.midY) < max($0.height, box.height) * 0.45 }) { rows[row].marks.append((box, mark, place)) }
            else { rows.append((box.midY, box.height, [(box, mark, place)])) }
        }
        for row in rows.sorted(by: { $0.middle > $1.middle }) {
            var line = "", last: (box: CGRect, place: Int)?
            for mark in row.marks.sorted(by: { $0.box.minX < $1.box.minX }) {
                // Un espace : il y en avait un dans le texte, ou le vide dépasse une demi-hauteur de ligne.
                if let last, mark.place != last.place + 1 || mark.box.minX - last.box.maxX > row.height * 0.5 { line += " " }
                line += mark.text; last = (mark.box, mark.place)
            }
            lines.append(line)
        }
    }
    return ["state": "ok", "text": lines.joined(separator: "\n")]
}

func agenda() async -> [String: Any] {
    let store = EKEventStore()
    switch EKEventStore.authorizationStatus(for: .event) {
    case .fullAccess: break
    case .notDetermined:
        guard asks else { return ["state": "ask"] }
        guard (try? await store.requestFullAccessToEvents()) == true else { return ["state": "denied"] }
    default: return ["state": "denied"]
    }
    let calendar = Calendar.current, now = Date(), today = calendar.startOfDay(for: now)
    guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today), let end = calendar.date(byAdding: .day, value: 2, to: today) else { return ["state": "error"] }
    let found = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
        .filter { $0.endDate > now && $0.status != .canceled }
        .sorted { ($0.startDate, $0.title ?? "") < ($1.startDate, $1.title ?? "") }
    let events = found.prefix(20).map { event -> [String: Any] in
        let color = event.calendar?.color?.usingColorSpace(.sRGB)
        let hex = color.map { String(format: "#%02x%02x%02x", Int($0.redComponent * 255), Int($0.greenComponent * 255), Int($0.blueComponent * 255)) } ?? "#94a3b8"
        return ["title": String((event.title ?? "Sans titre").prefix(120)), "start": event.startDate.timeIntervalSince1970, "end": event.endDate.timeIntervalSince1970,
                "allDay": event.isAllDay, "tomorrow": event.startDate >= tomorrow, "color": hex]
    }
    return ["state": "ok", "events": Array(events)]
}

/// Compte les non lus et rend les plus récents : expéditeur, objet, identifiant. Le contenu des mails n'est jamais lu.
let mailScript = """
(() => {
  const box = Application("Mail").inbox, all = box.messages, n = Math.min(all.length, 40), found = [];
  for (let i = 0; i < n && found.length < 6; i++) {
    const m = all[i];
    try { if (!m.readStatus()) found.push({ from: String(m.sender()).slice(0, 120), subject: String(m.subject() || "Sans objet").slice(0, 160), id: String(m.messageId()).slice(0, 400) }); } catch (e) {}
  }
  return JSON.stringify({ unread: box.unreadCount(), messages: found });
})()
"""

func isMailOpen() -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail").isEmpty }

func run(_ program: String, _ arguments: [String], seconds: Double) -> Data? {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: program)
    process.arguments = arguments
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { if process.isRunning { process.terminate() } }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return process.terminationStatus == 0 ? data : nil
}

/// Dit si Mail est ouverte et si SYNAPSE peut la lire.
func mailAccess() -> [String: Any] {
    if !isMailOpen() {
        guard asks || arguments.contains("--ouvrir") else { return ["state": "closed"] }
        // Ouvre Mail en arrière-plan, puis lui laisse le temps de relever le courrier.
        _ = run("/usr/bin/open", ["-gj", "-b", "com.apple.mail"], seconds: 10)
        for _ in 0..<40 where !isMailOpen() { Thread.sleep(forTimeInterval: 0.2) }
        guard isMailOpen() else { return ["state": "closed"] }
        Thread.sleep(forTimeInterval: 3)
    }
    let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.mail")
    guard let description = target.aeDesc else { return ["state": "error"] }
    switch AEDeterminePermissionToAutomateTarget(description, typeWildCard, typeWildCard, asks) {
    case noErr: break
    case OSStatus(errAEEventWouldRequireUserConsent): return ["state": "ask"]
    case OSStatus(errAEEventNotPermitted): return ["state": "denied"]
    default: return ["state": "closed"]
    }
    return ["state": "ok"]
}

func mail() -> [String: Any] {
    let access = mailAccess()
    guard access["state"] as? String == "ok" else { return access }
    guard let data = run("/usr/bin/osascript", ["-l", "JavaScript", "-e", mailScript], seconds: 25),
          var answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return ["state": "error"] }
    answer["state"] = "ok"
    return answer
}

/// La liseuse branchée : nombre de livres, livre en cours, place libre. La base est ouverte en « immutable » :
/// SQLite n'écrit alors rien sur la Kobo, pas même un fichier temporaire.
func kobo() -> [String: Any] {
    var roots: [String] = []
    if let essai = ProcessInfo.processInfo.environment["KOBO_PATH"] { roots.append(essai) }
    // Seuls les volumes au nom d'une liseuse sont regardés, pas les autres disques.
    roots += ((try? FileManager.default.contentsOfDirectory(atPath: "/Volumes")) ?? []).sorted()
        .filter { $0.uppercased().hasPrefix("KOBO") || $0.uppercased().hasPrefix("TOLINO") }.map { "/Volumes/" + $0 }
    for root in roots {
        let path = root + "/.kobo/KoboReader.sqlite", file = Darwin.open(path, O_RDONLY)
        if file < 0 {
            if errno == EPERM || errno == EACCES { return ["state": "denied"] }
            continue
        }
        close(file)
        var base: OpaquePointer?
        defer { sqlite3_close(base) }
        guard let safe = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              sqlite3_open_v2("file:" + safe + "?immutable=1", &base, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { return ["state": "error"] }
        func first(_ sql: String) -> [String]? {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(base, sql, -1, &statement, nil) == SQLITE_OK, sqlite3_step(statement) == SQLITE_ROW else { return nil }
            return (0..<sqlite3_column_count(statement)).map { sqlite3_column_text(statement, $0).map { String(cString: $0) } ?? "" }
        }
        let own = "FROM content WHERE ContentType = 6 AND (IsDownloaded IS NULL OR IsDownloaded IN ('true', 1))"
        guard let counts = first("SELECT COUNT(*), COALESCE(SUM(ReadStatus = 2), 0) " + own) else { return ["state": "error"] }
        var answer: [String: Any] = ["state": "ok", "books": Int(counts[0]) ?? 0, "finished": Int(counts[1]) ?? 0]
        if let book = first("SELECT Title, Attribution, ___PercentRead " + own + " AND ReadStatus = 1 ORDER BY DateLastRead DESC LIMIT 1") {
            answer["reading"] = ["title": String(book[0].prefix(160)), "author": String(book[1].prefix(120)), "percent": min(100, max(0, Int(book[2]) ?? 0))]
        }
        if let free = (try? FileManager.default.attributesOfFileSystem(forPath: root))?[.systemFreeSize] as? NSNumber { answer["free"] = free.int64Value }
        return answer
    }
    return ["state": "closed"]
}

switch arguments.dropFirst().first {
case "agenda": finish(await agenda())
case "mail": finish(mail())
case "acces": finish(mailAccess())
case "kobo": finish(kobo())
case "ticket": finish(arguments.count == 3 ? ticket(arguments[2]) : ["state": "error"])
default: finish(["state": "error"])
}
