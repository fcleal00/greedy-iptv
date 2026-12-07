import SwiftUI
import AVFoundation
import BackgroundTasks

@main
struct GreedyIPTVApp: App {
    @State private var store = AppStore()
    @Environment(\.scenePhase) private var phase
    static let refreshID = "com.fredleal.GreedyIPTV.daily-refresh"

    init() {
        // Som mesmo com o iPhone no silencioso + Picture in Picture
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                CategoryView(cat: .tv).tabItem { Label("TV", systemImage: "tv") }
                CategoryView(cat: .filmes).tabItem { Label("Filmes", systemImage: "film") }
                CategoryView(cat: .series).tabItem { Label("Séries", systemImage: "play.tv") }
                CategoryView(cat: .desenhos).tabItem { Label("Desenhos", systemImage: "theatermasks") }
                CategoryView(cat: .clipes).tabItem { Label("Clipes", systemImage: "music.note.tv") }
                GuideView().tabItem { Label("Guia", systemImage: "calendar") }
                PlaylistsView().tabItem { Label("Listas", systemImage: "list.bullet.rectangle") }
            }
            .environment(store)
            .fullScreenCover(isPresented: Binding(get: { store.presentPlayer }, set: { store.presentPlayer = $0 })) {
                PlayerScreen().environment(store)
            }
            .tint(.red)
            .preferredColorScheme(.dark)
            .alert("Ops", isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(store.errorMessage ?? "") }
        }
        // Rotina diária 1: ao abrir o app, atualiza listas, tipos e grade se passou mais de 20 h
        .onChange(of: phase) { _, p in
            if p == .active { Task { await store.dailyRefresh(inBackground: false) } }
            if p == .background { Self.scheduleDailyRefresh() }
        }
        // Rotina diária 2: em segundo plano (o iOS escolhe o horário exato, perto das 5h)
        .backgroundTask(.appRefresh(Self.refreshID)) {
            Self.scheduleDailyRefresh()
            await store.dailyRefresh(inBackground: true)
        }
    }

    nonisolated static func scheduleDailyRefresh() {
        let req = BGAppRefreshTaskRequest(identifier: refreshID)
        req.earliestBeginDate = Calendar.current.nextDate(after: .now, matching: DateComponents(hour: 5), matchingPolicy: .nextTime)
        try? BGTaskScheduler.shared.submit(req)
    }
}
