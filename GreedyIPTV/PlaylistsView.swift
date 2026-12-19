import SwiftUI
import UniformTypeIdentifiers

// 📘 PlaylistsView: a aba Listas — TMDB (chave, idioma, região, Meus serviços), repositório GitHub, fontes
// 📘 grátis, guia de TV, consistência dos links e suas listas.
struct PlaylistsView: View {
    @Environment(AppStore.self) private var store
    @State private var sheet: Sheet?
    @State private var importing = false
    @State private var newGuide = ""
    @State private var tmdbKey = TMDB.key
    @AppStorage("greedy.tmdb.lang") private var tmdbLang = "pt-BR"
    @AppStorage("greedy.tmdb.region") private var tmdbRegion = "BR"
    @State private var tmdbStatus = ""
    // 📘 Sheet: quais janelas podem abrir a partir de Listas (Link, Xtream, Arquivo, relatório).
    enum Sheet: Identifiable { case link, xtream; var id: Self { self } }

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            List {
                Section {
                    ForEach(PublicSource.catalog) { s in
                        Toggle(isOn: Binding(
                            get: { store.enabledSources.contains(s.id) },
                            set: { on in
                                if on { store.enabledSources.insert(s.id) } else { store.enabledSources.remove(s.id) }
                                store.persist()
                            })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(s.flag) \(s.title)")
                                Text(s.urls[0]).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                    .lineLimit(2).textSelection(.enabled)
                            }
                        }
                    }
                    Toggle("Esconder canais com bloqueio geográfico", isOn: $store.hideGeo)
                    Toggle("Esconder canais fora do ar", isOn: $store.hideOffline)
                    TextField("Repositório GitHub (carregado ao abrir)", text: $store.customFeedURL)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit { store.persist() }
                    Button {
                        Task { await store.refreshPublic(checkStreams: true); await store.refreshVOD(); await store.refreshEPG() }
                    } label: {
                        HStack {
                            Label("Atualizar agora (canais, filmes, séries, grade e links)", systemImage: "arrow.clockwise")
                            Spacer()
                            if store.isRefreshingPublic { ProgressView() }
                        }
                    }
                    .disabled(store.isRefreshingPublic || (store.enabledSources.isEmpty && store.customFeedURL.isEmpty))
                } header: {
                    Text("Greedy grátis · fontes")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if let st = store.publicStatus { Text(st) }
                        if let d = store.lastPublicRefresh { Text("Listas: \(d.formatted(date: .abbreviated, time: .shortened))") }
                        if let d = store.lastEPG { Text("Grade: \(d.formatted(date: .abbreviated, time: .shortened)) · \(store.epg.count) canais com programação") }
                        Text("Só fontes abertas e legais: canais do Free-TV e iptv-org; tipos do iptv-org/database (sem conteúdo adulto); grade do iptv-org/epg; filmes e séries sob demanda do Internet Archive, só domínio público ou Creative Commons. Atualiza sozinho todo dia.")
                    }
                }
                .onChange(of: store.hideGeo) { store.settingsChanged() }
                .onChange(of: store.hideOffline) { store.settingsChanged() }

                Section {
                    SecureField("Chave da API (v3) ou token de leitura (v4)", text: $tmdbKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Picker("Idioma", selection: $tmdbLang) {
                        Text("Português (BR)").tag("pt-BR"); Text("English").tag("en-US"); Text("Español").tag("es-ES"); Text("Nederlands").tag("nl-NL")
                    }
                    Picker("Onde assistir em", selection: $tmdbRegion) {
                        Text("🇧🇷 Brasil").tag("BR"); Text("🇳🇱 Holanda").tag("NL"); Text("🇺🇸 EUA").tag("US"); Text("🇨🇦 Canadá").tag("CA"); Text("🇵🇹 Portugal").tag("PT")
                    }
                    Button("Salvar e testar") {
                        TMDB.key = tmdbKey.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard TMDB.enabled else { tmdbStatus = "Chave removida."; return }
                        tmdbStatus = "Testando…"
                        Task {
                            do { _ = try await TMDB.get("configuration"); tmdbStatus = "🟢 Chave funcionando." }
                            catch { tmdbStatus = "🔴 \(error.localizedDescription). Confira se copiou a chave inteira." }
                        }
                    }
                    NavigationLink { MyServicesView() } label: {
                        LabeledContent("Meus serviços de streaming", value: TMDB.mine.isEmpty ? "nenhum" : "\(TMDB.mine.count)")
                    }
                    .disabled(!TMDB.enabled)
                    Button("Limpar dados do TMDB", role: .destructive) { UserDefaults.standard.removeObject(forKey: "greedy.tmdb.match"); tmdbStatus = "Dados apagados." }
                    if !tmdbStatus.isEmpty { Text(tmdbStatus).font(.caption) }
                    Link("Pegar minha chave grátis no TMDB", destination: URL(string: "https://www.themoviedb.org/settings/api")!)
                } header: {
                    Text("TMDB (informações de filmes e séries)")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Adiciona pôster, sinopse, nota, elenco, trailer e \"onde assistir\" aos filmes, séries e programas do guia, e libera a aba Descobrir. O TMDB não tem vídeos. A chave fica guardada no Keychain deste iPhone.")
                        TMDBAttribution()
                    }
                }

                Section {
                    Toggle("Guia dos EUA (iptv-org/epg)", isOn: $store.useDefaultGuide)
                    Toggle("Guia indicado pela lista (x-tvg-url / Xtream)", isOn: $store.usePlaylistGuide)
                    ForEach(store.epgSources, id: \.self) { u in
                        Text(u).font(.caption.monospaced()).lineLimit(2)
                    }
                    .onDelete { store.epgSources.remove(atOffsets: $0); store.persist() }
                    HStack {
                        TextField("Adicionar guia XMLTV (.xml / .xml.gz)", text: $newGuide)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Adicionar") {
                            let u = newGuide.trimmingCharacters(in: .whitespaces)
                            guard u.hasPrefix("http"), !store.epgSources.contains(u) else { return }
                            store.epgSources.append(u); newGuide = ""; store.persist()
                            Task { await store.refreshEPG() }
                        }
                        .disabled(!newGuide.hasPrefix("http"))
                    }
                    ForEach(store.epgStatus) { st in
                        HStack(alignment: .top) {
                            Text(st.ok ? "🟢" : "🔴")
                            VStack(alignment: .leading) {
                                Text(st.displayURL).font(.caption2.monospaced()).lineLimit(1)
                                Text(st.ok ? "\(st.channels) canais · \(st.programmes) programas" : (st.error ?? "erro")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Button { Task { await store.refreshEPG() } } label: { Label("Recarregar guia", systemImage: "arrow.clockwise") }
                } header: {
                    Text("Guia de TV (XMLTV)")
                } footer: {
                    Text("O guia liga cada programa ao canal pelo tvg-id ou pelo nome, guarda as próximas 26 h e é atualizado todo dia. Lembretes chegam como notificação 1 minuto antes.")
                }
                .onChange(of: store.useDefaultGuide) { store.persist() }
                .onChange(of: store.usePlaylistGuide) { store.persist() }

                Section {
                    if let r = store.linkReport {
                        LabeledContent("Links testados", value: "\(r.total)")
                        LabeledContent("🟢 Respondendo", value: "\(r.ok)")
                        LabeledContent("🟡 Bloqueio geográfico", value: "\(r.geo)")
                        LabeledContent("🔴 Fora do ar", value: "\(r.off)")
                        LabeledContent("🟣 Links inválidos", value: "\(r.bad)")
                        LabeledContent("Duplicados removidos", value: "\(r.duplicates)")
                        LabeledContent("Adultos removidos", value: "\(r.adult)")
                    } else {
                        Text("Ainda não houve teste. Ele roda sozinho a cada atualização.").foregroundStyle(.secondary)
                    }
                    Button {
                        Task { await store.checkLinks(force: true) }
                    } label: {
                        HStack { Label("Testar todos os links agora", systemImage: "checkmark.shield"); Spacer(); if store.isCheckingLinks { ProgressView() } }
                    }
                    .disabled(store.isCheckingLinks)
                } header: {
                    Text("Consistência dos links")
                } footer: {
                    if let r = store.linkReport { Text("Último teste: \(r.at.formatted(date: .abbreviated, time: .shortened)). Roda a cada atualização de qualquer lista.") }
                }

                Section("Minhas listas") {
                    if store.playlists.isEmpty { Text("Nenhuma lista ainda.").foregroundStyle(.secondary) }
                    ForEach(store.playlists) { p in
                        Button { Task { await store.open(p, refresh: true) } } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(p.name)
                                    Text(p.id == PublicSource.playlistID ? "Já vem carregada · atualização diária" : p.remoteURL == nil ? "Arquivo local" : "Online · atualização diária")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if store.activeID == p.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(.red) }
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                    .onDelete { idx in idx.map { store.playlists[$0] }.forEach { store.delete($0) } }
                }
                Section("Adicionar") {
                    Button { sheet = .link } label: { Label("Link M3U", systemImage: "link") }
                    Button { sheet = .xtream } label: { Label("Login Xtream Codes", systemImage: "person.badge.key") }
                    Button { importing = true } label: { Label("Arquivo .m3u", systemImage: "doc") }
                }
            }
            .greedyScreen()
            .navigationTitle("Listas")
            .sheet(item: $sheet) { s in
                switch s {
                case .link: LinkForm()
                case .xtream: XtreamForm()
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "m3u") ?? .plainText, UTType(filenameExtension: "m3u8") ?? .plainText, .plainText]) { result in
                if case .success(let url) = result { store.importFile(url) }
            }
        }
    }
}

// 📘 LinkForm: formulário para adicionar uma lista M3U sua por link.
private struct LinkForm: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    var body: some View {
        NavigationStack {
            Form {
                TextField("https://…/lista.m3u", text: $url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Nome (opcional)", text: $name)
            }
            .navigationTitle("Link M3U")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Adicionar") { let n = name, u = url; dismiss(); Task { await store.addRemote(name: n, url: u) } }
                        .disabled(URL(string: url)?.scheme == nil)
                }
            }
        }
    }
}

// 📘 XtreamForm: formulário para um serviço Xtream contratado (servidor, usuário, senha).
private struct XtreamForm: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var server = ""
    @State private var user = ""
    @State private var pass = ""
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("http://servidor:porta", text: $server).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Usuário", text: $user).textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.username)
                    SecureField("Senha", text: $pass).textContentType(.password)
                } footer: { Text("Dados do seu provedor. Ficam salvos só neste iPhone.") }
            }
            .navigationTitle("Xtream Codes")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Conectar") { let s = server, u = user, p = pass; dismiss(); Task { await store.addXtream(server: s, user: u, pass: p) } }
                        .disabled(server.isEmpty || user.isEmpty || pass.isEmpty)
                }
            }
        }
    }
}
