import SwiftUI

/// TV guide from XMLTV: what's on at a chosen time, per-channel schedule, programme details and reminders.
// 📘 GuideView: a aba Guia — grade de horários (faixas de 30 min) com os canais na vertical.
struct GuideView: View {
    @Environment(AppStore.self) private var store
    @State private var slot = 0                 // 0 = agora, n = +n × 30 min
    @State private var scope = "all"
    @State private var query = ""
    @State private var selected: GuidePick?
    @State private var showPlayer = false

    private var time: Date {
        guard slot > 0 else { return Date() }
        let cal = Calendar.current, now = Date()
        let base = cal.date(bySetting: .minute, value: cal.component(.minute, from: now) < 30 ? 0 : 30, of: now) ?? now
        return base.addingTimeInterval(Double(slot) * 1800)
    }
    private var slots: [Int] { Array(0...48) }
    private func label(_ n: Int) -> String {
        if n == 0 { return "Agora" }
        let cal = Calendar.current, now = Date()
        let base = cal.date(bySetting: .minute, value: cal.component(.minute, from: now) < 30 ? 0 : 30, of: now) ?? now
        let d = base.addingTimeInterval(Double(n) * 1800)
        return (cal.isDateInToday(d) ? "" : "Amanhã ") + d.formatted(date: .omitted, time: .shortened)
    }

    private var rows: [GuideItem] {
        let q = query
        return store.guideChannels.filter { c in
            switch scope {
            case "fav": if !store.favorites.contains(c.url) { return false }
            case "BR", "US": if c.country != scope { return false }
            case "INT": if ["BR", "US"].contains(c.country) { return false }
            case "tv", "filmes", "series", "clipes": if !(Category(rawValue: scope)?.contains(c) ?? true) { return false }
            default: break
            }
            guard !q.isEmpty else { return true }
            return c.name.localizedCaseInsensitiveContains(q)
                || store.schedule(c).contains { $0.stop > Date() && $0.title.localizedCaseInsensitiveContains(q) }
        }
        .map { GuideItem(channel: $0, programme: store.programme($0, at: time)) }
    }

    var body: some View {
        NavigationStack {
            let list = rows
            Group {
                if store.epg.isEmpty {
                    ContentUnavailableView {
                        Label("Guia ainda vazio", systemImage: "calendar")
                    } description: {
                        Text("O guia vem de arquivos XMLTV. Adicione fontes em Listas → Guia de TV (XMLTV).")
                    } actions: {
                        Button("Carregar guia agora") { Task { await store.refreshEPG() } }
                    }
                } else if list.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    List(list) { row in
                        NavigationLink { ScheduleView(channel: row.channel) } label: { GuideRow(channel: row.channel, programme: row.programme, at: time) }
                            .greedyRow()
                    }
                    .listStyle(.plain)
                    .refreshable { await store.refreshEPG() }
                }
            }
            .greedyScreen()
            .navigationTitle("Guia de TV")
            .searchable(text: $query, prompt: "Buscar programa ou canal")
            .safeAreaInset(edge: .top) {
                HStack(spacing: 8) {
                    Picker("Horário", selection: $slot) { ForEach(slots, id: \.self) { Text(label($0)).tag($0) } }
                    Picker("Canais", selection: $scope) {
                        Text("Todos os canais").tag("all"); Text("★ Favoritos").tag("fav")
                        Text("TV").tag("tv"); Text("Canais de filmes").tag("filmes"); Text("Canais de séries").tag("series"); Text("Canais de música").tag("clipes")
                        Text("🇧🇷 Brasil").tag("BR"); Text("🇺🇸 EUA").tag("US"); Text("🌎 Outros").tag("INT")
                    }
                }
                .pickerStyle(.menu).font(.subheadline).frame(maxWidth: .infinity)
                .padding(.vertical, 4).background(Theme.bar)
            }
        }
    }
}

// 📘 GuidePick / GuideItem: o programa tocado na grade (para abrir o detalhe).
struct GuidePick: Identifiable { let id = UUID(); let channel: Channel; let programme: Programme }
struct GuideItem: Identifiable { let channel: Channel; let programme: Programme?; var id: String { channel.url } }

