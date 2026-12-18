import Foundation
import Observation
import AVFoundation

@MainActor @Observable
// 📘 AppStore: o "cérebro" do app. Guarda listas, canais, filmes, guia, favoritos e lembretes, e todas as telas
// 📘 leem daqui. @Observable faz a tela se redesenhar sozinha quando um dado muda. Criado uma vez em GreedyIPTVApp.
final class AppStore {
    var playlists: [Playlist] = []
    var channels: [Channel] = []
    var activeID: UUID?
    var favorites: Set<String> = []
    var recents: [String] = []
    var isLoading = false
    var errorMessage: String?

    var current: Channel?
    var queue: [Channel] = []
    var playError: String?
    var presentPlayer = false        // global player (used by TMDB / Discover)

    // Greedy grátis (public sources) + EPG + daily routine
    var enabledSources: Set<String> = Set(PublicSource.catalog.map(\.id))
    var hideGeo = false
    var hideOffline = true
    var customFeedURL = ""
    var epgExtraURL = ""
    var epgSources: [String] = []          // extra XMLTV guides added by the user
    var useDefaultGuide = true             // iptv-org/epg US guide
    var usePlaylistGuide = true            // x-tvg-url of the open list / Xtream xmltv.php
    var playlistGuides: [String] = []
    var epgStatus: [EPGSourceStatus] = []
    var reminders: [Reminder] = []
    var linkStatus: [String: LinkState] = [:]
    var linkReport: LinkReport?
    var needsLinkCheck = false
    var isCheckingLinks = false
    var lastMerge: PublicFeed.MergeResult?
    var vodFilmes: [IAItem] = []
    var vodSeries: [IAItem] = []
    var vodDesenhos: [IAItem] = []
    var vodClipes: [IAItem] = []
    var lastPublicRefresh: Date?
    var lastDailyRefresh: Date?
    var lastEPG: Date?
    var publicStatus: String?
    var isRefreshingPublic = false
    var epg: [String: [Programme]] = [:]
    var hasPublic: Bool { playlists.contains { $0.id == PublicSource.playlistID } }

    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private var statusObs: NSKeyValueObservation?
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    init() {
        playlists = load("playlists") ?? []
        favorites = Set(load("favorites") ?? [String]())
        recents = load("recents") ?? []
        activeID = load("active")
        enabledSources = Set(load("sources") ?? Array(enabledSources))
        hideGeo = load("hideGeo") ?? false
        hideOffline = load("hideOffline") ?? true
        customFeedURL = load("customFeed") ?? ""
        if (load("feedV2") as Bool?) != true {      // first run of this version: point at the daily GitHub repo
            if customFeedURL.isEmpty { customFeedURL = Self.defaultFeed }
            save(true, "feedV2"); save(customFeedURL, "customFeed")
        }
        epgExtraURL = load("epgExtra") ?? ""
        epgSources = load("epgSources") ?? (epgExtraURL.isEmpty ? [] : [epgExtraURL])
        useDefaultGuide = load("useDefaultGuide") ?? true
        usePlaylistGuide = load("usePlaylistGuide") ?? true
        epgStatus = load("epgStatus") ?? []
        reminders = (load("reminders") ?? [Reminder]()).filter { $0.start > Date() }
        linkStatus = load("links") ?? [:]
        linkReport = load("linkReport")
        needsLinkCheck = load("needsCheck") ?? false
        if let d = try? Data(contentsOf: vodFile), let v = try? JSONDecoder().decode([IAItem].self, from: d) {
            vodFilmes = v.filter { $0.kind == "filmes" }; vodSeries = v.filter { $0.kind == "series" }
            vodDesenhos = v.filter { $0.kind == "desenhos" }; vodClipes = v.filter { $0.kind == "clipes" }
        }
        lastPublicRefresh = load("lastPublic")
        lastDailyRefresh = load("lastDaily")
        lastEPG = load("lastEPG")
        if let d = try? Data(contentsOf: epgFile), let e = try? JSONDecoder().decode([String: [Programme]].self, from: d) { epg = e }

        // Primeira abertura: já começa com a lista Greedy grátis embutida no app (atualizada em seguida)
        if !hasPublic {
            let p = Playlist(id: PublicSource.playlistID, name: PublicSource.playlistName)
            if let seed = Bundle.main.url(forResource: "greedy-seed", withExtension: "m3u"),
               let text = try? String(contentsOf: seed, encoding: .utf8) {
                try? text.write(to: cacheFile(p), atomically: true, encoding: .utf8)
            }
            playlists.insert(p, at: 0)
            if activeID == nil { activeID = p.id }
            persist()
        }
        if let id = activeID, let p = playlists.first(where: { $0.id == id }) {
            Task { await open(p, refresh: false) }
        }
        Task { await syncRepo() }   // on every launch: load what the daily GitHub routine published
    }

