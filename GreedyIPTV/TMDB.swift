import Foundation
import Security
import SwiftUI

/// TMDB — metadata only (posters, synopsis, rating, cast, trailer) and "where to watch" (JustWatch).
/// TMDB has no video. The user's own key is kept in the iPhone Keychain.
// 📘 TMDB: integração com o The Movie Database — SÓ metadados (pôster, sinopse, elenco, trailer) e "onde assistir"
// 📘 legal (dados JustWatch). Nunca fornece vídeo. A chave fica no Keychain do iPhone.
enum TMDB {
    static let notice = "Este produto usa a API do TMDB, mas não é endossado nem certificado pelo TMDB. (This product uses the TMDB API but is not endorsed or certified by TMDB.) Dados de onde assistir: JustWatch."
    static let img = "https://image.tmdb.org/t/p/"

    // MARK: key in Keychain
    static var key: String {
        get {
            var out: AnyObject?
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "greedy.tmdb",
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
            return String(decoding: d, as: UTF8.self)
        }
        set {
            let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "greedy.tmdb"]
            SecItemDelete(base as CFDictionary)
            guard !newValue.isEmpty else { return }
            var add = base; add[kSecValueData as String] = Data(newValue.utf8)
            SecItemAdd(add as CFDictionary, nil)
        }
    }
    static var lang: String { UserDefaults.standard.string(forKey: "greedy.tmdb.lang") ?? "pt-BR" }
    static var region: String { UserDefaults.standard.string(forKey: "greedy.tmdb.region") ?? "BR" }
    static var enabled: Bool { !key.isEmpty }
    /// The user's own streaming services (TMDB provider ids) — highlighted and used as a filter.
    static var mine: [Int] {
        get { UserDefaults.standard.array(forKey: "greedy.tmdb.mine") as? [Int] ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "greedy.tmdb.mine") }
    }

    // MARK: Legal sources — watch providers (data from JustWatch)
    // 📘 ProviderInfo / providers(type): lista de serviços de streaming do país (Netflix, Pluto, NPO...) para os filtros.
    struct ProviderInfo: Identifiable, Hashable { let id: Int; let name: String; let logo: String?; let priority: Int }
    static let monetization: [(String, String)] = [("all", "Todos os tipos"), ("free", "Grátis"), ("ads", "Grátis com anúncios"),
                                                   ("flatrate", "Assinatura"), ("rent", "Aluguel"), ("buy", "Compra")]
    nonisolated(unsafe) private static var providerCache: [String: [ProviderInfo]] = [:]

    static func providers(_ type: String) async -> [ProviderInfo] {
        let k = type + region + lang
        if let c = providerCache[k] { return c }
        let res = (try? await get("watch/providers/\(type)", ["watch_region": region]))?["results"] as? [[String: Any]] ?? []
        let list = res.compactMap { p -> ProviderInfo? in
            guard let id = p["provider_id"] as? Int else { return nil }
            let pri = ((p["display_priorities"] as? [String: Any])?[region] as? Int) ?? (p["display_priority"] as? Int) ?? 999
            return ProviderInfo(id: id, name: (p["provider_name"] as? String) ?? "", logo: p["logo_path"] as? String, priority: pri)
        }.sorted { $0.priority < $1.priority }
        if !list.isEmpty { providerCache[k] = list }
        return list
    }

    // 📘 get(path, params): chamada genérica à API do TMDB (aceita chave v3 ou token v4). Base de todas as outras.
    static func get(_ path: String, _ params: [String: String] = [:]) async throws -> [String: Any] {
        let k = key
        guard !k.isEmpty else { throw URLError(.userAuthenticationRequired) }
        let v4 = k.hasPrefix("eyJ")
        var c = URLComponents(string: "https://api.themoviedb.org/3/" + path)!
        var items = [URLQueryItem(name: "language", value: lang)] + params.map { URLQueryItem(name: $0.key, value: $0.value) }
        if !v4 { items.append(.init(name: "api_key", value: k)) }
        c.queryItems = items
        var req = URLRequest(url: c.url!, timeoutInterval: 30)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if v4 { req.setValue("Bearer " + k, forHTTPHeaderField: "Authorization") }
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 {
            throw NSError(domain: "TMDB", code: h.statusCode, userInfo: [NSLocalizedDescriptionKey: "TMDB respondeu \(h.statusCode)"])
        }
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    // 📘 Ref / cleanTitle / find / findMulti: acham o título certo no TMDB a partir do nome e ano (com cache).
    struct Ref: Hashable, Identifiable {
        let type: String
        let tmdbID: Int
        init(type: String, id: Int) { self.type = type; self.tmdbID = id }
        var id: String { "\(type)\(tmdbID)" }
    }

    static func cleanTitle(_ s: String) -> String {
        s.replacingOccurrences(of: #"\(\d{4}\)|\[[^\]]*\]"#, with: "", options: .regularExpression)
         .replacingOccurrences(of: #"(?i)\b(colori[sz]ed|restored|full movie|1080p|720p|hd)\b"#, with: "", options: .regularExpression)
         .replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// Finds the TMDB entry for a title (cached).
    static func find(title: String, year: Int, type: String, cacheKey: String) async -> Ref? {
        let cache = UserDefaults.standard.dictionary(forKey: "greedy.tmdb.match") as? [String: String] ?? [:]
        if let hit = cache[cacheKey] {
            let p = hit.split(separator: ":"); return p.count == 2 ? Ref(type: String(p[0]), id: Int(p[1]) ?? 0) : nil
        }
        var params = ["query": cleanTitle(title), "include_adult": "false"]
        let yk = type == "tv" ? "first_air_date_year" : "year"
        if year > 0 { params[yk] = String(year) }
        var res = (try? await get("search/\(type)", params))?["results"] as? [[String: Any]] ?? []
        if res.isEmpty, year > 0 { params[yk] = nil; res = (try? await get("search/\(type)", params))?["results"] as? [[String: Any]] ?? [] }
        let ref = (res.first?["id"] as? Int).map { Ref(type: type, id: $0) }
        var c2 = cache; c2[cacheKey] = ref.map { "\($0.type):\($0.tmdbID)" } ?? ""
        UserDefaults.standard.set(c2, forKey: "greedy.tmdb.match")
        return ref
    }

    static func findMulti(_ title: String) async -> Ref? {
        let res = (try? await get("search/multi", ["query": cleanTitle(title), "include_adult": "false"]))?["results"] as? [[String: Any]] ?? []
        guard let r = res.first(where: { ["movie", "tv"].contains($0["media_type"] as? String ?? "") }),
              let t = r["media_type"] as? String, let id = r["id"] as? Int else { return nil }
        return Ref(type: t, id: id)
    }

    // 📘 Item / list(...): listas do Descobrir (em alta, populares, por serviço, grátis/com anúncios).
    struct Item: Identifiable, Hashable {
        let ref: Ref; let title: String; let original: String; let year: Int; let poster: String?; let vote: Double
        var badge: ProviderInfo? = nil
        var monLabel: String? = nil
        var id: String { ref.id }
    }

    /// Discover lists: trending, free with ads in the region, popular, top rated — or a search.
    static func list(_ kind: String, list: String, query: String?, provider: String = "all", mon: String = "all") async throws -> [Item] {
        let t = kind == "series" ? "tv" : "movie"
        let filtered = query?.isEmpty != false && (provider != "all" || mon != "all")
        let (path, params): (String, [String: String]) = {
            if let q = query, !q.isEmpty { return ("search/\(t)", ["query": q, "include_adult": "false"]) }
            if filtered {
                var p = ["watch_region": region, "sort_by": list == "top" ? "vote_average.desc" : "popularity.desc",
                         "with_watch_monetization_types": mon == "all" ? (list == "free" ? "free|ads" : "flatrate|free|ads|rent|buy") : mon]
                if list == "top" { p["vote_count.gte"] = "200" }
                let ids = provider == "mine" ? mine.map(String.init) : provider == "all" ? [] : [provider]
                if !ids.isEmpty { p["with_watch_providers"] = ids.joined(separator: "|") }
                return ("discover/\(t)", p)
            }
            switch list {
            case "free": return ("discover/\(t)", ["watch_region": region, "with_watch_monetization_types": "free|ads", "sort_by": "popularity.desc"])
            case "popular": return ("\(t)/popular", ["region": region])
            case "top": return ("\(t)/top_rated", ["region": region])
            default: return ("trending/\(t)/week", [:])
            }
        }()
        var badge: ProviderInfo? = nil
        if filtered, !["all", "mine"].contains(provider) {
            let all = await providers(t)
            badge = all.first(where: { String($0.id) == provider })
        }
        let monLabel: String? = filtered && mon != "all" ? monetization.first(where: { $0.0 == mon })?.1 : nil
        var seen = Set<Int>(), out: [Item] = []
        for page in 1...2 {
            var p = params; p["page"] = String(page)
            for r in (try await get(path, p))["results"] as? [[String: Any]] ?? [] {
                guard let id = r["id"] as? Int, seen.insert(id).inserted, (r["adult"] as? Bool) != true else { continue }
                let date = (r["release_date"] as? String) ?? (r["first_air_date"] as? String) ?? ""
                out.append(Item(ref: Ref(type: t, id: id), title: (r["title"] as? String) ?? (r["name"] as? String) ?? "",
                                original: (r["original_title"] as? String) ?? (r["original_name"] as? String) ?? "",
                                year: Int(date.prefix(4)) ?? 0, poster: r["poster_path"] as? String, vote: (r["vote_average"] as? Double) ?? 0,
                                badge: badge, monLabel: monLabel))
            }
            if query != nil { break }
        }
        return out
    }

    // 📘 Provider / ProviderGroup / Detail / detail(r): detalhe de um título e onde assistir, agrupado por tipo
    // 📘 (assinatura, grátis, com anúncios, aluguel, compra). isMine marca os seus serviços.
    struct Provider: Hashable { let id: Int; let name: String; let logo: String?; var isMine: Bool { TMDB.mine.contains(id) } }
    struct ProviderGroup: Identifiable { let label: String; let items: [Provider]; var id: String { label } }

    struct Detail {
        var title = "", original = "", year = 0, meta = "", vote = 0.0, votes = 0, tagline = "", overview = ""
        var poster: String?, backdrop: String?, directors: [String] = [], cast: [String] = [], trailer: String?
        var providers: [ProviderGroup] = [], watchLink: String?
        var onMyServices: Bool { providers.filter { ["Grátis", "Grátis com anúncios", "Assinatura"].contains($0.label) }.contains { $0.items.contains { $0.isMine } } }
    }

    static func detail(_ r: Ref) async throws -> Detail {
        let j = try await get("\(r.type)/\(r.tmdbID)", ["append_to_response": "credits,videos,watch/providers",
                                                     "include_video_language": "\(lang.prefix(2)),en,null"])
        var d = Detail()
        d.title = (j["title"] as? String) ?? (j["name"] as? String) ?? ""
        d.original = (j["original_title"] as? String) ?? (j["original_name"] as? String) ?? ""
        d.year = Int(((j["release_date"] as? String) ?? (j["first_air_date"] as? String) ?? "").prefix(4)) ?? 0
        let genres = ((j["genres"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }.joined(separator: ", ")
        let length = r.type == "tv" ? ((j["number_of_seasons"] as? Int).map { "\($0) temporada(s)" } ?? "") : ((j["runtime"] as? Int).map { "\($0) min" } ?? "")
        d.meta = [d.year > 0 ? String(d.year) : "", length, genres].filter { !$0.isEmpty }.joined(separator: " · ")
        d.vote = (j["vote_average"] as? Double) ?? 0; d.votes = (j["vote_count"] as? Int) ?? 0
        d.tagline = (j["tagline"] as? String) ?? ""; d.overview = (j["overview"] as? String) ?? ""
        d.poster = j["poster_path"] as? String; d.backdrop = j["backdrop_path"] as? String
        let credits = j["credits"] as? [String: Any] ?? [:]
        d.directors = ((credits["crew"] as? [[String: Any]]) ?? []).filter { ($0["job"] as? String) == "Director" }.compactMap { $0["name"] as? String }
        d.cast = ((credits["cast"] as? [[String: Any]]) ?? []).prefix(8).compactMap { $0["name"] as? String }
        let vids = ((j["videos"] as? [String: Any])?["results"] as? [[String: Any]]) ?? []
        d.trailer = (vids.first { ($0["site"] as? String) == "YouTube" && ($0["type"] as? String) == "Trailer" } ?? vids.first { ($0["site"] as? String) == "YouTube" })?["key"] as? String
        if let wp = ((j["watch/providers"] as? [String: Any])?["results"] as? [String: Any])?[region] as? [String: Any] {
            d.watchLink = wp["link"] as? String
            for (k, label) in [("free", "Grátis"), ("ads", "Grátis com anúncios"), ("flatrate", "Assinatura"), ("rent", "Aluguel"), ("buy", "Compra")] {
                let ps = ((wp[k] as? [[String: Any]]) ?? []).map { Provider(id: ($0["provider_id"] as? Int) ?? 0, name: ($0["provider_name"] as? String) ?? "", logo: $0["logo_path"] as? String) }
                if !ps.isEmpty { d.providers.append(ProviderGroup(label: label, items: ps)) }
            }
        }
        return d
    }
}

/// Detail sheet with TMDB data. `play` = watch for free in Greedy (when available).
// 📘 TMDBDetailView: tela de detalhe — pôster, sinopse, elenco, trailer e "onde assistir" (abre o app oficial).
struct TMDBDetailView: View {
    let ref: TMDB.Ref
    var playLabel = "Assistir grátis"
    var play: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(AppStore.self) private var store
    @State private var d: TMDB.Detail?
    @State private var error: String?
    @State private var freeItem: IAItem?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let d {
                    VStack(alignment: .leading, spacing: 10) {
                        if let b = d.backdrop { AsyncImage(url: URL(string: TMDB.img + "w780" + b)) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                            .frame(height: 190).clipped() }
                        HStack(alignment: .top, spacing: 14) {
                            if let p = d.poster { AsyncImage(url: URL(string: TMDB.img + "w342" + p)) { $0.resizable().scaledToFit() } placeholder: { Color.secondary.opacity(0.1) }
                                .frame(width: 110).clipShape(RoundedRectangle(cornerRadius: 8)) }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(d.title).font(.title2.bold())
                                if !d.original.isEmpty, d.original != d.title { Text(d.original).font(.caption).foregroundStyle(.secondary) }
                                Text(d.meta).font(.caption).foregroundStyle(.secondary)
                                if d.votes > 0 { Text("★ \(d.vote, specifier: "%.1f")  (\(d.votes) votos)").font(.subheadline.bold()).foregroundStyle(.yellow) }
                            }
                        }
                        .padding(.horizontal)
                        if !d.tagline.isEmpty { Text(d.tagline).italic().foregroundStyle(.secondary).padding(.horizontal) }
                        Text(d.overview.isEmpty ? "Sem sinopse neste idioma." : d.overview).padding(.horizontal)
                        if !d.directors.isEmpty { (Text("Direção: ").bold() + Text(d.directors.joined(separator: ", "))).padding(.horizontal) }
                        if !d.cast.isEmpty { (Text("Elenco: ").bold() + Text(d.cast.joined(separator: ", "))).padding(.horizontal) }
                        HStack {
                            if let action = play ?? freeItem.map({ item in { _ = Task { if await store.playMovie(item) { store.presentPlayer = true } } } }) {
                                Button { dismiss(); action() } label: { Label(play != nil ? playLabel : "Assistir grátis no Greedy", systemImage: "play.fill") }
                                    .buttonStyle(.borderedProminent)
                            }
                            if let t = d.trailer, let u = URL(string: "https://www.youtube.com/watch?v=\(t)") { Link(destination: u) { Label("Trailer", systemImage: "film") }.buttonStyle(.bordered) }
                            if let u = URL(string: "https://www.themoviedb.org/\(ref.type)/\(ref.tmdbID)") { Link("TMDB", destination: u).buttonStyle(.bordered) }
                        }
                        .padding(.horizontal)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Onde assistir legalmente · \(TMDB.region)").font(.headline)
                            if d.onMyServices { Label("Disponível em um dos seus serviços", systemImage: "checkmark.seal.fill").font(.caption.bold()).foregroundStyle(.green) }
                            if d.providers.isEmpty { Text("Sem informação de onde assistir nesta região.").font(.caption).foregroundStyle(.secondary) }
                            ForEach(d.providers) { group in
                                Text(group.label).font(.caption.bold())
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack { ForEach(group.items, id: \.self) { p in
                                        HStack(spacing: 6) {
                                            if let l = p.logo { AsyncImage(url: URL(string: TMDB.img + "w45" + l)) { $0.resizable() } placeholder: { Color.clear }.frame(width: 22, height: 22).clipShape(RoundedRectangle(cornerRadius: 5)) }
                                            Text(p.name + (p.isMine ? " ✓" : "")).font(.caption)
                                        }
                                        .overlay(Capsule().stroke(p.isMine ? Color.green : .clear, lineWidth: 2))
                                        .padding(.horizontal, 8).padding(.vertical, 4).background(.quaternary, in: Capsule())
                                    } }
                                }
                            }
                            if let l = d.watchLink, let u = URL(string: l) { Link("Ver todas as opções", destination: u).font(.caption) }
                        }
                        .padding()
                        TMDBAttribution().padding(.horizontal).padding(.bottom)
                    }
                } else if let error {
                    ContentUnavailableView("TMDB indisponível", systemImage: "exclamationmark.triangle", description: Text(error))
                } else {
                    ProgressView("Carregando do TMDB…").padding(.top, 60)
                }
            }
            .toolbar { Button("Fechar") { dismiss() } }
            .task {
                do {
                    let det = try await TMDB.detail(ref); d = det
                    if play == nil { freeItem = store.freeInGreedy(title: det.title, year: det.year, type: ref.type) ?? store.freeInGreedy(title: det.original, year: det.year, type: ref.type) }
                } catch { self.error = error.localizedDescription }
            }
        }
        .presentationDetents([.large])
    }
}

