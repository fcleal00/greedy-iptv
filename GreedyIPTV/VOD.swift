import Foundation

/// On-demand films and series — Internet Archive, only items marked public domain or Creative Commons,
/// adult subjects excluded. Catalog: advancedsearch API. Files: metadata API -> direct .mp4.
// 📘 IAItem: um filme/série/desenho/clipe sob demanda (título, ano, fonte, link direto, pôster).
struct IAItem: Identifiable, Codable, Hashable {
    let id: String            // Internet Archive identifier (or "loc:…" for Library of Congress)
    let title: String
    let year: Int
    let downloads: Int
    let kind: String          // "filmes" | "series"
    var source: String? = nil // nil/"ia" = Internet Archive, "wd" = WikiFlix (Wikidata), "loc" = Library of Congress
    var directURL: String? = nil
    var poster: String? = nil
    var subtitle: String? = nil   // clipes: artista · licença
    var eps: [IAVideo]? = nil     // séries organizadas pelo organizar.py: episódios já listados (sem consultar o Archive)
    var genre: String? = nil      // gêneros gravados pelo TMDB (tvg-genre), ex.: "Comédia, Romance"
    var thumb: URL? { URL(string: poster ?? "https://archive.org/services/img/\(id)") }
    var favKey: String { (source == "loc" ? "" : "ia:") + id }
    var sourceLabel: String {
        switch source { case "repo": return "GitHub (organizado)"; case "wd": return "WikiFlix"; case "loc": return "Library of Congress"; case "commons": return "Wikimedia Commons"; default: return "Internet Archive" }
    }
}

// 📘 IAVideo: um arquivo de vídeo/episódio dentro de um item do Internet Archive.
struct IAVideo: Identifiable, Hashable, Codable {
    var id: String { url }
    let name: String
    let url: String
    let length: Double
}

// 📘 InternetArchive: busca filmes e séries em domínio público ou Creative Commons. query() monta a busca de cada
// 📘 aba (desenhos só até 2000); search() pede a lista; videos() escolhe os arquivos MP4 tocáveis.
enum InternetArchive {
    static let license = "(licenseurl:*publicdomain* OR licenseurl:*creativecommons*)"
    static let safe = "NOT subject:(sex OR erotic OR erotica OR adult OR nudity OR nudist OR sexploitation OR exploitation) AND NOT title:(sex OR nude OR erotic)"

    static let cartoonMaxYear = 2000
    static func query(_ kind: String) -> String {
        switch kind {
        case "series": return "collection:(classic_tv) AND mediatype:movies AND \(license) AND \(safe)"
        case "desenhos": return "collection:(classic_cartoons) AND mediatype:movies AND \(license) AND \(safe) AND NOT year:[\(cartoonMaxYear + 1) TO 9999]"
        default: return "collection:(feature_films) AND mediatype:movies AND \(license) AND \(safe)"
        }
    }