    // MARK: Repositório GitHub diário (fcleal00/greedy-iptv)
    static let defaultFeed = "https://raw.githubusercontent.com/fcleal00/greedy-iptv/main/playlists/greedy-all.m3u"
    var repoBase: URL? { customFeedURL.isEmpty ? nil : URL(string: customFeedURL)?.deletingLastPathComponent() }

    /// Checks playlists/index.json; when the routine published a new build, reloads channels, on-demand lists and guide.
    // 📘 syncRepo(): roda TODA VEZ que o app abre (chamada no init). Lê playlists/index.json do seu GitHub; se a data
    // 📘 da versão mudou, recarrega canais (refreshPublic), filmes/séries (refreshVOD) e guia (refreshEPG).
    func syncRepo() async {
        guard let base = repoBase else {
            if vodFilmes.isEmpty || vodSeries.isEmpty { await refreshVOD() }
            return
        }
        var build = ""
        if let res = try? await URLSession.shared.data(from: base.appendingPathComponent("index.json")),
           let j = try? JSONSerialization.jsonObject(with: res.0) as? [String: Any] { build = j["generated_utc"] as? String ?? "" }
        let last: String = load("repoBuild") ?? ""
        if build.isEmpty || build != last || vodFilmes.isEmpty {
            if hasPublic { await refreshPublic(checkStreams: false) }
            await refreshVOD()
            await refreshEPG()
            if !build.isEmpty { save(build, "repoBuild") }
        }
    }