// 📘 TMDBAttribution: aviso e logo obrigatórios pelos termos do TMDB e crédito ao JustWatch.
struct TMDBAttribution: View {
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("TMDB").font(.caption.weight(.heavy)).foregroundStyle(.white)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(LinearGradient(colors: [Color(red: 0.56, green: 0.81, blue: 0.63), Color(red: 0.004, green: 0.71, blue: 0.89)], startPoint: .leading, endPoint: .trailing), in: Capsule())
            Text(TMDB.notice).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// "Descobrir" list (TMDB) inside Filmes / Séries.
// 📘 DiscoverView: o modo Descobrir das abas Filmes/Séries — lista, serviço e tipo (grátis, assinatura...).
struct DiscoverView: View {
    let kind: String
    @Environment(AppStore.self) private var store
    @AppStorage("greedy.disc.list") private var list = "trending"
    @AppStorage("greedy.disc.prov") private var provider = "all"
    @AppStorage("greedy.disc.mon") private var mon = "all"
    @State private var providers: [TMDB.ProviderInfo] = []
    @State private var items: [TMDB.Item] = []
    @State private var query = ""
    @State private var submitted = ""
    @State private var error: String?
    @State private var picked: TMDB.Ref?

    var body: some View {
        Group {
            if !TMDB.enabled {
                ContentUnavailableView("Adicione sua chave do TMDB", systemImage: "key",
                                       description: Text("Em Listas → TMDB. A chave é gratuita para uso pessoal."))
            } else if let error {
                ContentUnavailableView("Erro do TMDB", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                List(items) { it in
                    Button { picked = it.ref } label: {
                        HStack(spacing: 12) {
                            AsyncImage(url: it.poster.flatMap { URL(string: TMDB.img + "w154" + $0) }) { $0.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.15) }
                                .frame(width: 54, height: 80).clipShape(RoundedRectangle(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(it.title).lineLimit(2)
                                HStack(spacing: 6) {
                                    if it.vote > 0 { Text("★ \(it.vote, specifier: "%.1f")").foregroundStyle(.yellow) }
                                    if it.year > 0 { Text(String(it.year)) }
                                    if let b = it.badge { Text(b.name) }
                                    if let m = it.monLabel { Text(m) }
                                    if store.freeInGreedy(title: it.title, year: it.year, type: it.ref.type) != nil
                                        || store.freeInGreedy(title: it.original, year: it.year, type: it.ref.type) != nil {
                                        Text("grátis no Greedy").foregroundStyle(.teal).bold()
                                    }
                                }
                                .font(.caption)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .overlay { if items.isEmpty { ProgressView() } }
            }
        }
        .searchable(text: $query, prompt: kind == "series" ? "Buscar série no TMDB" : "Buscar filme no TMDB")
        .onSubmit(of: .search) { submitted = query }
        .onChange(of: query) { _, v in if v.isEmpty { submitted = "" } }
        .safeAreaInset(edge: .top) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Picker("Lista", selection: $list) {
                        Text("Em alta na semana").tag("trending"); Text("Grátis com anúncios (\(TMDB.region))").tag("free")
                        Text("Populares").tag("popular"); Text("Mais bem avaliados").tag("top")
                    }
                    Picker("Serviço", selection: $provider) {
                        Text("Todos os serviços").tag("all")
                        if !TMDB.mine.isEmpty { Text("⭐ Meus serviços (\(TMDB.mine.count))").tag("mine") }
                        ForEach(providers) { p in Text((TMDB.mine.contains(p.id) ? "⭐ " : "") + p.name).tag(String(p.id)) }
                    }
                    Picker("Tipo", selection: $mon) {
                        ForEach(TMDB.monetization.indices, id: \.self) { i in Text(TMDB.monetization[i].1).tag(TMDB.monetization[i].0) }
                    }
                }
                .padding(.horizontal)
            }
            .pickerStyle(.menu).font(.subheadline).padding(.vertical, 4).background(Theme.bar)
        }
        .task(id: kind) { if TMDB.enabled { providers = await TMDB.providers(kind == "series" ? "tv" : "movie") } }
        .task(id: "\(list)|\(submitted)|\(provider)|\(mon)|\(TMDB.enabled)") {
            guard TMDB.enabled else { return }
            items = []; error = nil
            do { items = try await TMDB.list(kind, list: list, query: submitted.isEmpty ? nil : submitted, provider: provider, mon: mon) }
            catch { self.error = error.localizedDescription }
        }
        .sheet(item: $picked) { r in TMDBDetailView(ref: r) }
    }
}

/// Pick the streaming services you have (legal sources in your region, from JustWatch via TMDB).
// 📘 MyServicesView: escolha dos serviços que você assina, para destacar o que já está incluso.
struct MyServicesView: View {
    @State private var list: [TMDB.ProviderInfo] = []
    @State private var mine = Set(TMDB.mine)
    @State private var filter = ""
    var body: some View {
        List(list.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }) { p in
            Toggle(isOn: Binding(get: { mine.contains(p.id) }, set: { on in
                if on { mine.insert(p.id) } else { mine.remove(p.id) }
                TMDB.mine = Array(mine)
            })) {
                HStack {
                    AsyncImage(url: p.logo.flatMap { URL(string: TMDB.img + "w45" + $0) }) { $0.resizable() } placeholder: { Color.secondary.opacity(0.1) }
                        .frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 6))
                    Text(p.name)
                }
            }
        }
        .overlay { if list.isEmpty { ProgressView("Carregando serviços…") } }
        .searchable(text: $filter, prompt: "Buscar serviço")
        .navigationTitle("Meus serviços · \(TMDB.region)")
        .task {
            async let m = TMDB.providers("movie"); async let t = TMDB.providers("tv")
            let (mm, tt) = await (m, t); var seen = Set<Int>(); list = (mm + tt).filter { seen.insert($0.id).inserted }.sorted { $0.priority < $1.priority }
        }
        .safeAreaInset(edge: .bottom) { Text("Dados de onde assistir: JustWatch (via TMDB)").font(.caption2).foregroundStyle(.secondary).padding(6) }
    }
}
