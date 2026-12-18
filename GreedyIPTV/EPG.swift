import Foundation
import UserNotifications

// 📘 Programme: um programa do guia (título, início, fim, descrição, episódio, categoria, classificação, imagem).
struct Programme: Codable, Hashable {
    let start: Date
    let stop: Date
    let title: String
    let desc: String?
    var subTitle: String? = nil
    var episode: String? = nil
    var categories: [String]? = nil
    var rating: String? = nil
    var icon: String? = nil

    var isLive: Bool { let n = Date(); return start <= n && stop > n }
    var durationMinutes: Int { Int(stop.timeIntervalSince(start) / 60) }
}

// 📘 EPGSourceStatus: resultado de cada fonte de guia (ok/erro, quantos canais e programas) — aparece em Listas → Guia.
struct EPGSourceStatus: Codable, Hashable, Identifiable {
    var id: String { url }
    let url: String
    let ok: Bool
    var channels = 0
    var programmes = 0
    var error: String? = nil
    var displayURL: String { url.replacingOccurrences(of: #"(password=)[^&]+"#, with: "$1•••", options: .regularExpression) }
}

// 📘 Reminder: um lembrete agendado (canal + programa + horário).
struct Reminder: Codable, Hashable, Identifiable {
    var id: String { key }
    let key: String          // channel key | start time
    let start: Date
    let title: String
    let channel: String
    let url: String
}

// 📘 EPGMatch: regras para casar canal ↔ guia: norm() padroniza nomes, nameKey() cria a chave pelo nome.
enum EPGMatch {
    /// Name used to match a channel to an XMLTV <display-name> when there is no tvg-id.
    static func norm(_ s: String) -> String {
        var t = s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        t = t.replacingOccurrences(of: #"\b(hd|sd|fhd|uhd|4k|tv|channel|canal)\b"#, with: "", options: .regularExpression)
        return t.filter { $0.isLetter || $0.isNumber }
    }
    static func nameKey(_ name: String) -> String { "n:" + norm(name) }
}

/// XMLTV guide loader: downloads (.xml or .xml.gz), keeps only our channels (by tvg-id or by name),
/// from 3 h ago to +26 h. First source wins per channel.
// 📘 EPGLoader.load(): baixa cada link de guia, descompacta (gunzip) e passa ao XMLTVParser, guardando só os canais
// 📘 que existem nas suas listas. Chamada por AppStore.refreshEPG().
enum EPGLoader {
    static func load(urls: [String], wantedIDs: Set<String>, wantedNames: Set<String>) async -> ([String: [Programme]], [EPGSourceStatus]) {
        var map: [String: [Programme]] = [:], status: [EPGSourceStatus] = []
        for u in urls {
            guard let url = URL(string: u) else { continue }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
            req.setValue("GreedyIPTV/1.0", forHTTPHeaderField: "User-Agent")
            do {
                let (raw, resp) = try await URLSession.shared.data(for: req)
                if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw URLError(.badServerResponse) }
                let part: (map: [String: [Programme]], channels: Int) = await Task.detached(priority: .utility) {
                    let xml = gunzip(raw) ?? raw
                    let p = XMLTVParser(wantedIDs: wantedIDs, wantedNames: wantedNames,
                                        from: Date().addingTimeInterval(-3 * 3600), to: Date().addingTimeInterval(26 * 3600))
                    p.run(xml)
                    return (map: p.result, channels: p.matchedChannels)
                }.value
                var added = 0
                for (k, v) in part.map where map[k] == nil { map[k] = v; added += v.count }
                status.append(EPGSourceStatus(url: u, ok: true, channels: part.channels, programmes: added))
            } catch {
                status.append(EPGSourceStatus(url: u, ok: false, error: error.localizedDescription))
            }
        }
        for k in map.keys { map[k]?.sort { $0.start < $1.start } }
        return (map, status)
    }

    /// gzip -> raw DEFLATE, decoded with Foundation (NSData .zlib = RFC 1951).
    // 📘 gunzip(d): descompacta arquivos .gz (o epg.xml.gz do GitHub vem compactado para baixar mais rápido).
    nonisolated static func gunzip(_ d: Data) -> Data? {
        let b = [UInt8](d)
        guard b.count > 18, b[0] == 0x1f, b[1] == 0x8b else { return nil }
        let flg = b[3]; var i = 10
        if flg & 4 != 0 { i += 2 + (Int(b[i]) | Int(b[i + 1]) << 8) }
        if flg & 8 != 0 { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }
        if flg & 16 != 0 { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }
        if flg & 2 != 0 { i += 2 }
        guard i < b.count - 8 else { return nil }
        return try? (Data(b[i..<(b.count - 8)]) as NSData).decompressed(using: .zlib) as Data
    }
}

// 📘 XMLTVParser: lê o XML do guia elemento por elemento (<channel>, <programme>, <title>...) sem carregar tudo
// 📘 na memória. As funções parser(...) abaixo são chamadas pelo sistema a cada tag aberta, texto lido e tag fechada.
final class XMLTVParser: NSObject, XMLParserDelegate {
    let wantedIDs: Set<String>, wantedNames: Set<String>, from: Date, to: Date
    var result: [String: [Programme]] = [:]
    var matchedChannels = 0
    private var targets: [String: [String]] = [:]          // xml channel id -> our keys
    private var chID: String?, chNames: [String] = []
    private var cur: (keys: [String], start: Date, stop: Date)?
    private var tag: String?, field = "", attrs: [String: String] = [:]
    private var title = "", sub = "", desc = "", episode = "", rating = "", icon = "", cats: [String] = [], inRating = false
    private let fz: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMddHHmmss Z"; return f }()
    private let fu: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyyMMddHHmmss"; return f }()

    init(wantedIDs: Set<String>, wantedNames: Set<String>, from: Date, to: Date) {
        self.wantedIDs = wantedIDs; self.wantedNames = wantedNames; self.from = from; self.to = to
    }

    func run(_ data: Data) { let p = XMLParser(data: data); p.delegate = self; p.parse() }

    private func date(_ s: String?) -> Date? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), s.count >= 14 else { return nil }
        return fz.date(from: s) ?? fu.date(from: String(s.prefix(14)))
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String: String] = [:]) {
        switch name {
        case "channel":
            chID = M3UParser.baseID(a["id"]); chNames = []
        case "display-name" where chID != nil:
            tag = name; field = ""
        case "programme":
            let xid = M3UParser.baseID(a["channel"])
            var keys = targets[xid] ?? []
            if keys.isEmpty, wantedIDs.contains(xid) { keys = [xid] }
            if !keys.isEmpty, let s = date(a["start"]), let e = date(a["stop"]), e > from, s < to {
                cur = (keys, s, e); title = ""; sub = ""; desc = ""; episode = ""; rating = ""; icon = ""; cats = []
            } else { cur = nil }
        case "title", "sub-title", "desc", "category":
            if cur != nil { tag = name; field = "" }
        case "episode-num" where cur != nil:
            tag = name; field = ""; attrs = a
        case "rating" where cur != nil:
            inRating = true
        case "value" where cur != nil && inRating:
            tag = "rating-value"; field = ""
        case "icon" where cur != nil:
            if icon.isEmpty { icon = a["src"] ?? "" }
        default: break
        }
    }
    func parser(_ parser: XMLParser, foundCharacters s: String) { if tag != nil { field += s } }
    func parser(_ parser: XMLParser, foundCDATA d: Data) { if tag != nil { field += String(decoding: d, as: UTF8.self) } }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let text = field.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "display-name" where tag == "display-name":
            chNames.append(text); tag = nil
        case "channel":
            if let id = chID {
                var keys: [String] = []
                if wantedIDs.contains(id) { keys.append(id) }
                for n in chNames { let k = EPGMatch.norm(n); if !k.isEmpty, wantedNames.contains(k) { keys.append("n:" + k) } }
                if !keys.isEmpty { targets[id] = Array(Set(keys)); matchedChannels += 1 }
            }
            chID = nil
        case "title" where tag == name: if title.isEmpty { title = text }; tag = nil
        case "sub-title" where tag == name: if sub.isEmpty { sub = text }; tag = nil
        case "desc" where tag == name: if desc.isEmpty { desc = text }; tag = nil
        case "category" where tag == name: if !text.isEmpty, cats.count < 3 { cats.append(text) }; tag = nil
        case "episode-num" where tag == name:
            if attrs["system"] == "onscreen" { episode = text }
            else if episode.isEmpty, attrs["system"] == "xmltv_ns" {
                let p = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces).split(separator: "/").first ?? "") }
                if p.count > 1 {
                    episode = [p[0].map { "T\($0 + 1)" }, p[1].map { "E\($0 + 1)" }].compactMap { $0 }.joined(separator: " ")
                }
            }
            tag = nil
        case "value" where tag == "rating-value": if rating.isEmpty { rating = text }; tag = nil
        case "rating": inRating = false
        case "programme":
            if let c = cur {
                let p = Programme(start: c.start, stop: c.stop, title: title, desc: desc.isEmpty ? nil : desc,
                                  subTitle: sub.isEmpty ? nil : sub, episode: episode.isEmpty ? nil : episode,
                                  categories: cats.isEmpty ? nil : cats, rating: rating.isEmpty ? nil : rating,
                                  icon: icon.isEmpty ? nil : icon)
                for k in c.keys { result[k, default: []].append(p) }
            }
            cur = nil
        default: break
        }
    }
}

/// Local notifications for guide reminders (1 minute before the start).
// 📘 ReminderCenter: agenda e cancela as notificações dos lembretes no iOS (pede permissão na 1ª vez).
enum ReminderCenter {
    static func schedule(_ r: Reminder) async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.title = r.title
        content.body = "\(r.channel) · começa às \(r.start.formatted(date: .omitted, time: .shortened))"
        content.sound = .default
        content.userInfo = ["url": r.url]
        let fire = max(r.start.addingTimeInterval(-60).timeIntervalSinceNow, 5)
        let req = UNNotificationRequest(identifier: r.key, content: content,
                                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: fire, repeats: false))
        return (try? await center.add(req)) != nil
    }
    static func cancel(_ key: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [key])
    }
}
