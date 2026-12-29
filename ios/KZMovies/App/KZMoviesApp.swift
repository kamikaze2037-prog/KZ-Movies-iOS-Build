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

    @State private var showLaunchSplash = true

    var body: some View {
        ZStack {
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

            if showLaunchSplash {
                LaunchSplashView(accent: accent)
                    .transition(.opacity.combined(with: .scale(scale: 1.06)))
                    .zIndex(10)
            }
        }
        .sheet(isPresented: $appState.showAuthSheet) {
            AccountAuthSheet(
                syncManager: syncManager,
                onOpenSettings: { appState.selectedTab = .settings }
            )
            .environment(\.cinemaAccent, accent)
        }
        .fullScreenCover(
            item: $appState.activePlayerSession,
            onDismiss: {
                // Only rotate back to portrait AFTER fullScreenCover finishes dismissing
                // to prevent iOS 15 UIKit presentation controller oscillation.
                OrientationManager.shared.lockPortrait()
                appState.didFinishDismissingPlayer()
            }
        ) { session in
            VideoPlayerView(initialSession: session)
                .environmentObject(appState)
                .environment(\.cinemaAccent, accent)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.05) {
                withAnimation(.easeInOut(duration: 0.36)) {
                    showLaunchSplash = false
                }
            }
        }
    }
}

private struct LaunchSplashView: View {
    let accent: ResolvedAccentPalette

    @State private var logoScale: CGFloat = 0.78
    @State private var logoOpacity: Double = 0
    @State private var ringScale: CGFloat = 0.85
    @State private var ringOpacity: Double = 0.75

    var body: some View {
        ZStack {
            CinemaPalette.black.ignoresSafeArea()

            // Soft radial glow without heavy blur shader
            Circle()
                .fill(accent.primary.opacity(0.14))
                .frame(width: 220, height: 220)
                .scaleEffect(ringScale)
                .opacity(ringOpacity)

            Circle()
                .stroke(accent.primary.opacity(0.42), lineWidth: 1.5)
                .frame(width: 118, height: 118)
                .scaleEffect(ringScale)
                .opacity(ringOpacity)

            VStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [accent.primary, accent.deepPrimary],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 78, height: 78)
                        .shadow(color: accent.primary.opacity(0.45), radius: 18, x: 0, y: 6)

                    Image(systemName: "play.fill")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(accent.onPrimary)
                        .offset(x: 2)
                }

                VStack(spacing: 4) {
                    Text("KZ MOVIES")
                        .font(.system(size: 22, weight: .black, design: .rounded))
                        .tracking(2.2)
                        .foregroundColor(CinemaPalette.pureFrost)
                    Text("Rạp phim bỏ túi • iOS")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(CinemaPalette.mutedSlate)
                }
            }
            .scaleEffect(logoScale)
            .opacity(logoOpacity)
        }
        .onAppear {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.72)) {
                logoScale = 1.0
                logoOpacity = 1.0
            }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                ringScale = 1.24
                ringOpacity = 0.22
            }
        }
    }
}
