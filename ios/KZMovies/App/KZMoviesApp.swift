import SwiftUI
import UIKit

@main
struct KZMoviesApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()

    init() {
        Self.configureAppearance()
    }

    var body: some Scene {
        WindowGroup {
            RootContentView(syncManager: appState.cloudSyncManager)
                .environmentObject(appState)
                .environment(\.cinemaAccent, appState.resolvedAccent)
                .preferredColorScheme(.dark)
                .accentColor(appState.resolvedAccent.primary)
        }
    }

    /// Configures opaque dark UITabBar and UINavigationBar for iOS 15.
    /// Avoids translucent blur lag on iPhone 7 A10 Fusion.
    private static func configureAppearance() {
        let tabAppearance = UITabBarAppearance()
        tabAppearance.configureWithOpaqueBackground()
        tabAppearance.backgroundColor = UIColor(hex: 0x0B0D14)
        tabAppearance.shadowColor = UIColor(white: 1.0, alpha: 0.08)
        UITabBar.appearance().standardAppearance = tabAppearance
        if #available(iOS 15.0, *) {
            UITabBar.appearance().scrollEdgeAppearance = tabAppearance
        }

        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithOpaqueBackground()
        navAppearance.backgroundColor = UIColor(hex: 0x07080C)
        navAppearance.titleTextAttributes = [.foregroundColor: UIColor.white]
        navAppearance.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        navAppearance.shadowColor = .clear
        UINavigationBar.appearance().standardAppearance = navAppearance
        UINavigationBar.appearance().scrollEdgeAppearance = navAppearance
        UINavigationBar.appearance().compactAppearance = navAppearance
    }
}

private struct RootContentView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var syncManager: CloudSyncManager
    @Environment(\.cinemaAccent) private var accent

    var body: some View {
        TabView(selection: $appState.selectedTab) {
            HomeScreen()
                .tabItem {
                    Label("Trang chủ", systemImage: "house.fill")
                }
                .tag(AppTab.home)

            ExploreScreen()
                .tabItem {
                    Label("Khám phá", systemImage: "safari.fill")
                }
                .tag(AppTab.explore)

            LibraryScreen(syncManager: syncManager)
                .tabItem {
                    Label("Thư viện", systemImage: "books.vertical.fill")
                }
                .tag(AppTab.library)

            SettingsScreen(syncManager: syncManager)
                .tabItem {
                    Label("Cài đặt", systemImage: "slider.horizontal.3")
                }
                .tag(AppTab.settings)
        }
        .accentColor(accent.primary)
        .sheet(isPresented: $appState.showAuthSheet) {
            AccountAuthSheet(
                syncManager: syncManager,
                onOpenSettings: { appState.selectedTab = .settings }
            )
            .environment(\.cinemaAccent, accent)
        }
        .fullScreenCover(item: $appState.activePlayerSession) { session in
            VideoPlayerView(initialSession: session)
                .environmentObject(appState)
                .environment(\.cinemaAccent, accent)
        }
    }
}