// 📘 GuideRow: uma linha da grade = um canal e seus programas lado a lado.
struct GuideRow: View {
    let channel: Channel
    let programme: Programme?
    let at: Date
    var body: some View {
        HStack(spacing: 12) {
            ChannelLogo(channel: channel).frame(width: 52, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(channel.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let p = programme {
                    Text(p.title).font(.subheadline.bold()).lineLimit(1)
                    HStack(spacing: 6) {
                        Text("\(p.start.formatted(date: .omitted, time: .shortened))–\(p.stop.formatted(date: .omitted, time: .shortened))")
                        if let e = p.episode { Text(e) }
                        if p.isLive { Text("AO VIVO").foregroundStyle(.red).bold() }
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                    if p.isLive {
                        ProgressView(value: min(1, max(0, Date().timeIntervalSince(p.start) / p.stop.timeIntervalSince(p.start)))).tint(Theme.gold)
                    }
                } else {
                    Text("Sem programação nesse horário").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Full schedule of one channel (next 26 h), grouped by day.
// 📘 ScheduleView: programação completa de um canal, dia a dia.
struct ScheduleView: View {
    let channel: Channel
    @Environment(AppStore.self) private var store
    @State private var picked: Programme?
    @State private var showPlayer = false

    var body: some View {
        let items = store.schedule(channel).filter { $0.stop > Date().addingTimeInterval(-3600) }
        let days = Dictionary(grouping: items) { Calendar.current.startOfDay(for: $0.start) }
        ScrollViewReader { proxy in
            List {
                ForEach(days.keys.sorted(), id: \.self) { day in
                    Section(Calendar.current.isDateInToday(day) ? "Hoje" : Calendar.current.isDateInTomorrow(day) ? "Amanhã" : day.formatted(date: .complete, time: .omitted)) {
                        ForEach(days[day] ?? [], id: \.self) { p in
                            Button { picked = p } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    Text(p.start.formatted(date: .omitted, time: .shortened))
                                        .font(.subheadline.monospacedDigit()).foregroundStyle(p.isLive ? .red : .secondary).frame(width: 54, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(p.title).font(.subheadline.bold()).foregroundStyle(p.stop < Date() ? .secondary : .primary)
                                        if let s = [p.episode, p.subTitle].compactMap({ $0 }).joined(separator: " · ").nilIfEmpty {
                                            Text(s).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if store.hasReminder(channel, p) { Image(systemName: "bell.fill").foregroundStyle(.yellow).font(.caption) }
                                    if p.isLive { Text("AO VIVO").font(.caption2.bold()).foregroundStyle(.red) }
                                }
                            }
                            .id(p.start)
                        }
                    }
                }
            }
            .onAppear { if let live = items.first(where: { $0.isLive }) { proxy.scrollTo(live.start, anchor: .top) } }
        }
        .greedyScreen()
        .navigationTitle(channel.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { store.play(channel, queue: [channel]); showPlayer = true } label: { Label("Assistir", systemImage: "play.fill") }
        }
        .sheet(item: $picked) { p in ProgrammeDetail(channel: channel, programme: p) { picked = nil; store.play(channel, queue: [channel]); showPlayer = true } }
        .fullScreenCover(isPresented: $showPlayer) { PlayerScreen() }
    }
}

// 📘 Extensões pequenas: Programme ganha id para listas; String ganha um ajuste de texto usado na grade.
extension Programme: Identifiable { var id: Date { start } }
extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }

// 📘 ProgrammeDetail: detalhe do programa — sinopse, horário, botão de lembrete e botão TMDB (pôster/elenco).
struct ProgrammeDetail: View {
    let channel: Channel
    let programme: Programme
    let watch: () -> Void
    @Environment(AppStore.self) private var store
    @State private var tmdbRef: TMDB.Ref?
    @State private var notFound = false

    var body: some View {
        let p = programme
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let i = p.icon, let u = URL(string: i) {
                        AsyncImage(url: u) { $0.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.1) }
                            .frame(maxWidth: .infinity).frame(height: 180).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    Text("\(channel.name) · \(p.start.formatted(date: .abbreviated, time: .shortened))–\(p.stop.formatted(date: .omitted, time: .shortened)) · \(p.durationMinutes) min")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(p.title).font(.title2.bold())
                    if let s = [p.episode, p.subTitle].compactMap({ $0 }).joined(separator: " · ").nilIfEmpty { Text(s).foregroundStyle(.secondary) }
                    if let cats = p.categories, !cats.isEmpty || p.rating != nil {
                        HStack { ForEach(cats + (p.rating.map { [$0] } ?? []), id: \.self) { Text($0).font(.caption).padding(.horizontal, 8).padding(.vertical, 3).background(.quaternary, in: Capsule()) } }
                    }
                    if let d = p.desc { Text(d) }
                    HStack {
                        Button(action: watch) { Label(p.isLive ? "Assistir agora" : "Assistir o canal", systemImage: "play.fill") }
                            .buttonStyle(.borderedProminent)
                        if p.start > Date() {
                            Button { Task { await store.toggleReminder(channel, p) } } label: {
                                Label(store.hasReminder(channel, p) ? "Cancelar lembrete" : "Lembrar", systemImage: store.hasReminder(channel, p) ? "bell.slash" : "bell")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.top, 6)
                    if TMDB.enabled {
                        Button { Task { if let r = await TMDB.findMulti(p.title) { tmdbRef = r } else { notFound = true } } } label: {
                            Label(notFound ? "Não encontrado no TMDB" : "Mais informações (TMDB)", systemImage: "film.stack")
                        }
                        .buttonStyle(.bordered).disabled(notFound)
                    }
                }
                .padding()
            }
            .sheet(item: $tmdbRef) { r in TMDBDetailView(ref: r, playLabel: "Assistir no canal", play: watch) }
            .presentationDetents([.medium, .large])
        }
    }
}
