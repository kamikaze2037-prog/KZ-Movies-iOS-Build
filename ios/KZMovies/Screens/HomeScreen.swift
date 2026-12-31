import SwiftUI

struct HomeScreen: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.cinemaAccent) private var accent

    @State private var selectedQuickTab = "all"
    @State private var selectedTrendingTab = 0 // 0=Đề xuất, 1=Hôm nay, 2=Tuần, 3=Phim lẻ, 4=Phim bộ
    @Namespace private var quickTabNS
    @Namespace private var trendingTabNS

    private let quickTabs: [(id: String, label: String)] = [
        ("all", "Tất cả"),
        ("toprated", "Thịnh hành"),
        ("latest", "Mới cập nhật"),
        ("cinema", "Chiếu rạp"),
        ("series", "Phim bộ"),
        ("movies", "Phim lẻ"),
        ("anime", "Hoạt hình"),
        ("tvshows", "TV Shows")
    ]

    private let trendingTabs = ["Đề xuất", "Hôm nay", "Tuần", "Phim lẻ", "Phim bộ"]

    var body: some View {
        NavigationView {
            Group {
                switch appState.homeUiState {
                case .loading:
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 16) {
                            topBar
                            PosterGridSkeleton(count: 9)
                        }
                        .padding(.bottom, 12)
                    }
                    .transition(.opacity)

                case .error(let message):
                    VStack(spacing: 0) {
                        topBar
                        Spacer()
                        EmptyCinemaState(
                            icon: "wifi.exclamationmark",
                            title: "Không thể tải danh sách phim",
                            subtitle: message,
                            actionLabel: "Thử lại",
                            onAction: { appState.refreshHome(isUserPull: false) }
                        )
                        Spacer()
                    }
                    .transition(.opacity)

                case .success(let feed):
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            VStack(spacing: 10) {
                                topBar
                                quickFilterRibbon
                            }

                            if !feed.featured.isEmpty && selectedQuickTab == "all" {
                                spotlightStrip(movies: feed.featured)
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                            }

                            if !appState.watchHistory.isEmpty && selectedQuickTab == "all" {
                                continueWatchingSection
                                    .transition(.opacity)
                            }

                            if (!feed.topRecommended.isEmpty || !feed.topToday.isEmpty) &&
                                (selectedQuickTab == "all" || selectedQuickTab == "toprated") {
                                topTrendingSection(feed: feed)
                            }

                            if !feed.latest.isEmpty && (selectedQuickTab == "all" || selectedQuickTab == "latest") {
                                movieCarouselSection(
                                    title: "Mới cập nhật • KZ Movies",
                                    movies: feed.latest,
                                    categorySlug: "phim-moi-cap-nhat"
                                )
                            }

                            if !feed.cinemaMovies.isEmpty && (selectedQuickTab == "all" || selectedQuickTab == "cinema") {
                                movieCarouselSection(
                                    title: "Phim chiếu rạp đặc sắc",
                                    movies: feed.cinemaMovies,
                                    categorySlug: "phim-chieu-rap"
                                )
                            }

                            if !feed.series.isEmpty && (selectedQuickTab == "all" || selectedQuickTab == "series") {
                                movieCarouselSection(
                                    title: "Phim bộ thịnh hành",
                                    movies: feed.series,
                                    categorySlug: "phim-bo"
                                )
                            }

                            if !feed.movies.isEmpty && (selectedQuickTab == "all" || selectedQuickTab == "movies") {
                                movieCarouselSection(
                                    title: "Phim lẻ đặc sắc",
                                    movies: feed.movies,
                                    categorySlug: "phim-le"
                                )
                            }

                            if !feed.anime.isEmpty && (selectedQuickTab == "all" || selectedQuickTab == "anime") {
                                movieCarouselSection(
                                    title: "Hoạt hình & Anime",
                                    movies: feed.anime,
                                    categorySlug: "hoat-hinh"
                                )
                            }

                            if !feed.tvShows.isEmpty && (selectedQuickTab == "all" || selectedQuickTab == "tvshows") {
                                movieCarouselSection(
                                    title: "TV Shows nổi bật",
                                    movies: feed.tvShows,
                                    categorySlug: "tv-shows"
                                )
                            }

                            if !feed.topRated.isEmpty && (selectedQuickTab == "all" || selectedQuickTab == "toprated") {
                                movieCarouselSection(
                                    title: "Top IMDb / TMDB",
                                    movies: feed.topRated,
                                    categorySlug: "top-rated"
                                )
                            }

                            if !feed.thuyetMinh.isEmpty && selectedQuickTab == "all" {
                                movieCarouselSection(
                                    title: "Phim Thuyết Minh",
                                    movies: feed.thuyetMinh,
                                    categorySlug: "phim-thuyet-minh"
                                )
                            }

                            if !feed.longTieng.isEmpty && selectedQuickTab == "all" {
                                movieCarouselSection(
                                    title: "Phim Lồng Tiếng",
                                    movies: feed.longTieng,
                                    categorySlug: "phim-long-tieng"
                                )
                            }
                        }
                        .padding(.bottom, 12)
                        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: selectedQuickTab)
                    }
                    .refreshable {
                        appState.refreshHome(isUserPull: true)
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(CinemaPalette.black.ignoresSafeArea())
            .animation(.easeInOut(duration: 0.25), value: homeStateKey)
            .navigationBarHidden(true)
        }
        .navigationViewStyle(.stack)
    }

    private var homeStateKey: Int {
        switch appState.homeUiState {
        case .loading: return 0
        case .error: return 1
        case .success: return 2
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [accent.primary, accent.deepPrimary],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 28, height: 28)
                    Image(systemName: "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(accent.onPrimary)
                        .offset(x: 1)
                }
                Text("KZ MOVIES")
                    .font(.system(size: 17, weight: .black, design: .rounded))
                    .foregroundColor(CinemaPalette.pureFrost)
            }
            Spacer()
            Button {
                appState.selectedTab = .explore
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(CinemaPalette.pureFrost)
                    .frame(width: 34, height: 34)
                    .background(CinemaPalette.elevated)
                    .clipShape(Circle())
            }
            .buttonStyle(CinemaPressButtonStyle())

            Button {
                appState.refreshHome(isUserPull: true)
            } label: {
                Group {
                    if appState.isHomeRefreshing {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: accent.primary))
                            .scaleEffect(0.75)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(CinemaPalette.pureFrost)
                    }
                }
                .frame(width: 34, height: 34)
                .background(CinemaPalette.elevated)
                .clipShape(Circle())
            }
            .buttonStyle(CinemaPressButtonStyle())
        }
        .padding(.horizontal, LayoutMetrics.edgePadding)
        .padding(.top, 8)
    }

    private var quickFilterRibbon: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(quickTabs, id: \.id) { tab in
                    let selected = selectedQuickTab == tab.id
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                            selectedQuickTab = tab.id
                        }
                    } label: {
                        Text(tab.label)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(selected ? accent.onPrimary : CinemaPalette.softSilver)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                ZStack {
                                    if selected {
                                        Capsule()
                                            .fill(accent.primary)
                                            .matchedGeometryEffect(id: "quickTabPill", in: quickTabNS)
                                    } else {
                                        Capsule()
                                            .fill(CinemaPalette.elevated)
                                            .overlay(Capsule().stroke(CinemaPalette.cardBorder, lineWidth: 0.7))
                                    }
                                }
                            )
                    }
                    .buttonStyle(CinemaPressButtonStyle(scaleAmount: 0.94))
                }
            }
            .padding(.horizontal, LayoutMetrics.edgePadding)
        }
    }

    private func spotlightStrip(movies: [MovieItem]) -> some View {
        let cardWidth = min(318, UIScreen.main.bounds.width - 36)
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 10) {
                ForEach(movies) { movie in
                    NavigationLink(destination: MovieDetailScreen(slug: movie.slug)) {
                        ZStack(alignment: .bottomLeading) {
                            CachedCinemaImage(
                                urlString: movie.bestBackdropUrl,
                                maxPixelSize: 640,
                                contentMode: .fill
                            )
                            .frame(width: cardWidth, height: cardWidth * 9.0 / 16.0)

                            LinearGradient(
                                colors: [Color.clear, Color.black.opacity(0.9)],
                                startPoint: .center,
                                endPoint: .bottom
                            )

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 5) {
                                    Text(movie.quality.uppercased())
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundColor(accent.onPrimary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(accent.primary)
                                        .cornerRadius(4)
                                    if movie.rating > 0 {
                                        HStack(spacing: 2) {
                                            Image(systemName: "star.fill")
                                                .font(.system(size: 8.5))
                                                .foregroundColor(CinemaPalette.champagneGold)
                                            Text(String(format: "%.1f", movie.rating))
                                                .font(.system(size: 9.5, weight: .bold))
                                                .foregroundColor(.white)
                                        }
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.black.opacity(0.68))
                                        .cornerRadius(4)
                                    }
                                    if movie.year > 0 {
                                        Text(String(movie.year))
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundColor(CinemaPalette.softSilver)
                                    }
                                }
                                Text(movie.name)
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                if !movie.originName.isEmpty {
                                    Text(movie.originName)
                                        .font(.system(size: 11))
                                        .foregroundColor(CinemaPalette.softSilver.opacity(0.85))
                                        .lineLimit(1)
                                }
                            }
                            .padding(12)
                        }
                        .frame(width: cardWidth, height: cardWidth * 9.0 / 16.0)
                        .cornerRadius(14)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(CinemaPalette.cardBorder, lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(CinemaPressButtonStyle(scaleAmount: 0.97))
                }
            }
            .padding(.horizontal, LayoutMetrics.edgePadding)
        }
    }

    private var continueWatchingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: "Tiếp tục xem",
                actionLabel: "Tất cả",
                onAction: { appState.selectedTab = .library }
            )
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(appState.watchHistory.prefix(10)) { entry in
                        ContinueWatchingCard(entry: entry, width: 184) {
                            appState.resumeFromHistory(entry)
                        }
                        .buttonStyle(CinemaPressButtonStyle(scaleAmount: 0.96))
                    }
                }
                .padding(.horizontal, LayoutMetrics.edgePadding)
            }
        }
    }

    private func topTrendingSection(feed: HomeFeedData) -> some View {
        let currentItems: [MovieItem]
        switch selectedTrendingTab {
        case 1: currentItems = feed.topToday
        case 2: currentItems = feed.topWeek
        case 3: currentItems = feed.topMovies
        case 4: currentItems = feed.topSeries
        default: currentItems = feed.topRecommended
        }

        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Top Thịnh Hành")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(trendingTabs.enumerated()), id: \.offset) { idx, title in
                        let selected = selectedTrendingTab == idx
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                                selectedTrendingTab = idx
                            }
                        } label: {
                            Text(title)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(selected ? accent.onPrimary : CinemaPalette.softSilver)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    ZStack {
                                        if selected {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(accent.primary)
                                                .matchedGeometryEffect(id: "trendingTabPill", in: trendingTabNS)
                                        } else {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(CinemaPalette.surface)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                        .stroke(CinemaPalette.cardBorder, lineWidth: 0.7)
                                                )
                                        }
                                    }
                                )
                        }
                        .buttonStyle(CinemaPressButtonStyle(scaleAmount: 0.94))
                    }
                }
                .padding(.horizontal, LayoutMetrics.edgePadding)
            }

            if !currentItems.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 9) {
                        ForEach(Array(currentItems.prefix(10).enumerated()), id: \.element.slug) { idx, movie in
                            NavigationLink(destination: MovieDetailScreen(slug: movie.slug)) {
                                RankedMovieCard(rank: idx + 1, movie: movie, width: 106)
                            }
                            .buttonStyle(CinemaPressButtonStyle(scaleAmount: 0.955))
                        }
                    }
                    .padding(.horizontal, LayoutMetrics.edgePadding)
                    .id(selectedTrendingTab)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
                .animation(.easeOut(duration: 0.24), value: selectedTrendingTab)
            }
        }
    }

    private func movieCarouselSection(title: String, movies: [MovieItem], categorySlug: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: title,
                actionLabel: "Xem thêm",
                onAction: { appState.selectExploreCategory(categorySlug) }
            )
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(movies) { movie in
                        NavigationLink(destination: MovieDetailScreen(slug: movie.slug)) {
                            MoviePosterCard(movie: movie, width: LayoutMetrics.threeColumnPosterWidth)
                        }
                        .buttonStyle(CinemaPressButtonStyle(scaleAmount: 0.955))
                    }
                }
                .padding(.horizontal, LayoutMetrics.edgePadding)
            }
        }
    }
}
