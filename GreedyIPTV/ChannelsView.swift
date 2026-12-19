import SwiftUI

// MARK: - 3 categorias: TV · Filmes · Séries

// 📘 Category: as abas TV, Filmes, Séries, Desenhos e Clipes e quais fontes cada uma mostra (ao vivo, sob demanda, TMDB).
enum Category: String, CaseIterable {
    case tv, filmes, series, desenhos, clipes
    var title: String {
        switch self { case .tv: return "TV"; case .filmes: return "Filmes"; case .series: return "Séries"; case .desenhos: return "Desenhos"; case .clipes: return "Clipes" }
    }
    /// Origens disponíveis: 0 = sob demanda, 1 = ao vivo, 2 = descobrir (TMDB)
    var sources: [Int] {
        switch self { case .tv: return [1]; case .filmes, .series: return [0, 1, 2]; case .desenhos: return [0]; case .clipes: return [0, 1] }
    }

    // 📘 contains(c): decide se um canal ao vivo pertence a esta aba (pelo group-title gravado pela rotina).
    func contains(_ c: Channel) -> Bool {
        let isFilm = c.belongs(to: "Filmes"), isSeries = c.belongs(to: "Séries"), isMusic = c.belongs(to: "Música")
        switch self {
        case .tv: return !isFilm && !isSeries && !isMusic
        case .filmes: return isFilm
        case .series: return isSeries && !isFilm
        case .clipes: return isMusic && !isFilm && !isSeries
        case .desenhos: return false   // só sob demanda (conteúdo datado até 2000)
        }
    }
}

// 📘 CategoryView: a tela de cada aba, com o seletor de fonte no topo (Ao vivo / Sob demanda / Descobrir).
struct CategoryView: View {
    let cat: Category
    @State private var source = 0   // 0 = sob demanda, 1 = canais ao vivo

    var body: some View {
        NavigationStack {
            Group {
                if cat == .tv || (source == 1 && cat.sources.contains(1)) { LiveListView(cat: cat) }
                else if source == 2 && cat.sources.contains(2) { DiscoverView(kind: cat == .filmes ? "filmes" : "series") }
                else { VODListView(kind: cat.rawValue) }
            }
            .greedyScreen()
            .navigationTitle(cat.title)
            .onAppear { if !cat.sources.contains(source) { source = cat.sources[0] } }
            .toolbar {
                if cat == .tv {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink { FavoritesView() } label: { Label("Favoritos", systemImage: "star.fill") }
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if cat.sources.count > 1 {
                    Picker("Origem", selection: $source) {
                        ForEach(cat.sources, id: \.self) { Text($0 == 0 ? "Sob demanda" : $0 == 1 ? "Ao vivo" : "Descobrir").tag($0) }
                    }
                    .pickerStyle(.segmented).padding(.horizontal).padding(.top, 6).background(Theme.bar)
                }
            }
        }
    }
}

// MARK: - Canais ao vivo

// 📘 LiveSort: opções do menu "Ordenar" dos canais (número, nome A-Z / Z-A, país, status do link).
enum LiveSort: String, CaseIterable, Identifiable {
    case az, za, number, country, status, favorites, recent
    var id: String { rawValue }
    var label: String {
        switch self {
        case .az: return "Nome (A–Z)"
        case .za: return "Nome (Z–A)"
        case .number: return "Número do canal"
        case .country: return "País"
        case .status: return "Link funcionando primeiro"
        case .favorites: return "Favoritos primeiro"
        case .recent: return "Vistos recentemente"
        }
    }
}

// 📘 LiveListView: lista de canais ao vivo com busca, filtros (país, tipo) e ordenação.
struct LiveListView: View {
    let cat: Category
    @Environment(AppStore.self) private var store
    @AppStorage("greedy.country") private var country = "all"
    @State private var genre = "all"
    @State private var sortRaw = LiveSort.az.rawValue
    @State private var query = ""
    @State private var showPlayer = false

