import SwiftUI
import UIKit

// 📘 Theme: o visual vermelho "sala de TV" do Greedy (o mesmo do app web, da TV Android e do Roku).
//    Cores num lugar só: mude aqui para trocar o tema do app inteiro.
//    - background: degradê vermelho atrás de todas as telas
//    - bar: faixa vermelho-escura dos filtros (país, gênero, ordenar)
//    - row: fundo translúcido das linhas das listas
//    - applyUIKit(): pinta as barras do sistema (título, abas embaixo, seletores) — chamado ao abrir o app
enum Theme {
    static let red = Color(red: 0.60, green: 0.07, blue: 0.10)
    static let bright = Color(red: 0.82, green: 0.13, blue: 0.17)
    static let deep = Color(red: 0.23, green: 0.02, blue: 0.03)
    static let gold = Color(red: 1.00, green: 0.82, blue: 0.40)
    static let soft = Color(red: 0.95, green: 0.79, blue: 0.80)
    static let bar = Color(red: 0.30, green: 0.03, blue: 0.05).opacity(0.94)
    static let row = Color.black.opacity(0.16)

    static var background: some View {
        LinearGradient(colors: [bright, red, deep], startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
    }

    static func applyUIKit() {
        let barRed = UIColor(red: 0.30, green: 0.03, blue: 0.05, alpha: 0.96)
        let white = UIColor.white

        let navEdge = UINavigationBarAppearance()
        navEdge.configureWithTransparentBackground()
        navEdge.titleTextAttributes = [.foregroundColor: white]
        navEdge.largeTitleTextAttributes = [.foregroundColor: white]
        let navScrolled = UINavigationBarAppearance()
        navScrolled.configureWithOpaqueBackground()
        navScrolled.backgroundColor = barRed
        navScrolled.titleTextAttributes = [.foregroundColor: white]
        navScrolled.largeTitleTextAttributes = [.foregroundColor: white]
        UINavigationBar.appearance().standardAppearance = navScrolled
        UINavigationBar.appearance().compactAppearance = navScrolled
        UINavigationBar.appearance().scrollEdgeAppearance = navEdge

        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = UIColor(red: 0.23, green: 0.02, blue: 0.03, alpha: 1)
        for layout in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance] {
            layout.normal.iconColor = UIColor(white: 1, alpha: 0.55)
            layout.normal.titleTextAttributes = [.foregroundColor: UIColor(white: 1, alpha: 0.55)]
            layout.selected.iconColor = white
            layout.selected.titleTextAttributes = [.foregroundColor: white]
        }
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        let seg = UISegmentedControl.appearance()
        seg.selectedSegmentTintColor = white
        seg.backgroundColor = UIColor(white: 0, alpha: 0.25)
        seg.setTitleTextAttributes([.foregroundColor: UIColor(red: 0.60, green: 0.07, blue: 0.10, alpha: 1)], for: .selected)
        seg.setTitleTextAttributes([.foregroundColor: white], for: .normal)
    }
}

extension View {
    // 📘 greedyScreen(): fundo vermelho por trás das listas de uma tela
    func greedyScreen() -> some View {
        self.scrollContentBackground(.hidden).background(Theme.background)
    }
    // 📘 greedyRow(): fundo translúcido e divisória clara para cada linha de lista
    func greedyRow() -> some View {
        self.listRowBackground(Theme.row).listRowSeparatorTint(Color.white.opacity(0.10))
    }
}