    /// Reads the *-vod.m3u files the routine writes next to the feed.
    // 📘 loadRepoVOD(): baixa as listas *-vod.m3u que a rotina do GitHub gera (filmes, séries, desenhos, clipes)
    // 📘 e transforma cada linha em um IAItem para as abas. Devolve false se o repositório não respondeu.
    func loadRepoVOD() async -> Bool {
        guard let base = repoBase else { return false }

        // 📘 items(file, kind): função interna — lê UM arquivo .m3u e devolve os títulos. Séries viram uma linha por
        // 📘 série (os episódios vêm depois do Internet Archive, em episodes()).
        func items(_ file: String, _ kind: String) async -> [IAItem] {
            guard let res = try? await URLSession.shared.data(from: base.appendingPathComponent(file)),
                  (res.1 as? HTTPURLResponse)?.statusCode == 200, let t = String(data: res.0, encoding: .utf8) else { return [] }
            var out: [IAItem] = [], seen = Set<String>(), inf: String?
            for raw in t.components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("#EXTINF") { inf = line; continue }
                guard let i = inf, !line.isEmpty, !line.hasPrefix("#") else { continue }
                inf = nil
                let a = M3UParser.attributes(in: i)
                let name = M3UParser.displayName(in: i) ?? "Sem título"
                var year = Int(a["tvg-year"] ?? "") ?? 0, title = name   // 📘 tvg-year: ano gravado pelo TMDB (organizar.py)
                if let r = name.range(of: #"\s*\((\d{4})\)\s*$"#, options: .regularExpression) {
                    year = Int(name[r].filter(\.isNumber)) ?? 0; title = String(name[..<r.lowerBound])
                }
                let ia = line.range(of: #"archive\.org/download/[^/]+"#, options: .regularExpression)
                    .map { String(line[$0].split(separator: "/").last ?? "").removingPercentEncoding ?? "" } ?? ""
                if kind == "series" {   // one row per show; episodes come from the Internet Archive item
                    let show = (a["group-title"] ?? "").replacingOccurrences(of: #"^Séries\s*·\s*"#, with: "", options: .regularExpression)
                    if ia.isEmpty {
                        // 📘 Série organizada pelo organizar.py: os episódios já vêm na lista, um por linha,
                        //    na ordem S01E01, S01E02... Junta todos no mesmo IAItem (campo eps).
                        let key = "s:" + (show.isEmpty ? title : show)
                        if let idx = out.firstIndex(where: { $0.id == key }) {
                            out[idx].eps?.append(IAVideo(name: name, url: line, length: 0))
                        } else {
                            out.append(IAItem(id: key, title: show.isEmpty ? title : show, year: year, downloads: 0, kind: "series",
                                              source: "repo", poster: a["tvg-logo"], eps: [IAVideo(name: name, url: line, length: 0)],
                                              genre: a["tvg-genre"]))
                        }
                        continue
                    }
                    guard seen.insert(ia).inserted else { continue }
                    out.append(IAItem(id: ia, title: show.isEmpty ? title : show, year: year, downloads: 0, kind: "series", poster: a["tvg-logo"],
                                      genre: a["tvg-genre"]))
                    continue
                }
                guard seen.insert(line).inserted else { continue }
                let src = line.contains("archive.org") ? "ia" : line.contains("loc.gov") ? "loc" : line.contains("wikimedia") ? (kind == "clipes" ? "commons" : "wd") : "repo"
                let sub = [a["tvg-artist"], a["tvg-license"].flatMap { $0.hasPrefix("http") ? nil : $0 }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                out.append(IAItem(id: ia.isEmpty ? "r:" + line : ia + ":" + String(out.count), title: title, year: year, downloads: 0, kind: kind,
                                  source: src, directURL: line, poster: a["tvg-logo"], subtitle: sub.isEmpty ? nil : sub,
                                  genre: a["tvg-genre"]))
            }
            return out
        }
        async let fi = items("greedy-filmes-vod.m3u", "filmes")
        async let wf = items("greedy-wikiflix-vod.m3u", "filmes")
        async let lc = items("greedy-loc-vod.m3u", "filmes")
        async let se = items("greedy-series-vod.m3u", "series")
        // 📘 Listas extras geradas pelo organizador da rotina diária (filmes e séries vindos das listas do sources.json).
        async let xf = items("greedy-extra-filmes-vod.m3u", "filmes")
        async let xs = items("greedy-extra-series-vod.m3u", "series")
        async let xd = items("greedy-extra-desenhos-vod.m3u", "desenhos")
        async let xc = items("greedy-extra-clipes-vod.m3u", "clipes")
        async let de = items("greedy-desenhos-vod.m3u", "desenhos")
        async let cl = items("greedy-clipes-vod.m3u", "clipes")
        let films = await fi + wf + lc + xf, series = await se + xs, toons = await de + xd, clips = await cl + xc
        guard !films.isEmpty || !series.isEmpty else { return false }
        if !films.isEmpty { vodFilmes = films }
        if !series.isEmpty { vodSeries = series }
        if !toons.isEmpty { vodDesenhos = toons }
        if !clips.isEmpty { vodClipes = clips }
        if let d = try? JSONEncoder().encode(vodFilmes + vodSeries + vodDesenhos + vodClipes) { try? d.write(to: vodFile) }
        return true
    }

    // MARK: Derivados
    var activeName: String? { playlists.first { $0.id == activeID }?.name }
    /// Content types present in the open list, Filmes/Séries first, then by priority.
    var types: [String] {
        var seen = Set<String>(), out: [String] = []
        for c in channels { for g in [c.group] + c.types where seen.insert(g).inserted { out.append(g) } }
        let order = Classifier.order
        return out.sorted { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }
    }
    var favoriteChannels: [Channel] { channels.filter { favorites.contains($0.url) } }
    var recentChannels: [Channel] {
        let byURL = Dictionary(channels.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        return recents.compactMap { byURL[$0] }
    }

    // 📘 epgKey(c): a "chave" que liga um canal ao guia de TV — o tvg-id sem @SD/@HD, ou o nome normalizado.
    func epgKey(_ c: Channel) -> String {
        if !c.tvgID.isEmpty, epg[c.tvgID] != nil { return c.tvgID }
        return EPGMatch.nameKey(c.name)
    }

    // 📘 schedule(c): toda a programação conhecida do canal (usada na tela ScheduleView).
    func schedule(_ c: Channel) -> [Programme] { epg[epgKey(c)] ?? [] }

    // 📘 programme(c, at:): o programa que passa no canal num horário (usado na grade da aba Guia).
    func programme(_ c: Channel, at date: Date) -> Programme? { schedule(c).first { $0.start <= date && $0.stop > date } }
    var guideChannels: [Channel] { channels.filter { !schedule($0).isEmpty } }

    // 📘 nowNext(c): "agora" e "a seguir" — aparece embaixo do nome do canal e no player.
    func nowNext(_ c: Channel) -> [Programme] {
        let list = schedule(c)
        guard !list.isEmpty else { return [] }
        let now = Date()
        guard let i = list.firstIndex(where: { $0.stop > now }) else { return [] }
        return Array(list[i..<min(i + 2, list.count)])
    }

    // MARK: Listas
    // 📘 addRemote(name, url): adiciona uma lista M3U SUA por link (aba Listas → Link). Não passa pelo filtro:
    // 📘 o app trata como lista do usuário.
    func addRemote(name: String, url: String) async {
        let p = Playlist(name: name.isEmpty ? (URL(string: url)?.host ?? "Lista") : name, remoteURL: url)
        playlists.insert(p, at: 0); persist()
        await open(p, refresh: true)
    }

    // 📘 addXtream(server, user, pass): adiciona um serviço Xtream contratado por você; monta o link get.php.
    func addXtream(server: String, user: String, pass: String) async {
        var s = server.trimmingCharacters(in: .whitespaces)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.hasPrefix("http") { s = "http://" + s }
        let u = user.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? user
        let pw = pass.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? pass
        let p = Playlist(name: "Xtream · \(user)", remoteURL: "\(s)/get.php?username=\(u)&password=\(pw)&type=m3u_plus&output=m3u8",
                         guideURL: "\(s)/xmltv.php?username=\(u)&password=\(pw)")
        playlists.insert(p, at: 0); persist()
        await open(p, refresh: true)
    }

    // 📘 importFile(url): importa um arquivo .m3u do iPhone (aba Listas → Arquivo).
    func importFile(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { errorMessage = "Não consegui ler o arquivo."; return }
        let p = Playlist(name: url.deletingPathExtension().lastPathComponent)
        try? String(decoding: data, as: UTF8.self).write(to: cacheFile(p), atomically: true, encoding: .utf8)
        playlists.insert(p, at: 0); persist()
        Task { await open(p, refresh: false) }
    }

    @discardableResult
    // 📘 download(p): baixa o texto de uma lista (link ou Xtream). Usada por open().
    func download(_ p: Playlist) async -> String? {
        guard let remote = p.remoteURL, let url = URL(string: remote) else { return nil }
        do {
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
            req.setValue("VLC/3.0.20 LibVLC/3.0.20", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw NSError(domain: "Greedy", code: http.statusCode,
                              userInfo: [NSLocalizedDescriptionKey: "O servidor respondeu \(http.statusCode)."])
            }
            let text = String(decoding: data, as: UTF8.self)
            try? text.write(to: cacheFile(p), atomically: true, encoding: .utf8)
            return text
        } catch {
            errorMessage = "Não consegui baixar “\(p.name)”: \(error.localizedDescription)"
            return nil
        }
    }

    // 📘 open(p, refresh:): carrega uma lista — do cache no aparelho ou baixando de novo — e preenche os canais.
    func open(_ p: Playlist, refresh: Bool) async {
        if p.id == PublicSource.playlistID && refresh { await refreshPublic(checkStreams: false); return }
        isLoading = true; defer { isLoading = false }
        var text = try? String(contentsOf: cacheFile(p), encoding: .utf8)
        if p.remoteURL != nil, refresh || text == nil, let fresh = await download(p) { text = fresh; needsLinkCheck = true }
        let header = (text ?? "").prefix(4000).split(separator: "\n").first.map(String.init) ?? ""
        let rx = try? NSRegularExpression(pattern: #"(?:x-tvg-url|url-tvg)="([^"]+)""#)
        playlistGuides = (rx?.matches(in: header, range: NSRange(header.startIndex..., in: header)) ?? [])
            .compactMap { Range($0.range(at: 1), in: header).map { String(header[$0]) } }
            .flatMap { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
        if let g = p.guideURL { playlistGuides.insert(g, at: 0) }
        var parsed = M3UParser.parse(text ?? "")
        if p.id == PublicSource.playlistID {
            parsed = parsed.filter { c in
                !(hideOffline && linkStatus[c.url] == .off) && !(hideGeo && c.name.contains("[Geo-blocked]"))
            }
            for i in parsed.indices { parsed[i].number = i + 1 }
        }
        guard !parsed.isEmpty else { errorMessage = "Nenhum canal encontrado em “\(p.name)”."; return }
        channels = parsed
        activeID = p.id; persist()
        if epg.isEmpty || (lastEPG.map { Date().timeIntervalSince($0) > 20 * 3600 } ?? true) { Task { await refreshEPG() } }
        if needsLinkCheck { Task { await checkLinks() } }
    }

    // MARK: Greedy grátis — Brasil + EUA (Free-TV + iptv-org, tipos do iptv-org/database)
    // 📘 refreshPublic(): monta a lista "Greedy grátis". Com o repositório configurado, baixa o greedy-all.m3u já
    // 📘 FILTRADO pela rotina do GitHub; sem ele, baixa direto do Free-TV/iptv-org (PublicFeed.merge).
    func refreshPublic(checkStreams: Bool) async {
        guard !isRefreshingPublic else { return }
        isRefreshingPublic = true; defer { isRefreshingPublic = false }
        publicStatus = "Baixando listas públicas…"
        var text: String?
        if !customFeedURL.isEmpty { text = try? await PublicFeed.get(customFeedURL) }   // your cleaned feed (GitHub Actions)
        if text == nil {
            let srcs = PublicSource.catalog.filter { enabledSources.contains($0.id) }
            async let dbTask = Classifier.loadDatabase()
            var got: [String: String] = [:]
            await withTaskGroup(of: (String, String?).self) { g in
                for s in srcs { g.addTask { (s.id, await PublicFeed.download(s)) } }
                for await (id, t) in g { if let t { got[id] = t } }
            }
            let db = await dbTask
            let ordered = srcs.compactMap { s in got[s.id].map { (s, $0) } }
            guard !ordered.isEmpty else { publicStatus = "Sem acesso aos repositórios agora; mantive a lista salva."; return }
            publicStatus = "Classificando por tipo…"
            let result = await Task.detached(priority: .utility) { PublicFeed.merge(ordered, db: db) }.value
            lastMerge = result
            text = result.text
        }
        guard let text else { return }
        let p = playlists.first { $0.id == PublicSource.playlistID } ?? Playlist(id: PublicSource.playlistID, name: PublicSource.playlistName)
        if !hasPublic { playlists.insert(p, at: 0) }
        try? text.write(to: cacheFile(p), atomically: true, encoding: .utf8)
        lastPublicRefresh = Date()
        needsLinkCheck = true
        persist()
        if activeID == nil || activeID == p.id { await open(p, refresh: false) }
        if checkStreams { await checkLinks() }
        publicStatus = linkReport.map { "\($0.total) links · \($0.ok) ok · \($0.off) fora do ar" } ?? "\(channels.count) canais"
    }

    /// Consistency check of every link in the open list — runs after every update (16 at a time).
    // 📘 checkLinks(): teste de consistência dos links no próprio iPhone (bolinha verde/cinza/vermelha). Gera o LinkReport.
    func checkLinks(force: Bool = false) async {
        guard !isCheckingLinks, !channels.isEmpty, needsLinkCheck || force else { return }
        // No internet right now? Postpone instead of marking everything offline.
        guard await PublicFeed.probe("https://raw.githubusercontent.com/iptv-org/iptv/master/README.md") == .ok else { return }
        isCheckingLinks = true; defer { isCheckingLinks = false }
        needsLinkCheck = false
        let urls = Array(Set(channels.map(\.url)))
        var result: [String: LinkState] = [:], next = 0
        await withTaskGroup(of: (String, LinkState).self) { g in
            while next < min(16, urls.count) { let u = urls[next]; g.addTask { (u, await PublicFeed.probe(u)) }; next += 1 }
            for await (u, st) in g {
                result[u] = st
                if result.count % 25 == 0 { publicStatus = "Testando links… \(result.count)/\(urls.count)" }
                if next < urls.count { let n = urls[next]; g.addTask { (n, await PublicFeed.probe(n)) }; next += 1 }
            }
        }
        linkStatus.merge(result) { $1 }
        var r = LinkReport(total: urls.count, duplicates: lastMerge?.duplicates ?? linkReport?.duplicates ?? 0,
                           adult: lastMerge?.adult ?? linkReport?.adult ?? 0)
        for st in result.values { switch st { case .ok: r.ok += 1; case .geo: r.geo += 1; case .off: r.off += 1; case .bad: r.bad += 1 } }
        r.bad += lastMerge?.invalid ?? 0
        linkReport = r; needsLinkCheck = false; persist()
        publicStatus = "\(r.total) links · \(r.ok) ok · \(r.geo) bloqueio geográfico · \(r.off) fora do ar"
        if hideOffline, activeID == PublicSource.playlistID, let p = playlists.first(where: { $0.id == activeID }) { await open(p, refresh: false) }
    }

    // MARK: Sob demanda (Internet Archive)
    // 📘 refreshVOD(): atualiza filmes/séries/desenhos/clipes. Primeiro tenta o GitHub (loadRepoVOD); se falhar, busca
    // 📘 ao vivo nos acervos de domínio público (Internet Archive, WikiFlix, LoC, Commons).
    func refreshVOD() async {
        if await loadRepoVOD() { return }   // the daily GitHub repo first; live archives only as a fallback
        async let f = try? InternetArchive.search("filmes")
        async let s = try? InternetArchive.search("series")
        let (films, series) = await (f, s)
        if let films, !films.isEmpty {
            async let wd = WikiFlix.films(excluding: Set(films.map(\.id)))
            async let loc = LibraryOfCongress.films()
            let (w, l) = await (wd, loc)
            vodFilmes = films + w + l
        }
        if let series, !series.isEmpty { vodSeries = series }
        // Desenhos (até 2000) e clipes
        async let iaToons = try? InternetArchive.search("desenhos", rows: 300)
        async let clips = Commons.musicVideos()
        let toonsIA = (await iaToons ?? []).filter { $0.year <= InternetArchive.cartoonMaxYear }
        let toonsWD = await WikiCartoons.items(excluding: Set(toonsIA.map(\.id)))
        if !(toonsIA + toonsWD).isEmpty { vodDesenhos = toonsIA + toonsWD }
        let clipList = await clips
        if !clipList.isEmpty { vodClipes = clipList }
        if let d = try? JSONEncoder().encode(vodFilmes + vodSeries + vodDesenhos + vodClipes) { try? d.write(to: vodFile) }
    }

    // 📘 searchVOD(kind, text): busca por título no Internet Archive quando você digita na aba Filmes/Séries.
    func searchVOD(_ kind: String, _ text: String) async {
        guard let found = try? await InternetArchive.search(kind, title: text, rows: 200) else { return }
        if kind == "series" {
            let have = Set(vodSeries.map(\.id)); vodSeries += found.filter { !have.contains($0.id) }
        } else {
            let have = Set(vodFilmes.map(\.id)); vodFilmes += found.filter { !have.contains($0.id) }
        }
    }

    /// Movie: picks the longest .mp4 and plays it.
    // 📘 playMovie(item): descobre o link de vídeo tocável (MP4 do Archive ou .mov do Commons) e abre o player.
    func playMovie(_ item: IAItem) async -> Bool {
        if var direct = item.directURL {
            let low = direct.lowercased()
            if low.contains("special:filepath") || low.hasSuffix(".webm") || low.hasSuffix(".ogv") {
                guard let mp4 = await Commons.playable(direct) else { errorMessage = "Esse vídeo ainda não tem versão compatível com o iPhone."; return false }
                direct = mp4
            }
            let ch = Channel(number: 1, name: item.title, url: direct, logo: item.poster,
                             group: (item.kind == "clipes" ? "Clipe · \(item.subtitle ?? item.sourceLabel)" : (item.kind == "desenhos" ? "Desenho · " : "Filme · ") + item.sourceLabel) + (item.year > 0 ? " · \(item.year)" : ""))
            play(ch, queue: [ch]); return true
        }
        guard let vids = try? await InternetArchive.videos(item.id), let best = vids.max(by: { $0.length < $1.length }) else {
            errorMessage = "Esse filme não tem arquivo MP4 disponível agora."; return false
        }
        let ch = Channel(number: 1, name: item.title, url: best.url, logo: item.thumb?.absoluteString,
                         group: "Filme · \(item.sourceLabel)" + (item.year > 0 ? " · \(item.year)" : ""))
        play(ch, queue: [ch]); return true
    }

    // 📘 episodes(item): lista os episódios de uma série do Internet Archive (tela EpisodesView).
    func episodes(_ item: IAItem) async -> [Channel] {
        // 📘 Série organizada (organizar.py) já traz os episódios; as do Internet Archive são buscadas na hora.
        let vids = item.eps?.isEmpty == false ? item.eps! : ((try? await InternetArchive.videos(item.id)) ?? [])
        return vids.enumerated().map { i, v in
            Channel(number: i + 1, name: v.name, url: v.url, logo: item.thumb?.absoluteString, group: item.title)
        }
    }

    // MARK: EPG
    var guideURLs: [String] {
        var urls = epgSources
        if usePlaylistGuide { urls += playlistGuides.prefix(3) }
        if !customFeedURL.isEmpty, let base = URL(string: customFeedURL)?.deletingLastPathComponent() {
            urls.append(base.appendingPathComponent("epg.xml.gz").absoluteString)
        }
        if useDefaultGuide { urls += PublicSource.epgDefault }
        var seen = Set<String>()
        return urls.filter { $0.hasPrefix("http") && seen.insert($0).inserted }
    }

    // 📘 refreshEPG(): baixa o guia (epg.xml.gz do seu GitHub + guias da lista + os que você adicionou) e casa com os canais.
    func refreshEPG() async {
        let ids = Set(channels.map(\.tvgID).filter { !$0.isEmpty })
        let names = Set(channels.map { EPGMatch.norm($0.name) }.filter { !$0.isEmpty })
        guard !channels.isEmpty, !guideURLs.isEmpty else { return }
        let (map, status) = await EPGLoader.load(urls: guideURLs, wantedIDs: ids, wantedNames: names)
        epgStatus = status
        guard !map.isEmpty else { persist(); return }
        epg = map; lastEPG = Date(); persist()
        if let d = try? JSONEncoder().encode(map) { try? d.write(to: epgFile) }
    }

    // MARK: TMDB helpers
    /// Same title (and year ±1) in the free on-demand catalogs → can be watched in Greedy.
    // 📘 freeInGreedy(title, year, type): no detalhe do TMDB, verifica se o título também existe grátis no Greedy.
    func freeInGreedy(title: String, year: Int, type: String) -> IAItem? {
        let k = EPGMatch.norm(TMDB.cleanTitle(title)); guard !k.isEmpty else { return nil }
        let pool = type == "tv" ? vodSeries : vodFilmes
        return pool.first { EPGMatch.norm(TMDB.cleanTitle($0.title)) == k && (year == 0 || $0.year == 0 || abs($0.year - year) <= 1) }
    }

    // MARK: Lembretes do guia
    // 📘 hasReminder / reminderKey / toggleReminder: lembretes de programas do guia (notificação 5 min antes).
    func hasReminder(_ c: Channel, _ p: Programme) -> Bool { reminders.contains { $0.key == reminderKey(c, p) } }
    private func reminderKey(_ c: Channel, _ p: Programme) -> String { "\(epgKey(c))|\(Int(p.start.timeIntervalSince1970))" }
    func toggleReminder(_ c: Channel, _ p: Programme) async {
        let key = reminderKey(c, p)
        if reminders.contains(where: { $0.key == key }) {
            reminders.removeAll { $0.key == key }; ReminderCenter.cancel(key)
        } else {
            let r = Reminder(key: key, start: p.start, title: p.title, channel: c.name, url: c.url)
            if await ReminderCenter.schedule(r) { reminders.append(r) }
            else { errorMessage = "Ative as notificações do Greedy IPTV nos Ajustes para receber lembretes." }
        }
        persist()
    }

    // MARK: Rotina diária
    /// Re-downloads Greedy grátis (+ stream test), every online list and the EPG, then reloads the open list.
    // 📘 dailyRefresh(): atualização automática — ao voltar para o app (se passou ~20 h) e em segundo plano (BGAppRefresh).
    func dailyRefresh(inBackground: Bool) async {
        let stale = inBackground || (lastDailyRefresh.map { Date().timeIntervalSince($0) > 20 * 3600 } ?? true)
        guard stale else {
            if needsLinkCheck && !inBackground { await checkLinks() }
            return
        }
        if hasPublic { await refreshPublic(checkStreams: false) }
        for p in playlists where p.remoteURL != nil { await download(p) }
        await refreshVOD()
        if let id = activeID, id != PublicSource.playlistID, let p = playlists.first(where: { $0.id == id }) {
            await open(p, refresh: false)
        }
        await refreshEPG()
        needsLinkCheck = true
        lastDailyRefresh = Date(); persist()
        if !inBackground { await checkLinks() }   // consistency check after every update
    }

    // 📘 settingsChanged(): salva e reaplica configurações (fontes, país, opções) depois que você muda algo em Listas.
    func settingsChanged() {
        persist()
        if activeID == PublicSource.playlistID, let p = playlists.first(where: { $0.id == activeID }) {
            Task { await open(p, refresh: false) }
        }
    }

    // 📘 delete(p): remove uma lista sua e o cache dela.
    func delete(_ p: Playlist) {
        guard p.id != PublicSource.playlistID else { return }
        playlists.removeAll { $0.id == p.id }
        try? FileManager.default.removeItem(at: cacheFile(p))
        if activeID == p.id, let pub = playlists.first(where: { $0.id == PublicSource.playlistID }) {
            Task { await open(pub, refresh: false) }
        }
        persist()
    }

    // MARK: Reprodução
    // 📘 play(c, queue:): abre o player com um canal; a fila permite trocar de canal com step().
    func play(_ c: Channel, queue q: [Channel]? = nil) {
        if let q { queue = q }
        current = c; playError = nil
        guard let url = c.playableURL else { playError = "Link inválido."; return }
        let item = AVPlayerItem(url: url)
        statusObs = item.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let msg = item.error?.localizedDescription ?? "Erro desconhecido"
            Task { @MainActor in self?.playError = msg }
        }
        player.replaceCurrentItem(with: item)
        player.play()
        recents.removeAll { $0 == c.url }
        recents.insert(c.url, at: 0)
        recents = Array(recents.prefix(30)); persist()
    }

    // 📘 step(d): próximo (+1) ou anterior (-1) canal da fila, dentro do player.
    func step(_ d: Int) {
        let list = queue.isEmpty ? channels : queue
        guard !list.isEmpty else { return }
        let i = current.flatMap { c in list.firstIndex { $0.url == c.url } } ?? -1
        play(list[(i + d + list.count) % list.count])
    }

    // 📘 toggleFavorite: marca/desmarca favorito (estrela). Guardado no aparelho.
    func toggleFavorite(_ c: Channel) { toggleFavorite(key: c.url) }
    func toggleFavorite(key: String) {
        if favorites.contains(key) { favorites.remove(key) } else { favorites.insert(key) }
        persist()
    }

    // MARK: Persistência (só neste iPhone)
    private var epgFile: URL { docs.appendingPathComponent("epg.json") }
    private var vodFile: URL { docs.appendingPathComponent("vod.json") }

    // 📘 cacheFile / persist / save / load: guardam listas e configurações no iPhone (pasta do app e UserDefaults),
    // 📘 para o app abrir rápido mesmo sem internet.
    private func cacheFile(_ p: Playlist) -> URL { docs.appendingPathComponent("\(p.id.uuidString).m3u") }
    func persist() {
        save(playlists, "playlists"); save(Array(favorites), "favorites")
        save(recents, "recents"); save(activeID, "active")
        save(Array(enabledSources), "sources"); save(hideGeo, "hideGeo"); save(hideOffline, "hideOffline")
        save(customFeedURL, "customFeed"); save(epgExtraURL, "epgExtra")
        save(epgSources, "epgSources"); save(useDefaultGuide, "useDefaultGuide"); save(usePlaylistGuide, "usePlaylistGuide")
        save(epgStatus, "epgStatus"); save(reminders, "reminders")
        save(linkStatus, "links"); save(linkReport, "linkReport"); save(needsLinkCheck, "needsCheck"); save(lastPublicRefresh, "lastPublic"); save(lastDailyRefresh, "lastDaily"); save(lastEPG, "lastEPG")
    }
    private func save<T: Encodable>(_ v: T, _ k: String) { defaults.set(try? JSONEncoder().encode(v), forKey: "greedy." + k) }
    private func load<T: Decodable>(_ k: String) -> T? {
        guard let d = defaults.data(forKey: "greedy." + k) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }
}