    private var sort: LiveSort { LiveSort(rawValue: sortRaw) ?? .az }
    private var genres: [String] {
        Array(Set(store.channels.filter { cat.contains($0) }.flatMap { [$0.group] + $0.types }))
            .filter { $0 != "Filmes" && $0 != "Séries" }
            .sorted { (Classifier.order.firstIndex(of: $0) ?? 99, $0) < (Classifier.order.firstIndex(of: $1) ?? 99, $1) }
    }
    // 📘 canais da aba no país escolhido (antes do filtro de categoria) e quantos há em cada categoria
    private var liveBase: [Channel] {
        store.channels.filter { c in
            cat.contains(c) && (country == "all" || (country == "INT" ? !["BR", "US"].contains(c.country) : c.country == country))
        }
    }
    private var genreCounts: [VODListView.GenreCount] {
        let base = liveBase
        return genres.compactMap { g in
            let n = base.filter { $0.belongs(to: g) }.count
            return n > 0 ? VODListView.GenreCount(name: g, count: n) : nil
        }
    }
    private var items: [Channel] {
        var list = store.channels.filter { c in
            cat.contains(c) && (country == "all" || (country == "INT" ? !["BR", "US"].contains(c.country) : c.country == country))
                && (genre == "all" || c.belongs(to: genre))
        }
        if !query.isEmpty {
            list = list.filter { $0.name.localizedCaseInsensitiveContains(query)
                || (store.nowNext($0).first?.title.localizedCaseInsensitiveContains(query) ?? false) }
        }
        let rank: [LinkState?: Int] = [.ok: 0, .geo: 1, nil: 2, .bad: 3, .off: 4]
        let recent = Dictionary(store.recents.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let name: (Channel, Channel) -> Bool = { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        switch sort {
        case .az: return list.sorted(by: name)
        case .za: return list.sorted { name($1, $0) }
        case .number: return list.sorted { $0.number < $1.number }
        case .country: return list.sorted { ($0.country, $0.name.lowercased()) < ($1.country, $1.name.lowercased()) }
        case .status: return list.sorted { (rank[store.linkStatus[$0.url]] ?? 2, $0.name.lowercased()) < (rank[store.linkStatus[$1.url]] ?? 2, $1.name.lowercased()) }
        case .favorites: return list.sorted { (store.favorites.contains($0.url) ? 0 : 1, $0.name.lowercased()) < (store.favorites.contains($1.url) ? 0 : 1, $1.name.lowercased()) }
        case .recent: return list.sorted { (recent[$0.url] ?? 9999, $0.name.lowercased()) < (recent[$1.url] ?? 9999, $1.name.lowercased()) }
        }
    }

    var body: some View {
        let list = items
        Group {
            if list.isEmpty {
                ContentUnavailableView("Nada aqui", systemImage: "magnifyingglass", description: Text("Tente outro filtro."))
            } else {
                List(list) { c in
                    Button { store.play(c, queue: list); showPlayer = true } label: { ChannelRow(channel: c) }
                        .greedyRow()
                        .swipeActions {
                            Button { store.toggleFavorite(c) } label: {
                                Label("Favorito", systemImage: store.favorites.contains(c.url) ? "star.slash" : "star")
                            }.tint(.yellow)
                        }
                }
                .listStyle(.plain)
            }
        }
        .searchable(text: $query, prompt: cat == .tv ? "Buscar canal ou programa" : "Buscar canal")
        .safeAreaInset(edge: .top) {
          VStack(spacing: 0) {
            // 📘 categorias dos canais (Notícias, Esportes, Infantil...) como botões, com a quantidade — igual ao app web
            if cat == .tv && !genres.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach([VODListView.GenreCount(name: "all", count: liveBase.count)] + genreCounts) { g in
                            Button { genre = g.name } label: {
                                Text("\(g.name == "all" ? "Todos" : g.name) \(g.count)").font(.subheadline.weight(genre == g.name ? .semibold : .regular))
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .background(genre == g.name ? Color.white : Color.white.opacity(0.12), in: Capsule())
                                    .foregroundStyle(genre == g.name ? Theme.red : Color.white)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 10).padding(.vertical, 6)
                }
            }
            HStack(spacing: 8) {
                Picker("País", selection: $country) {
                    Text("Todos os países").tag("all"); Text("🇧🇷 Brasil").tag("BR"); Text("🇺🇸 EUA").tag("US"); Text("🌎 Outros países").tag("INT")
                }
                Picker("Ordenar", selection: $sortRaw) {
                    ForEach(LiveSort.allCases) { Text($0.label).tag($0.rawValue) }
                }
            }
            .pickerStyle(.menu).font(.subheadline).frame(maxWidth: .infinity)
            .padding(.vertical, 4)
          }
          .background(Theme.bar)
        }
        .onAppear { sortRaw = UserDefaults.standard.string(forKey: "greedy.sort.\(cat.rawValue)") ?? LiveSort.az.rawValue }
        .onChange(of: sortRaw) { _, v in UserDefaults.standard.set(v, forKey: "greedy.sort.\(cat.rawValue)") }
        .fullScreenCover(isPresented: $showPlayer) { PlayerScreen() }
    }
}

// MARK: - Sob demanda (Internet Archive)

// 📘 VODSort: opções de ordenação dos filmes/séries (popularidade, título, ano).
enum VODSort: String, CaseIterable, Identifiable {
    case popular, az, za, newest, oldest, favorites
    var id: String { rawValue }
    var label: String {
        switch self {
        case .popular: return "Mais populares"
        case .az: return "Nome (A–Z)"
        case .za: return "Nome (Z–A)"
        case .newest: return "Ano (mais novo)"
        case .oldest: return "Ano (mais antigo)"
        case .favorites: return "Favoritos primeiro"
        }
    }
}

// 📘 VODListView: lista de filmes/séries/desenhos/clipes sob demanda com busca, filtros de fonte e década.
struct VODListView: View {
    let kind: String
    @Environment(AppStore.self) private var store
    @State private var sortRaw = VODSort.popular.rawValue
    @State private var decade = 0
    @State private var source = "all"
    @State private var genre = "Todos"                  // 📘 categoria por gênero (usa os gêneros gravados pelo TMDB)
    @State private var query = ""
    @State private var showPlayer = false
    @State private var loadingID: String?
    @State private var tmdbRef: TMDB.Ref?
    @State private var tmdbItem: IAItem?