    static func search(_ kind: String, title: String? = nil, rows: Int = 400) async throws -> [IAItem] {
        var q = query(kind)
        if let t = title?.replacingOccurrences(of: #"[():"\\]"#, with: " ", options: .regularExpression), !t.isEmpty { q += " AND title:(\(t))" }
        var c = URLComponents(string: "https://archive.org/advancedsearch.php")!
        c.queryItems = [.init(name: "q", value: q)]
            + ["identifier", "title", "year", "downloads"].map { URLQueryItem(name: "fl[]", value: $0) }
            + [.init(name: "rows", value: String(rows)), .init(name: "output", value: "json"), .init(name: "sort[]", value: "downloads desc")]
        let (data, _) = try await URLSession.shared.data(from: c.url!)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let docs = ((json?["response"] as? [String: Any])?["docs"] as? [[String: Any]]) ?? []
        return docs.compactMap { d in
            guard let id = d["identifier"] as? String else { return nil }
            let title = (d["title"] as? String) ?? (d["title"] as? [String])?.first ?? id
            let year = Int(String(describing: d["year"] ?? "").prefix(4)) ?? 0
            return IAItem(id: id, title: title.trimmingCharacters(in: .whitespaces), year: year,
                          downloads: (d["downloads"] as? Int) ?? 0, kind: kind)
        }
    }

    /// One entry per original video, using the best .mp4 available (h.264 first).
    static func videos(_ id: String) async throws -> [IAVideo] {
        let enc = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let (data, _) = try await URLSession.shared.data(from: URL(string: "https://archive.org/metadata/\(enc)")!)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let files = (json?["files"] as? [[String: Any]]) ?? []
        let pref = ["h.264", "h.264 IA", "MPEG4", "512Kb MPEG4"]
        var best: [String: (file: [String: Any], rank: Int)] = [:]
        for f in files {
            guard let name = f["name"] as? String, name.lowercased().hasSuffix(".mp4") else { continue }
            let key = (f["source"] as? String) == "derivative" ? ((f["original"] as? String) ?? name) : name
            let rank = pref.firstIndex(of: (f["format"] as? String) ?? "") ?? 9
            if let old = best[key], old.rank <= rank { continue }
            best[key] = (f, rank)
        }
        return best.map { entry -> IAVideo in
            let f = entry.value.file
            let name = f["name"] as? String ?? ""
            let path = name.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
            let title = ((f["title"] as? String) ?? (entry.key as NSString).deletingPathExtension).replacingOccurrences(of: "_", with: " ")
            return IAVideo(name: title, url: "https://archive.org/download/\(enc)/\(path)",
                           length: Double(String(describing: f["length"] ?? "")) ?? 0)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// WikiFlix data: public-domain films on Wikidata that have a video. On iPhone only the ones with an
/// Internet Archive copy are used (AVPlayer can't play the WebM files hosted on Wikimedia Commons).
// 📘 WikiFlix.films(): filmes de domínio público catalogados no Wikidata (com vídeo no Commons ou no Archive).
enum WikiFlix {
    static let sparql = """
    SELECT ?film (SAMPLE(?pt) AS ?ptl) (SAMPLE(?en) AS ?enl) (MIN(YEAR(?d)) AS ?year) (SAMPLE(?ia) AS ?a) WHERE {
     ?film wdt:P31 wd:Q11424; wdt:P6216 wd:Q19652; wdt:P724 ?ia.
     FILTER NOT EXISTS {?film wdt:P136 wd:Q185529}
     OPTIONAL{?film wdt:P577 ?d}
     OPTIONAL{?film rdfs:label ?pt FILTER(LANG(?pt)="pt")}
     OPTIONAL{?film rdfs:label ?en FILTER(LANG(?en)="en")}
    } GROUP BY ?film
    """

    static func films(excluding have: Set<String>) async -> [IAItem] {
        var c = URLComponents(string: "https://query.wikidata.org/sparql")!
        c.queryItems = [.init(name: "format", value: "json"), .init(name: "query", value: sparql)]
        var req = URLRequest(url: c.url!, timeoutInterval: 60)
        req.setValue("application/sparql-results+json", forHTTPHeaderField: "Accept")
        req.setValue("GreedyIPTV/1.0 (personal player)", forHTTPHeaderField: "User-Agent")
        guard let res = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: res.0) as? [String: Any],
              let rows = (json["results"] as? [String: Any])?["bindings"] as? [[String: [String: String]]] else { return [] }
        return rows.compactMap { b in
            guard let ia = b["a"]?["value"], !have.contains(ia) else { return nil }
            let title = b["ptl"]?["value"] ?? b["enl"]?["value"] ?? ia
            return IAItem(id: ia, title: title, year: Int(b["year"]?["value"] ?? "") ?? 0, downloads: 0, kind: "filmes", source: "wd")
        }
    }
}

/// Library of Congress — National Screening Room. Only items offered as MP4 download
/// (the Library makes downloadable the titles it believes are in the public domain).
// 📘 LibraryOfCongress.films(): filmes de domínio público da Biblioteca do Congresso dos EUA.
enum LibraryOfCongress {
    static func films(pages: Int = 6) async -> [IAItem] {
        var out: [IAItem] = []
        for p in 1...pages {
            guard let url = URL(string: "https://www.loc.gov/collections/national-screening-room/?fo=json&c=150&sp=\(p)&at=results,pagination"),
                  let page = try? await URLSession.shared.data(from: url),
                  let json = try? JSONSerialization.jsonObject(with: page.0) as? [String: Any] else { break }
            for it in (json["results"] as? [[String: Any]]) ?? [] {
                guard let res = (it["resources"] as? [[String: Any]])?.first, let video = res["video"] as? String else { continue }
                let id = (it["id"] as? String) ?? video
                let year = Int(String(describing: it["date"] ?? "").prefix(4)) ?? 0
                out.append(IAItem(id: "loc:" + id, title: ((it["title"] as? String) ?? "Sem título").trimmingCharacters(in: .whitespaces),
                                  year: year, downloads: 0, kind: "filmes", source: "loc", directURL: video,
                                  poster: (res["poster"] as? String) ?? (res["image"] as? String)))
            }
            if ((json["pagination"] as? [String: Any])?["next"] as? String) == nil { break }
        }
        return out
    }
}

/// Desenhos (até 2000): animação em domínio público com vídeo no Wikidata (WikiFlix).
// 📘 WikiCartoons.items(): desenhos animados de domínio público no Wikidata, só até o ano 2000.
enum WikiCartoons {
    static let sparql = """
    SELECT ?film (SAMPLE(?pt) AS ?ptl) (SAMPLE(?en) AS ?enl) (MIN(YEAR(?d)) AS ?year) (SAMPLE(?video) AS ?v) (SAMPLE(?ia) AS ?a) WHERE {
     { ?film wdt:P31 wd:Q202866 } UNION { ?film wdt:P31 wd:Q11424; wdt:P136 wd:Q202866 } UNION { ?film wdt:P31 wd:Q17517379 }
     ?film wdt:P6216 wd:Q19652.
     OPTIONAL{?film wdt:P10 ?video} OPTIONAL{?film wdt:P724 ?ia}
     FILTER(BOUND(?video)||BOUND(?ia))
     OPTIONAL{?film wdt:P577 ?d}
     OPTIONAL{?film rdfs:label ?pt FILTER(LANG(?pt)="pt")}
     OPTIONAL{?film rdfs:label ?en FILTER(LANG(?en)="en")}
    } GROUP BY ?film
    """
    static func items(excluding have: Set<String>) async -> [IAItem] {
        var c = URLComponents(string: "https://query.wikidata.org/sparql")!
        c.queryItems = [.init(name: "format", value: "json"), .init(name: "query", value: sparql)]
        var req = URLRequest(url: c.url!, timeoutInterval: 60)
        req.setValue("application/sparql-results+json", forHTTPHeaderField: "Accept")
        req.setValue("GreedyIPTV/1.0 (personal player)", forHTTPHeaderField: "User-Agent")
        guard let res = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: res.0) as? [String: Any],
              let rows = (json["results"] as? [String: Any])?["bindings"] as? [[String: [String: String]]] else { return [] }
        return rows.compactMap { b in
            let year = Int(b["year"]?["value"] ?? "") ?? 0
            guard year <= InternetArchive.cartoonMaxYear else { return nil }
            let q = (b["film"]?["value"] ?? "").components(separatedBy: "/").last ?? ""
            let title = b["ptl"]?["value"] ?? b["enl"]?["value"] ?? q
            if let ia = b["a"]?["value"] {
                guard !have.contains(ia) else { return nil }
                return IAItem(id: ia, title: title, year: year, downloads: 0, kind: "desenhos", source: "wd")
            }
            guard let v = b["v"]?["value"]?.replacingOccurrences(of: "http://", with: "https://") else { return nil }
            return IAItem(id: "wd:" + q, title: title, year: year, downloads: 0, kind: "desenhos", source: "wd",
                          directURL: v, poster: v + "?width=240")
        }
    }
}

/// Wikimedia Commons: clipes (Category:Music_videos, licenças livres revisadas) e conversão para MP4/MOV,
/// porque o iPhone não toca os arquivos WebM originais.
// 📘 Commons: clipes musicais com licença livre do Wikimedia Commons. musicVideos() lista; playable() troca o .webm
// 📘 pela versão .mov/.mp4 que o iPhone toca; strip() limpa HTML dos textos de licença/artista.
enum Commons {
    static let api = "https://commons.wikimedia.org/w/api.php"

    static func musicVideos(pages: Int = 4) async -> [IAItem] {
        var out: [IAItem] = [], cont: [String: String] = [:]
        for _ in 0..<pages {
            var c = URLComponents(string: api)!
            c.queryItems = ["action": "query", "generator": "categorymembers", "gcmtitle": "Category:Music_videos", "gcmtype": "file",
                            "gcmlimit": "200", "prop": "videoinfo", "viprop": "url|derivatives|mediatype|extmetadata", "viurlwidth": "240",
                            "viextmetadatafilter": "LicenseShortName|Artist|ObjectName|DateTimeOriginal", "format": "json"]
                .merging(cont) { $1 }.map { URLQueryItem(name: $0.key, value: $0.value) }
            guard let res = try? await URLSession.shared.data(from: c.url!),
                  let json = try? JSONSerialization.jsonObject(with: res.0) as? [String: Any] else { break }
            for page in ((json["query"] as? [String: Any])?["pages"] as? [String: [String: Any]] ?? [:]).values {
                guard let vi = (page["videoinfo"] as? [[String: Any]])?.first, (vi["mediatype"] as? String) == "VIDEO",
                      let id = page["pageid"] as? Int else { continue }
                let md = vi["extmetadata"] as? [String: [String: Any]] ?? [:]
                func meta(_ k: String) -> String { strip(md[k]?["value"] as? String ?? "") }
                let mp4 = ((vi["derivatives"] as? [[String: Any]]) ?? []).first { (($0["type"] as? String) ?? "").contains("quicktime") || (($0["type"] as? String) ?? "").contains("mp4") }?["src"] as? String
                guard let playable = mp4 else { continue }   // iPhone needs MP4/MOV
                let title = meta("ObjectName").isEmpty ? ((page["title"] as? String) ?? "").replacingOccurrences(of: "File:", with: "") : meta("ObjectName")
                let dto = meta("DateTimeOriginal")
                let year = dto.range(of: #"\b(19|20)\d{2}\b"#, options: .regularExpression).flatMap { Int(dto[$0]) } ?? 0
                out.append(IAItem(id: "cm:\(id)", title: title, year: year, downloads: 0, kind: "clipes", source: "commons",
                                  directURL: playable, poster: vi["thumburl"] as? String,
                                  subtitle: [String(meta("Artist").prefix(60)), meta("LicenseShortName")].filter { !$0.isEmpty }.joined(separator: " · ")))
            }
            guard let next = json["continue"] as? [String: String] else { break }
            cont = next
        }
        return out
    }

    /// For a Commons WebM/OGV file, returns its MP4/MOV transcode (playable by AVPlayer).
    static func playable(_ fileURL: String) async -> String? {
        let name: String
        if let r = fileURL.range(of: "Special:FilePath/") { name = String(fileURL[r.upperBound...]).components(separatedBy: "?")[0].removingPercentEncoding ?? "" }
        else { name = (fileURL.components(separatedBy: "?")[0] as NSString).lastPathComponent.removingPercentEncoding ?? "" }
        var c = URLComponents(string: api)!
        c.queryItems = [.init(name: "action", value: "query"), .init(name: "titles", value: "File:" + name),
                        .init(name: "prop", value: "videoinfo"), .init(name: "viprop", value: "derivatives"), .init(name: "format", value: "json")]
        guard let res = try? await URLSession.shared.data(from: c.url!),
              let json = try? JSONSerialization.jsonObject(with: res.0) as? [String: Any],
              let page = ((json["query"] as? [String: Any])?["pages"] as? [String: [String: Any]])?.values.first,
              let ders = ((page["videoinfo"] as? [[String: Any]])?.first?["derivatives"] as? [[String: Any]]) else { return nil }
        return ders.first { (($0["type"] as? String) ?? "").contains("quicktime") || (($0["type"] as? String) ?? "").contains("mp4") }?["src"] as? String
    }

    static func strip(_ s: String) -> String {
        s.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
         .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"")
         .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }
}
