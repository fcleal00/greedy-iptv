import SwiftUI
import AVKit

// 📘 PlayerView: embrulha o player nativo da Apple (AVPlayerViewController) para usar em SwiftUI — suporta
// 📘 Picture-in-Picture, AirPlay e legendas.
struct PlayerView: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        vc.allowsPictureInPicturePlayback = true
        vc.canStartPictureInPictureAutomaticallyFromInline = true
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        if vc.player !== player { vc.player = player }
    }
}

// 📘 PlayerScreen: a tela cheia do player — vídeo, nome do canal, agora/a seguir, trocar canal e aviso de erro.
struct PlayerScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            PlayerView(player: store.player)
                .aspectRatio(16/9, contentMode: .fit)
                .overlay { if let err = store.playError { errorOverlay(err) } }
                // Deslize para cima/baixo no vídeo para zapear
                .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { v in
                    if abs(v.translation.height) > abs(v.translation.width) {
                        store.step(v.translation.height < 0 ? 1 : -1)
                    }
                })

            if let c = store.current {
                HStack(spacing: 12) {
                    ChannelLogo(channel: c).frame(width: 56, height: 40)
                    VStack(alignment: .leading) {
                        Text("\(c.number) · \(c.name)").font(.headline).lineLimit(1)
                        Text("\(c.flag) \(c.group)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { store.toggleFavorite(c) } label: {
                        Image(systemName: store.favorites.contains(c.url) ? "star.fill" : "star")
                    }.tint(.yellow)
                    ShareLink(item: c.url) { Image(systemName: "square.and.arrow.up") }
                }
                .padding()

                if !c.isVOD { EPGNowNext(channel: c).padding(.horizontal).padding(.bottom, 8) }

                HStack {
                    Button { store.step(-1) } label: { Label("Anterior", systemImage: "chevron.up") }
                    Spacer()
                    Button { store.step(1) } label: { Label("Próximo", systemImage: "chevron.down") }
                }
                .buttonStyle(.bordered).padding(.horizontal)
            }

            ScrollViewReader { proxy in
                List(store.queue) { c in
                    Button { store.play(c) } label: { ChannelRow(channel: c) }
                        .id(c.url)
                        .listRowBackground(store.current?.url == c.url ? Color.red.opacity(0.18) : Color.clear)
                }
                .listStyle(.plain)
                .onAppear { if let u = store.current?.url { proxy.scrollTo(u, anchor: .center) } }
                .onChange(of: store.current?.url) { _, u in
                    if let u { withAnimation { proxy.scrollTo(u, anchor: .center) } }
                }
            }
        }
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.headline).padding(10).background(.ultraThinMaterial, in: Circle())
            }
            .padding(.leading, 12).padding(.top, 4)
        }
    }

    // 📘 errorOverlay(err): mensagem quando o link não toca (fora do ar ou bloqueado no país), com opção de tentar
    // 📘 de novo ou abrir no VLC.
    private func errorOverlay(_ err: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").font(.largeTitle)
            Text("Não foi possível reproduzir").font(.headline)
            Text(err).font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
            if let c = store.current, let vlc = URL(string: "vlc-x-callback://x-callback-url/stream?url=" + (c.url.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")) {
                Link("Abrir no VLC", destination: vlc).buttonStyle(.borderedProminent)
            }
        }
        .padding().frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.85))
    }
}

/// "Agora / A seguir" from the EPG, refreshed every 30 s.
// 📘 EPGNowNext: faixa com o programa atual e o próximo, embaixo do player.
struct EPGNowNext: View {
    @Environment(AppStore.self) private var store
    let channel: Channel
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let items = store.nowNext(channel)
            if let n = items.first {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Agora").font(.caption.bold()).foregroundStyle(.red)
                        Text("\(n.start.formatted(date: .omitted, time: .shortened))–\(n.stop.formatted(date: .omitted, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text(n.title).font(.subheadline.bold())
                    if let d = n.desc { Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    ProgressView(value: min(1, max(0, ctx.date.timeIntervalSince(n.start) / n.stop.timeIntervalSince(n.start)))).tint(Theme.gold)
                    if items.count > 1 {
                        Text("A seguir \(items[1].start.formatted(date: .omitted, time: .shortened)) · \(items[1].title)")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(channel.tvgID.isEmpty ? "Canal sem identificador de grade." : "Sem grade de programação para este canal.")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