    private var all: [IAItem] {
        switch kind { case "series": return store.vodSeries; case "desenhos": return store.vodDesenhos; case "clipes": return store.vodClipes; default: return store.vodFilmes }
    }
    // 📘 Botões de categoria: cada um junta os nomes que o TMDB usa (pt-BR e inglês) para o mesmo gênero.
    static let genreChips: [(String, String)] = [
        ("Ação", "ação|action|action & adventure"), ("Aventura", "aventura|adventure|action & adventure"), ("Comédia", "comédia|comedy"),
        ("Drama", "drama"), ("Romance", "romance"), ("Suspense", "mistério|mystery|suspense"), ("Thriller", "thriller"),
        ("Terror", "terror|horror"), ("Crime", "crime"), ("Ficção científica", "ficção científica|science fiction|sci-fi & fantasy|fantasia|fantasy"),
        ("Faroeste", "faroeste|western"), ("Guerra", "guerra|war|war & politics"), ("Infantil", "família|family|animação|animation|kids|infantil"),
        ("Documentário", "documentário|documentary"), ("Musical", "música|music"), ("História", "história|history")]
    // 📘 Compara gênero a gênero (a lista do TMDB vem como "Comédia, Romance"): "Animação" não conta como "Ação".
    static func matches(_ genre: String?, _ alts: String) -> Bool {
        let opts = Set(alts.split(separator: "|").map { String($0) })
        return (genre ?? "").split(separator: ",").contains { opts.contains($0.trimmingCharacters(in: .whitespaces).lowercased()) }
    }
    // 📘 Só mostra as categorias que têm pelo menos um título nesta aba, com a contagem.
    struct GenreCount: Identifiable { let name: String; let count: Int; var id: String { name } }
    private var availableGenres: [GenreCount] {
        VODListView.genreChips.compactMap { chip in
            let n = all.filter { VODListView.matches($0.genre, chip.1) }.count
            return n > 0 ? GenreCount(name: chip.0, count: n) : nil
        }
    }
    private var decades: [Int] { Array(Set(all.compactMap { $0.year > 0 ? $0.year / 10 * 10 : nil })).sorted() }
    private var items: [IAItem] {
        let gx = VODListView.genreChips.first { $0.0 == genre }?.1
        var list = all.filter { (decade == 0 || ($0.year / 10 * 10) == decade)
            && (source == "all" || ($0.source ?? "ia") == source)
            && (gx == nil || VODListView.matches($0.genre, gx!)) }
        if !query.isEmpty { list = list.filter { $0.title.localizedCaseInsensitiveContains(query) || ($0.subtitle?.localizedCaseInsensitiveContains(query) ?? false) } }
        let name: (IAItem, IAItem) -> Bool = { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        switch VODSort(rawValue: sortRaw) ?? .popular {
        case .popular: return list.sorted { $0.downloads > $1.downloads }
        case .az: return list.sorted(by: name)
        case .za: return list.sorted { name($1, $0) }
        case .newest: return list.sorted { $0.year > $1.year }
        case .oldest: return list.sorted { ($0.year == 0 ? 9999 : $0.year) < ($1.year == 0 ? 9999 : $1.year) }
        case .favorites: return list.sorted { (store.favorites.contains($0.favKey) ? 0 : 1, $0.downloads * -1) < (store.favorites.contains($1.favKey) ? 0 : 1, $1.downloads * -1) }
        }
    }

    var body: some View {
        let list = items
        Group {
            if all.isEmpty {
                ContentUnavailableView {
                    Label("Carregando acervo", systemImage: "film.stack")
                } description: {
                    Text("Filmes e séries em domínio público do Internet Archive. Precisa de internet.")
                } actions: {
                    Button("Tentar de novo") { Task { await store.refreshVOD() } }
                }
            } else {
                List(list) { item in
                    Group {
                        if kind == "series" {
                            NavigationLink { EpisodesView(item: item) } label: { VODRow(item: item, loading: false) }
                        } else {
                            Button {
                                loadingID = item.id
                                Task {
                                    if TMDB.enabled, kind != "clipes", let r = await TMDB.find(title: item.title, year: item.year, type: "movie", cacheKey: item.favKey) {
                                        tmdbItem = item; tmdbRef = r
                                    } else if await store.playMovie(item) { showPlayer = true }
                                    loadingID = nil
                                }
                            } label: { VODRow(item: item, loading: loadingID == item.id) }
                        }
                    }
                    .greedyRow()
                    .contextMenu {
                        if TMDB.enabled && kind != "clipes" {
                            Button { Task { if let r = await TMDB.find(title: item.title, year: item.year, type: kind == "series" ? "tv" : "movie", cacheKey: item.favKey) { tmdbItem = kind == "series" ? nil : item; tmdbRef = r } } } label: {
                                Label("Informações (TMDB)", systemImage: "info.circle")
                            }
                        }
                    }
                    .swipeActions {
                        Button { store.toggleFavorite(key: item.favKey) } label: {
                            Label("Favorito", systemImage: store.favorites.contains(item.favKey) ? "star.slash" : "star")
                        }.tint(.yellow)
                    }
                }
                .listStyle(.plain)
            }
        }
        .searchable(text: $query, prompt: kind == "series" ? "Buscar série (Enter busca no acervo todo)" : kind == "desenhos" ? "Buscar desenho" : kind == "clipes" ? "Buscar clipe ou artista" : "Buscar filme (Enter busca no acervo todo)")
        .onSubmit(of: .search) { let q = query; if kind == "filmes" || kind == "series" { Task { await store.searchVOD(kind, q) } } }
        .safeAreaInset(edge: .top) {
          VStack(spacing: 0) {
            if kind != "clipes" && !availableGenres.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach([GenreCount(name: "Todos", count: all.count)] + availableGenres) { g in
                            Button { genre = g.name } label: {
                                Text("\(g.name) \(g.count)").font(.subheadline.weight(genre == g.name ? .semibold : .regular))
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .background(genre == g.name ? Color.white : Color.white.opacity(0.12), in: Capsule())
                                    .foregroundStyle(genre == g.name ? Theme.red : Color.white)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 10).padding(.vertical, 6)
                }
            }
            HStack(spacing: 8) {
                if kind == "filmes" || kind == "desenhos" {
                    Picker("Fonte", selection: $source) {
                        Text("Todas as fontes").tag("all"); Text("Internet Archive").tag("ia")
                        Text("WikiFlix").tag("wd"); Text("Library of Congress").tag("loc"); Text("GitHub (organizado)").tag("repo")
                    }
                }
                Picker("Década", selection: $decade) {
                    Text(kind == "desenhos" ? "Todas (até 2000)" : "Todas as décadas").tag(0)
                    ForEach(decades, id: \.self) { Text("Anos \(String($0))").tag($0) }
                }
                Picker("Ordenar", selection: $sortRaw) {
                    ForEach(VODSort.allCases) { Text($0.label).tag($0.rawValue) }
                }
            }
            .pickerStyle(.menu).font(.subheadline).frame(maxWidth: .infinity)
            .padding(.vertical, 4)
          }.background(Theme.bar)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Section("Cinema brasileiro grátis (site oficial)") {
                        ForEach(PublicSource.brazilLinks.indices, id: \.self) { i in
                            let link = PublicSource.brazilLinks[i]
                            if let u = URL(string: link.1) { Link(link.0, destination: u) }
                        }
                    }
                } label: { Label("Brasil", systemImage: "flag") }
            }
        }
        .sheet(item: $tmdbRef) { r in
            TMDBDetailView(ref: r, playLabel: "Assistir grátis", play: tmdbItem.map { item in { Task { if await store.playMovie(item) { showPlayer = true } } } })
        }
        .onAppear { sortRaw = UserDefaults.standard.string(forKey: "greedy.sort.vod.\(kind)") ?? VODSort.popular.rawValue }
        .onChange(of: sortRaw) { _, v in UserDefaults.standard.set(v, forKey: "greedy.sort.vod.\(kind)") }
        .fullScreenCover(isPresented: $showPlayer) { PlayerScreen() }
    }
}

