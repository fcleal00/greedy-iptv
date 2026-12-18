import Foundation

/// Only open-source repositories that publish links to publicly available streams (no video hosted).
// 📘 PublicSource: o catálogo de fontes legais usadas quando o app precisa montar a lista sozinho (plano B, se o
// 📘 seu GitHub não responder). countryCode(for:) tira o país do tvg-id.
struct PublicSource: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let flag: String
    let country: String
    let urls: [String]   // first = preferred, others = mirrors

    static let catalog: [PublicSource] = [
        .init(id: "free-tv-br", title: "Free-TV · Brasil", flag: "🇧🇷", country: "BR",
              urls: ["https://raw.githubusercontent.com/Free-TV/IPTV/master/playlists/playlist_brazil.m3u8"]),
        .init(id: "free-tv-us", title: "Free-TV · EUA", flag: "🇺🇸", country: "US",
              urls: ["https://raw.githubusercontent.com/Free-TV/IPTV/master/playlists/playlist_usa.m3u8"]),
        .init(id: "iptv-org-br", title: "iptv-org · Brasil", flag: "🇧🇷", country: "BR",
              urls: ["https://iptv-org.github.io/iptv/countries/br.m3u",
                     "https://raw.githubusercontent.com/iptv-org/iptv/master/streams/br.m3u"]),
        .init(id: "iptv-org-us", title: "iptv-org · EUA", flag: "🇺🇸", country: "US",
              urls: ["https://iptv-org.github.io/iptv/countries/us.m3u",
                     "https://raw.githubusercontent.com/iptv-org/iptv/master/streams/us.m3u"]),
        .init(id: "iptv-org-movies", title: "iptv-org · canais de filmes do mundo", flag: "🌎", country: "*",
              urls: ["https://iptv-org.github.io/iptv/categories/movies.m3u"]),
        .init(id: "iptv-org-series", title: "iptv-org · canais de séries do mundo", flag: "🌎", country: "*",
              urls: ["https://iptv-org.github.io/iptv/categories/series.m3u"]),
    ]

    /// Country of an entry: fixed for country lists, from the tvg-id suffix (.fr, .mx…) for world lists.
    func countryCode(for tvgID: String?) -> String {
        guard country == "*" else { return country }
        let base = (tvgID ?? "").components(separatedBy: "@")[0]
        if let dot = base.lastIndex(of: "."), base.distance(from: dot, to: base.endIndex) == 3 {
            return String(base[base.index(after: dot)...]).uppercased()
        }
        return "INT"
    }

    /// Official free Brazilian platforms — opened in the browser (no public list to integrate).
    static let brazilLinks: [(String, String)] = [
        ("Tela Brasil (MinC, login gov.br)", "https://www.gov.br/pt-br/servicos/assistir-a-obras-audiovisuais-brasileiras-na-plataforma-tela-brasil"),
        ("Libreflix", "https://libreflix.org"),
        ("Itaú Cultural Play", "https://www.itauculturalplay.com.br/"),
        ("Spcine Play", "https://www.spcineplay.com.br/"),
    ]
    /// Content types (categories + adult flag) — iptv-org/database
    static let database = "https://raw.githubusercontent.com/iptv-org/database/master/data/channels.csv"
    /// US guide listed in iptv-org/epg GUIDES.md (Brazil guide comes from your GitHub Actions feed)
    static let epgDefault = ["https://epg.kanya.io/us/guide.xml.gz"]

    static let playlistID = UUID(uuidString: "F7EE7000-0000-4000-8000-000000000001")!
    static let playlistName = "Greedy grátis · Brasil + EUA"
}

