import SwiftUI

struct LibraryScreen: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var syncManager: CloudSyncManager
    @Environment(\.cinemaAccent) private var accent

    @State private var selectedTab = 0 // 0 = History, 1 = Favorites
    @State private var showClearConfirm = false
    @State private var removeFavoriteMode = false
    @Namespace private var libraryTabNS

    private let gridColumns = Array(
        repeating: GridItem(.flexible(), spacing: LayoutMetrics.gridSpacing),
        count: 3
    )

    var body: some View {
        NavigationView {
            VStack(spacing: 10) {
                // Header
                    HStack {
                        Text("Thư viện")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(CinemaPalette.pureFrost)
                        Spacer()
                        AccountSyncStatusBadge(state: syncManager.uiState) {
                            if syncManager.uiState.isSignedIn {
                                Task { await syncManager.syncNow(silent: false) }
                            } else {
                                appState.showAuthSheet = true
                            }
                        }
                    }
                    .padding(.horizontal, LayoutMetrics.edgePadding)
                    .padding(.top, 10)

                    // Segmented switcher + contextual action
                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            segmentTab(title: "Lịch sử (\(appState.watchHistory.count))", icon: "clock.arrow.circlepath", index: 0)
                            segmentTab(title: "Yêu thích (\(appState.favorites.count))", icon: "heart.fill", index: 1)
                        }
                        .padding(3)
                        .background(CinemaPalette.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(CinemaPalette.cardBorder, lineWidth: 0.7)
                        )
                        .cornerRadius(11)

                        if selectedTab == 0 && !appState.watchHistory.isEmpty {
                            Button {
                                showClearConfirm = true
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(CinemaPalette.errorRed)
                                    .frame(width: 34, height: 34)
                                    .background(CinemaPalette.elevated)
                                    .cornerRadius(10)
                            }
                            .buttonStyle(CinemaPressButtonStyle())
                        } else if selectedTab == 1 && !appState.favorites.isEmpty {
                            Button {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
                                    removeFavoriteMode.toggle()
                                }
                            } label: {
                                Text(removeFavoriteMode ? "Xong" : "Sửa")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(removeFavoriteMode ? accent.onPrimary : CinemaPalette.pureFrost)
                                    .padding(.horizontal, 10)
                                    .frame(height: 34)
                                    .background(removeFavoriteMode ? accent.primary : CinemaPalette.elevated)
                                    .cornerRadius(10)
                            }
                            .buttonStyle(CinemaPressButtonStyle())
                        }
                    }
                    .padding(.horizontal, LayoutMetrics.edgePadding)

                    ScrollView(showsIndicators: false) {
                        if selectedTab == 0 {
                            historyListContent
                                .transition(.opacity.combined(with: .move(edge: .leading)))
                        } else {
                            favoritesGridContent
                                .transition(.opacity.combined(with: .move(edge: .trailing)))
                        }
                        Spacer().frame(height: 10)
                    }
                    .animation(.easeOut(duration: 0.22), value: selectedTab)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(CinemaPalette.black.ignoresSafeArea())
            .navigationBarHidden(true)
            .confirmationDialog(
                "Xóa toàn bộ lịch sử xem?",
                isPresented: $showClearConfirm,
                titleVisibility: .visible
            ) {
                Button("Xóa tất cả", role: .destructive) {
                    appState.clearHistory()
                }
                Button("Hủy", role: .cancel) {}
            } message: {
                Text("Thao tác này sẽ xóa lịch sử trên máy và đồng bộ xóa lên Supabase nếu bạn đang đăng nhập.")
            }
        }
        .navigationViewStyle(.stack)
        .onChange(of: selectedTab) { newTab in
            if newTab != 1 { removeFavoriteMode = false }
        }
    }

    private func segmentTab(title: String, icon: String, index: Int) -> some View {
        let selected = selectedTab == index
        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                selectedTab = index
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundColor(selected ? accent.onPrimary : CinemaPalette.softSilver)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(
                ZStack {
                    if selected {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(accent.primary)
                            .matchedGeometryEffect(id: "librarySegmentPill", in: libraryTabNS)
                    }
                }
            )
        }
        .buttonStyle(CinemaPressButtonStyle(scaleAmount: 0.96))
    }

    @ViewBuilder
    private var historyListContent: some View {
        if appState.watchHistory.isEmpty {
            EmptyCinemaState(
                icon: "clock",
                title: "Lịch sử xem đang trống",
                subtitle: "Các bộ phim bạn đang xem dở sẽ tự động xuất hiện tại đây để tiếp tục bất cứ lúc nào.",
                actionLabel: "Khám phá phim",
                onAction: { appState.selectedTab = .explore }
            )
        } else {
            LazyVStack(spacing: 10) {
                ForEach(appState.watchHistory) { entry in
                    historyRow(entry: entry)
                }
            }
            .padding(.horizontal, LayoutMetrics.edgePadding)
            .padding(.top, 4)
        }
    }

    private func historyRow(entry: WatchHistoryEntry) -> some View {
        HStack(spacing: 10) {
            NavigationLink(destination: MovieDetailScreen(slug: entry.movieSlug)) {
                CachedCinemaImage(
                    urlString: entry.bestBackdropUrl,
                    maxPixelSize: 280,
                    contentMode: .fill
                )
                .frame(width: 116, height: 66)
                .cornerRadius(8)
                .overlay(
                    ZStack(alignment: .bottom) {
                        LinearGradient(colors: [Color.clear, Color.black.opacity(0.65)], startPoint: .center, endPoint: .bottom)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Color.white.opacity(0.22))
                                Rectangle().fill(accent.primary)
                                    .frame(width: geo.size.width * CGFloat(entry.progressFraction))
                            }
                        }
                        .frame(height: 3)
                    }
                    .cornerRadius(8)
                )
            }
            .buttonStyle(PlainButtonStyle())

            VStack(alignment: .leading, spacing: 3) {
                NavigationLink(destination: MovieDetailScreen(slug: entry.movieSlug)) {
                    Text(entry.movieName)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(CinemaPalette.pureFrost)
                        .lineLimit(1)
                }
                .buttonStyle(PlainButtonStyle())

                Text(entry.episodeName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(accent.primary)
                    .lineLimit(1)

                Text("\(Formatters.durationCompact(ms: entry.positionMs)) / \(Formatters.durationCompact(ms: entry.durationMs))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(CinemaPalette.mutedSlate)
            }

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                Button {
                    appState.resumeFromHistory(entry)
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(accent.onPrimary)
                        .frame(width: 30, height: 30)
                        .background(accent.primary)
                        .clipShape(Circle())
                }

                Button {
                    appState.removeHistoryItem(slug: entry.movieSlug)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(CinemaPalette.mutedSlate)
                        .frame(width: 28, height: 28)
                        .background(CinemaPalette.cardHigh)
                        .clipShape(Circle())
                }
            }
        }
        .padding(8)
        .background(CinemaPalette.surface)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(CinemaPalette.cardBorder, lineWidth: 0.7)
        )
        .cornerRadius(12)
    }

    @ViewBuilder
    private var favoritesGridContent: some View {
        if appState.favorites.isEmpty {
            EmptyCinemaState(
                icon: "heart",
                title: "Chưa có phim yêu thích",
                subtitle: "Nhấn biểu tượng trái tim trên bất kỳ bộ phim nào để lưu vào kho riêng của bạn.",
                actionLabel: "Khám phá phim",
                onAction: { appState.selectedTab = .explore }
            )
        } else {
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(appState.favorites) { fav in
                    ZStack(alignment: .topTrailing) {
                        NavigationLink(destination: MovieDetailScreen(slug: fav.movieSlug)) {
                            MoviePosterCard(movie: fav.toMovieItem(), width: LayoutMetrics.threeColumnPosterWidth)
                        }
                        .buttonStyle(PlainButtonStyle())
                        .disabled(removeFavoriteMode)

                        if removeFavoriteMode {
                            Button {
                                appState.removeFavorite(slug: fav.movieSlug)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.system(size: 20))
                                    .foregroundColor(CinemaPalette.errorRed)
                                    .background(Color.white.clipShape(Circle()).frame(width: 12, height: 12))
                            }
                            .padding(4)
                        }
                    }
                }
            }
            .padding(.horizontal, LayoutMetrics.edgePadding)
            .padding(.top, 4)
        }
    }
}