// 📘 VODRow: uma linha da lista sob demanda (pôster, título, ano, fonte).
struct VODRow: View {
    @Environment(AppStore.self) private var store
    let item: IAItem
    let loading: Bool
    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: item.thumb) { img in img.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.15) }
                .frame(width: 54, height: 72).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).lineLimit(2)
                Text(item.kind == "clipes" ? [item.subtitle ?? "", item.year > 0 ? String(item.year) : ""].filter { !$0.isEmpty }.joined(separator: " · ")
                     : (item.year > 0 ? String(item.year) : "Ano desconhecido") + (item.kind == "series" ? "" : " · \(item.sourceLabel)"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if loading { ProgressView() }
            if store.favorites.contains(item.favKey) { Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption) }
        }
        .contentShape(Rectangle())
    }
}

// 📘 EpisodesView: tela de episódios de uma série; toque para tocar.
struct EpisodesView: View {
    let item: IAItem
    @Environment(AppStore.self) private var store
    @State private var eps: [Channel]?
    @State private var showPlayer = false

    var body: some View {
        Group {
            if let eps {
                if eps.isEmpty {
                    ContentUnavailableView("Sem episódios em MP4", systemImage: "film", description: Text("Esse item não tem vídeos compatíveis."))
                } else {
                    List(eps) { ep in
                        Button { store.play(ep, queue: eps); showPlayer = true } label: {
                            HStack {
                                Text("\(ep.number)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 30, alignment: .trailing)
                                Text(ep.name).lineLimit(2)
                                Spacer()
                                if store.current?.url == ep.url { Image(systemName: "play.fill").foregroundStyle(Theme.gold) }
                            }
                        }
                        .greedyRow()
                    }
                    .listStyle(.plain)
                }
            } else {
                ProgressView("Carregando episódios…")
            }
        }
        .greedyScreen()
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { if eps == nil { eps = await store.episodes(item) } }
        .fullScreenCover(isPresented: $showPlayer) { PlayerScreen() }
    }
}

// MARK: - Favoritos

// 📘 FavoritesView: seus favoritos (botão estrela na aba TV).
struct FavoritesView: View {
    @Environment(AppStore.self) private var store
    @State private var showPlayer = false
    var body: some View {
        Group {
            let live = store.favoriteChannels
            let vod = (store.vodFilmes + store.vodSeries).filter { store.favorites.contains($0.favKey) }
            List {
                if live.isEmpty && vod.isEmpty {
                    Text("Deslize qualquer canal, filme ou série para a esquerda para favoritar.").foregroundStyle(.secondary)
                }
                if !live.isEmpty {
                    Section("Canais") {
                        ForEach(live) { c in
                            Button { store.play(c, queue: live); showPlayer = true } label: { ChannelRow(channel: c) }
                                .greedyRow()
                        }
                    }
                }
                if !vod.isEmpty {
                    Section("Filmes e séries") {
                        ForEach(vod) { item in
                            if item.kind == "series" {
                                NavigationLink { EpisodesView(item: item) } label: { VODRow(item: item, loading: false) }
                            } else {
                                Button { Task { if await store.playMovie(item) { showPlayer = true } } } label: { VODRow(item: item, loading: false) }
                            }
                        }
                    }
                }
            }
            .greedyScreen()
            .navigationTitle("Favoritos")
            .fullScreenCover(isPresented: $showPlayer) { PlayerScreen() }
        }
    }
}

// MARK: - Linhas

// 📘 ChannelRow: uma linha de canal — logo, número, nome, "agora no ar" do guia e bolinha de status do link.
struct ChannelRow: View {
    @Environment(AppStore.self) private var store
    let channel: Channel