// 📘 Classifier: mesma lógica da classify() do Python — banco do iptv-org → group-title → palavras-chave.
// 📘 loadDatabase() baixa o channels.csv; parseCSV() lê o CSV; classify() devolve tipo, tipos e se é adulto.
enum Classifier {
    /// iptv-org category id -> label, in priority order
    static let types: [(String, String)] = [
        ("movies", "Filmes"), ("series", "Séries"), ("kids", "Infantil"), ("animation", "Animação"),
        ("sports", "Esportes"), ("news", "Notícias"), ("documentary", "Documentários"), ("music", "Música"),
        ("religious", "Religioso"), ("classic", "Clássicos"), ("comedy", "Comédia"), ("entertainment", "Entretenimento"),
        ("cooking", "Culinária"), ("lifestyle", "Estilo de vida"), ("education", "Educação"), ("science", "Ciência"),
        ("travel", "Viagem"), ("culture", "Cultura"), ("business", "Negócios"), ("shop", "Compras"),
        ("weather", "Clima"), ("family", "Família"), ("public", "Público"), ("legislative", "Legislativo"),
        ("outdoor", "Ar livre"), ("relax", "Relax"), ("auto", "Automóveis"), ("woman", "Feminino"),
        ("interactive", "Interativo"), ("general", "Geral"),
    ]
    static let order: [String] = types.map(\.1)
    private static let label = Dictionary(uniqueKeysWithValues: types)
    private static let keywords: [(String, String)] = [
        ("movies", #"movie|filme|cine|film\b"#), ("series", #"series|séries|sitcom"#), ("kids", #"kids|infantil|cartoon|criança"#),
        ("sports", #"sport|esporte|futebol|soccer|nfl|nba"#), ("news", #"news|notícia|noticia|jornal|cnn|cbsn"#),
        ("music", #"music|música|musica|mtv|hits\b|radio"#),
        ("religious", #"gospel|church|igreja|católic|catolic|jesus|canção nova|rede vida|evang|bible|bíblia"#),
        ("documentary", #"document|history|discovery"#), ("weather", #"weather|tempo\b"#), ("shop", #"shop|compras"#),
    ]

    struct Info { let cats: [String]; let nsfw: Bool }

    static func loadDatabase() async -> [String: Info] {
        guard let text = try? await PublicFeed.get(PublicSource.database) else { return [:] }
        return await Task.detached(priority: .utility) { parseCSV(text) }.value
    }

    /// Minimal CSV reader (quoted fields) — keeps id, categories, is_nsfw.
    nonisolated static func parseCSV(_ text: String) -> [String: Info] {
        var rows: [[String]] = [], row: [String] = [], field: [UInt8] = [], quoted = false
        let bytes = Array(text.utf8); var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if quoted {
                if b == 34 { if i + 1 < bytes.count && bytes[i + 1] == 34 { field.append(34); i += 1 } else { quoted = false } }
                else { field.append(b) }
            } else if b == 34 { quoted = true }
            else if b == 44 { row.append(String(decoding: field, as: UTF8.self)); field = [] }
            else if b == 10 { row.append(String(decoding: field, as: UTF8.self)); field = []; rows.append(row); row = [] }
            else if b != 13 { field.append(b) }
            i += 1
        }
        guard let head = rows.first, let iI = head.firstIndex(of: "id"),
              let iC = head.firstIndex(of: "categories"), let iN = head.firstIndex(of: "is_nsfw") else { return [:] }
        var db: [String: Info] = [:]
        for r in rows.dropFirst() where r.count > max(iI, iC, iN) {
            db[r[iI].lowercased()] = Info(cats: r[iC].split(separator: ";").map(String.init), nsfw: r[iN].uppercased() == "TRUE")
        }
        return db
    }

    static func classify(name: String, tvgID: String?, group: String?, db: [String: Info]) -> (type: String, types: [String], nsfw: Bool) {
        let info = db[M3UParser.baseID(tvgID)]
        var cats = info?.cats ?? []
        if cats.isEmpty, let g = group {
            cats = g.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                .filter { label[$0] != nil || $0 == "xxx" }
        }
        if cats.isEmpty {
            cats = [keywords.first { name.range(of: $0.1, options: [.regularExpression, .caseInsensitive]) != nil }?.0 ?? "general"]
        }
        let nsfw = (info?.nsfw ?? false) || cats.contains("xxx")
        let primary = types.first { cats.contains($0.0) }?.1 ?? "Geral"
        return (primary, cats.compactMap { label[$0] }, nsfw)
    }
}

// 📘 LinkState / LinkReport: resultado do teste de link (ok, geo, fora, desconhecido) e o resumo mostrado em Listas.
enum LinkState: String, Codable, Sendable { case ok, geo, off, bad }

struct LinkReport: Codable {
    var total = 0, ok = 0, geo = 0, off = 0, bad = 0, duplicates = 0, adult = 0
    var at = Date()
}

// 📘 PublicFeed: baixa e junta as listas públicas. get() baixa texto; download() tenta os links de uma fonte;
// 📘 merge() junta, tira adulto e duplicados e classifica; probe() testa um link. O FILTRO LEGAL não fica aqui
// 📘 (está só na rotina do GitHub, por decisão do Fred).
enum PublicFeed {
    static let pageHosts = ["youtube.com", "youtu.be", "twitch.tv", "dailymotion.com", "facebook.com"]

    static func get(_ s: String) async throws -> String {
        guard let url = URL(string: s) else { throw URLError(.badURL) }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        req.setValue("GreedyIPTV/1.0", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw URLError(.badServerResponse) }
        return String(decoding: data, as: UTF8.self)
    }

    static func download(_ s: PublicSource) async -> String? {
        for u in s.urls { if let t = try? await get(u), t.contains("#EXTINF") { return t } }
        return nil
    }

    /// Merge: drop web-page links and adult channels, classify by type, de-duplicate,
    /// write group-title = type, tvg-country, tvg-categories, tvg-id.
    struct MergeResult: Sendable { let text: String; let duplicates: Int; let invalid: Int; let adult: Int }

    static func merge(_ lists: [(PublicSource, String)], db: [String: Classifier.Info]) -> MergeResult {
        var dup = 0, invalid = 0, adult = 0
        struct Item { let line: String; let opts: [String]; let country: String; let type: String; let name: String }
        var items: [Item] = [], seenURL = Set<String>(), seenID = Set<String>()
        for (src, text) in lists {
            var info: String?, opts: [String] = []
            for raw in text.components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("#EXTINF") { info = line; opts = [] }
                else if line.hasPrefix("#EXTVLCOPT") { opts.append(line) }
                else if !line.isEmpty, !line.hasPrefix("#"), let inf = info {
                    info = nil
                    let low = line.lowercased()
                    if pageHosts.contains(where: low.contains) { continue }
                    guard let u = URL(string: line), u.host != nil, ["http", "https", "rtmp", "rtsp"].contains(u.scheme ?? "") else { invalid += 1; continue }
                    let a = M3UParser.attributes(in: inf)
                    var name = M3UParser.displayName(in: inf) ?? a["tvg-name"] ?? "Canal"
                    let geo = name.contains("Ⓖ") || name.contains("[Geo-blocked]")
                    let partTime = name.contains("[Not 24/7]")
                    for t in ["Ⓖ", "Ⓢ", "Ⓨ", "[Geo-blocked]", "[Not 24/7]"] { name = name.replacingOccurrences(of: t, with: "") }
                    name = name.replacingOccurrences(of: #"\s*\((\d{3,4}p|SD|HD)\)$"#, with: "", options: .regularExpression)
                        .trimmingCharacters(in: .whitespaces)
                    let c = Classifier.classify(name: name, tvgID: a["tvg-id"], group: a["group-title"], db: db)
                    if c.nsfw { adult += 1; continue }
                    guard seenURL.insert(low.components(separatedBy: "?")[0]).inserted else { dup += 1; continue }
                    let base = M3UParser.baseID(a["tvg-id"])
                    let ctry = src.countryCode(for: a["tvg-id"])
                    guard seenID.insert(ctry + (base.isEmpty ? name.lowercased() : base)).inserted else { dup += 1; continue }
                    var tags: [String] = []
                    if let id = a["tvg-id"], !id.isEmpty { tags.append("tvg-id=\"\(id)\"") }
                    if let logo = a["tvg-logo"], !logo.isEmpty { tags.append("tvg-logo=\"\(logo)\"") }
                    tags += ["tvg-country=\"\(ctry)\"", "group-title=\"\(c.type)\""]
                    if c.types.count > 1 { tags.append("tvg-categories=\"\(c.types.joined(separator: ";"))\"") }
                    let ext = "#EXTINF:-1 \(tags.joined(separator: " ")),\(name)\(geo ? " [Geo-blocked]" : "")\(partTime ? " [Not 24/7]" : "")"
                    items.append(Item(line: line, opts: [ext] + opts, country: ctry, type: c.type, name: name))
                }
            }
        }
        let order = Classifier.order
        func rankCountry(_ c: String) -> Int { c == "BR" ? 0 : c == "US" ? 1 : 2 }
        items.sort {
            (rankCountry($0.country), order.firstIndex(of: $0.type) ?? 99, $0.name.lowercased())
                < (rankCountry($1.country), order.firstIndex(of: $1.type) ?? 99, $1.name.lowercased())
        }
        var out = ["#EXTM3U"]
        for it in items { out += it.opts; out.append(it.line) }
        return MergeResult(text: out.joined(separator: "\n") + "\n", duplicates: dup, invalid: invalid, adult: adult)
    }

    /// Link consistency: bad = invalid URL, geo = 401/403/451, off = no answer / 4xx-5xx / not a playlist, ok = answering.
    static func probe(_ s: String) async -> LinkState {
        guard let url = URL(string: s), url.host != nil, ["http", "https", "rtmp", "rtsp"].contains(url.scheme ?? "") else { return .bad }
        guard url.scheme == "http" || url.scheme == "https" else { return .ok }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.setValue("bytes=0-2047", forHTTPHeaderField: "Range")
        req.setValue("VLC/3.0.20 LibVLC/3.0.20", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let h = resp as? HTTPURLResponse else { return .ok }
            if [401, 403, 451].contains(h.statusCode) { return .geo }
            if !(200..<400).contains(h.statusCode) { return .off }
            if s.lowercased().contains(".m3u8"), !String(decoding: data.prefix(2048), as: UTF8.self).contains("#EXTM3U") { return .off }
            return .ok
        } catch { return .off }
    }
}

// Filtro de canais ilegais: fica só na rotina do GitHub (tools/greedy_refresh.py → legal_issue).