    private var dot: Color {
        switch store.linkStatus[channel.url] {
        case .ok: return .green
        case .geo: return .yellow
        case .off: return .red
        case .bad: return .purple
        case nil: return .gray
        }
    }

    // 📘 linha no estilo "Lista de Canais": logo num retângulo escuro, número + nome, e "Agora" em dourado.
    //    O pontinho de status só aparece quando há problema (fora do ar, bloqueio geográfico, link ruim).
    var body: some View {
        HStack(spacing: 12) {
            ChannelLogo(channel: channel).frame(width: 68, height: 40)
                .overlay(alignment: .bottomTrailing) {
                    if let s = store.linkStatus[channel.url], s != .ok {
                        Circle().fill(dot).frame(width: 9, height: 9).overlay(Circle().stroke(Theme.deep, lineWidth: 2)).offset(x: 3, y: 3)
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                (Text("\(channel.number)  ").foregroundStyle(Color.white.opacity(0.65)).font(.subheadline.monospacedDigit().weight(.semibold))
                    + Text(channel.name).font(.body.weight(.semibold)).foregroundStyle(.white))
                    .lineLimit(1)
                if let now = store.nowNext(channel).first {
                    (Text("Agora: ").foregroundStyle(Theme.gold) + Text(now.title).foregroundStyle(Theme.soft)).font(.caption).lineLimit(1)
                } else {
                    Text("\(channel.flag) \(channel.group)").font(.caption).foregroundStyle(Theme.soft).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if store.favorites.contains(channel.url) { Image(systemName: "star.fill").foregroundStyle(Theme.gold).font(.caption) }
            if store.current?.url == channel.url { Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(.white) }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

// 📘 ChannelLogo: baixa e mostra o logo do canal (com letra inicial se não houver logo).
struct ChannelLogo: View {
    let channel: Channel
    var body: some View {
        RoundedRectangle(cornerRadius: 7).fill(Color.black.opacity(0.30))
            .overlay {
                if let s = channel.logo, let u = URL(string: s) {
                    AsyncImage(url: u) { img in img.resizable().scaledToFit().padding(3) } placeholder: { initials }
                } else { initials }
            }
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.10), lineWidth: 1))
    }
    private var initials: some View {
        Text(channel.name.split(separator: " ").prefix(2).compactMap(\.first).map { String($0) }.joined().uppercased())
            .font(.caption.bold()).foregroundStyle(.white)
    }
}
