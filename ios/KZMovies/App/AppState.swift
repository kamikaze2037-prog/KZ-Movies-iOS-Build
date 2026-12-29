import Foundation
import SwiftUI

enum AppTab: Int, Hashable {
    case home = 0
    case explore = 1
    case library = 2
    case settings = 3
}

enum HomeUiState: Equatable {
    case loading
    case success(HomeFeedData)
    case error(String)
}

struct ExploreUiState: Equatable {
    var query: String = ""
    var selectedCategory: String = "phim-moi-cap-nhat"
    var selectedGenres: [String] = []
    var selectedCountry: String = ""
    var selectedYear: String = ""
    var movies: [MovieItem] = []
    var page: Int = 1
    var isLoading: Bool = true
    var isLoadingMore: Bool = false
    var canLoadMore: Bool = true
    var errorMessage: String?
}

enum MovieDetailUiState: Equatable {
    case loading
    case success(detail: MovieDetail, similarMovies: [MovieItem], isLoadingSimilar: Bool)
    case error(String)
}

/// Central @MainActor state container coordinating all tabs, repository calls, Supabase sync, and player session.
@MainActor
final class AppState: ObservableObject {
    let localStore: LocalStore
    let repository: MovieRepository
    let cloudSyncManager: CloudSyncManager

    @Published var selectedTab: AppTab = .home
    @Published var homeUiState: HomeUiState = .loading
    @Published var isHomeRefreshing = false
    @Published var exploreUiState = ExploreUiState()
    @Published var watchHistory: [WatchHistoryEntry]
    @Published var favorites: [FavoriteMovieEntry]
    @Published var settings: PlayerSettings
    @Published var activePlayerSession: PlayerSession?
    @Published var showAuthSheet = false
    @Published var diagnostic: ConnectionDiagnostic?
    @Published var isTestingConnection = false

    private var homeLoadTask: Task<Void, Never>?
    private var exploreLoadTask: Task<Void, Never>?
    private var searchDebounceTask: Task<Void, Never>?
    private var hasInitializedExplore = false
    private var isPlayerTransitioning = false
    private var lastPlayerDismissedAt: Date = .distantPast

    var resolvedAccent: ResolvedAccentPalette {
        KzAccentCatalog.resolve(presetId: settings.accentPresetId, customHex: settings.customAccentHex)
    }

    var favoriteSlugs: Set<String> {
        Set(favorites.map { $0.movieSlug })
    }

    init() {
        let store = LocalStore()
        self.localStore = store
        self.repository = MovieRepository(localStore: store)
        self.watchHistory = store.loadWatchHistory()
        self.favorites = store.loadFavorites()
        self.settings = store.loadSettings()

        self.cloudSyncManager = CloudSyncManager(
            localStore: store,
            supabaseClient: SupabaseClient()
        )
        self.rebindSyncCallback()
        refreshHome(isUserPull: false)
    }

    private func rebindSyncCallback() {
        cloudSyncManager.bindLocalDataObserver { [weak self] newHistory, newFavorites in
            self?.watchHistory = newHistory
            self?.favorites = newFavorites
        }
    }

    // MARK: - Home Feed

    func refreshHome(isUserPull: Bool = false) {
        homeLoadTask?.cancel()
        homeLoadTask = Task { [weak self] in
            guard let self = self else { return }
            if isUserPull {
                self.isHomeRefreshing = true
            } else if case .success = self.homeUiState {
                // Keep existing content visible
            } else {
                self.homeUiState = .loading
            }

            do {
                let fastFeed = try await self.repository.loadHomeFeedFast(configuredDomain: self.settings.motchillDomain)
                guard !Task.isCancelled else { return }
                self.homeUiState = .success(fastFeed)
                self.isHomeRefreshing = false

                if !self.hasInitializedExplore {
                    self.hasInitializedExplore = true
                    self.loadExplore(resetPage: true)
                }

                // Background hydration 1: secondary rows (Anime, TV Shows, Thuyết Minh, Lồng Tiếng)
                Task { [weak self] in
                    guard let self = self else { return }
                    let rows = await self.repository.fetchSecondaryHomeRows(apiBase: fastFeed.activeDomain)
                    if case .success(let current) = self.homeUiState {
                        self.homeUiState = .success(self.repository.mergeSecondaryRows(feed: current, rows: rows))
                    }
                }

                // Background hydration 2: web Top Thịnh Hành sync without blocking UI
                Task { [weak self] in
                    guard let self = self else { return }
                    if let bundle = await self.repository.fetchWebTrendingBundle(configuredDomain: self.settings.motchillDomain),
                       bundle.hasAny,
                       case .success(let current) = self.homeUiState {
                        self.homeUiState = .success(self.repository.mergeWebTrending(feed: current, webTrending: bundle))
                    }
                }
            } catch {
                self.isHomeRefreshing = false
                if case .success = self.homeUiState {
                    // Preserve cached feed on pull failure
                } else {
                    self.homeUiState = .error(error.localizedDescription)
                }
                if !self.hasInitializedExplore {
                    self.hasInitializedExplore = true
                    self.loadExplore(resetPage: true)
                }
            }
        }
    }

    // MARK: - Explore

    func onExploreQueryChange(_ query: String) {
        exploreUiState.query = query
        searchDebounceTask?.cancel()
        searchDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 420_000_000)
            guard !Task.isCancelled else { return }
            self?.loadExplore(resetPage: true)
        }
    }

    func submitExploreSearch() {
        searchDebounceTask?.cancel()
        loadExplore(resetPage: true)
    }

    func selectExploreCategory(_ categorySlug: String) {
        exploreUiState.query = ""
        exploreUiState.selectedCategory = categorySlug
        exploreUiState.selectedGenres = []
        exploreUiState.selectedCountry = ""
        exploreUiState.selectedYear = ""
        selectedTab = .explore
        loadExplore(resetPage: true)
    }

    func applyExploreFilters(categorySlug: String, genreSlugs: [String], countrySlug: String, year: String) {
        exploreUiState.query = ""
        exploreUiState.selectedCategory = categorySlug.isEmpty ? "phim-moi-cap-nhat" : categorySlug
        exploreUiState.selectedGenres = Array(NSOrderedSet(array: genreSlugs).compactMap { $0 as? String })
        exploreUiState.selectedCountry = countrySlug
        exploreUiState.selectedYear = year
        loadExplore(resetPage: true)
    }

    func loadMoreExplore() {
        guard !exploreUiState.isLoading, !exploreUiState.isLoadingMore, exploreUiState.canLoadMore else { return }
        loadExplore(resetPage: false)
    }

    func loadExplore(resetPage: Bool) {
        if resetPage {
            exploreLoadTask?.cancel()
        } else if exploreLoadTask != nil {
            return
        }

        let targetPage = resetPage ? 1 : exploreUiState.page + 1
        let querySnapshot = exploreUiState.query
        let catSnapshot = exploreUiState.selectedCategory
        let genresSnapshot = exploreUiState.selectedGenres
        let countrySnapshot = exploreUiState.selectedCountry
        let yearSnapshot = exploreUiState.selectedYear
        let domainSnapshot = settings.motchillDomain

        if resetPage {
            exploreUiState.isLoading = true
            exploreUiState.isLoadingMore = false
            exploreUiState.errorMessage = nil
        } else {
            exploreUiState.isLoadingMore = true
            exploreUiState.errorMessage = nil
        }

        exploreLoadTask = Task { [weak self] in
            guard let self = self else { return }
            defer { self.exploreLoadTask = nil }

            let fetched: [MovieItem]
            if !querySnapshot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                fetched = await self.repository.searchMovies(configuredDomain: domainSnapshot, keyword: querySnapshot, page: targetPage)
            } else {
                fetched = await self.repository.browseCatalog(
                    configuredDomain: domainSnapshot,
                    categorySlug: catSnapshot,
                    genreSlugs: genresSnapshot,
                    countrySlug: countrySnapshot,
                    year: yearSnapshot,
                    page: targetPage
                )
            }

            guard !Task.isCancelled else { return }
            let merged: [MovieItem]
            if resetPage {
                merged = fetched
            } else {
                var seen = Set<String>()
                merged = (self.exploreUiState.movies + fetched).filter { seen.insert($0.slug).inserted }
            }
            let hasNew = resetPage || merged.count > self.exploreUiState.movies.count
            self.exploreUiState.movies = merged
            self.exploreUiState.page = targetPage
            self.exploreUiState.isLoading = false
            self.exploreUiState.isLoadingMore = false
            self.exploreUiState.canLoadMore = fetched.count >= 6 && hasNew
            self.exploreUiState.errorMessage = nil
        }
    }

    // MARK: - Watch History & Favorites

    func historyForMovie(slug: String) -> WatchHistoryEntry? {
        watchHistory.first { $0.movieSlug == slug }
    }

    func saveWatchProgress(movie: MovieDetail, episode: EpisodeItem, serverIndex: Int, positionMs: Int64, durationMs: Int64) {
        guard positionMs >= 1500 || durationMs > 0 else { return }
        let entry = WatchHistoryEntry(
            movieSlug: movie.slug,
            movieName: movie.name,
            originName: movie.originName,
            posterUrl: movie.bestPosterUrl,
            thumbUrl: movie.bestBackdropUrl,
            episodeSlug: episode.slug,
            episodeName: episode.name,
            serverIndex: serverIndex,
            positionMs: positionMs,
            durationMs: durationMs,
            updatedAt: CloudSyncManager.nowMs()
        )
        watchHistory = localStore.upsertWatchHistory(entry)
        cloudSyncManager.onLocalHistoryUpserted(slug: movie.slug)
    }

    func removeHistoryItem(slug: String) {
        watchHistory = localStore.deleteWatchHistory(slug: slug)
        cloudSyncManager.onLocalHistoryDeleted(slug: slug)
    }

    func clearHistory() {
        watchHistory = localStore.clearWatchHistory()
        cloudSyncManager.onLocalHistoryCleared()
    }

    func isFavorite(slug: String) -> Bool {
        favorites.contains { $0.movieSlug == slug }
    }

    func toggleFavorite(detail: MovieDetail) {
        if isFavorite(slug: detail.slug) {
            favorites = localStore.deleteFavorite(slug: detail.slug)
            cloudSyncManager.onLocalFavoriteDeleted(slug: detail.slug)
        } else {
            let entry = FavoriteMovieEntry(
                movieSlug: detail.slug,
                movieName: detail.name,
                originName: detail.originName,
                posterUrl: detail.bestPosterUrl,
                thumbUrl: detail.bestBackdropUrl,
                quality: detail.quality,
                lang: detail.lang,
                episodeCurrent: detail.episodeCurrent,
                year: detail.year,
                addedAt: CloudSyncManager.nowMs()
            )
            favorites = localStore.upsertFavorite(entry)
            cloudSyncManager.onLocalFavoriteUpserted(slug: detail.slug)
        }
    }

    func toggleFavorite(item: MovieItem) {
        if isFavorite(slug: item.slug) {
            favorites = localStore.deleteFavorite(slug: item.slug)
            cloudSyncManager.onLocalFavoriteDeleted(slug: item.slug)
        } else {
            let entry = FavoriteMovieEntry(
                movieSlug: item.slug,
                movieName: item.name,
                originName: item.originName,
                posterUrl: item.bestPosterUrl,
                thumbUrl: item.bestBackdropUrl,
                quality: item.quality,
                lang: item.lang,
                episodeCurrent: item.episodeCurrent,
                year: item.year,
                addedAt: CloudSyncManager.nowMs()
            )
            favorites = localStore.upsertFavorite(entry)
            cloudSyncManager.onLocalFavoriteUpserted(slug: item.slug)
        }
    }

    func removeFavorite(slug: String) {
        favorites = localStore.deleteFavorite(slug: slug)
        cloudSyncManager.onLocalFavoriteDeleted(slug: slug)
    }

    // MARK: - Player

    func openPlayer(movie: MovieDetail, serverIndex: Int, episodeIndex: Int, resumePositionMs: Int64) {
        guard movie.servers.indices.contains(serverIndex),
              movie.servers[serverIndex].episodes.indices.contains(episodeIndex) else { return }
        guard activePlayerSession == nil,
              !isPlayerTransitioning,
              Date().timeIntervalSince(lastPlayerDismissedAt) > 0.35 else {
            return
        }
        isPlayerTransitioning = true
        activePlayerSession = PlayerSession(
            movie: movie,
            serverIndex: serverIndex,
            episodeIndex: episodeIndex,
            resumePositionMs: resumePositionMs
        )
    }

    func markPlayerPresented() {
        isPlayerTransitioning = false
    }

    func resumeFromHistory(_ entry: WatchHistoryEntry) {
        guard activePlayerSession == nil, !isPlayerTransitioning else { return }
        Task { [weak self] in
            guard let self = self else { return }
            do {
                let detail = try await self.repository.loadMovieDetail(
                    configuredDomain: self.settings.motchillDomain,
                    slug: entry.movieSlug
                )
                guard !detail.servers.isEmpty else { return }
                let prefServer = min(max(entry.serverIndex, 0), detail.servers.count - 1)
                let matchInPref = detail.servers[prefServer].episodes.firstIndex {
                    $0.slug.caseInsensitiveCompare(entry.episodeSlug) == .orderedSame ||
                    $0.name.caseInsensitiveCompare(entry.episodeName) == .orderedSame
                }
                if let epIdx = matchInPref {
                    self.openPlayer(movie: detail, serverIndex: prefServer, episodeIndex: epIdx, resumePositionMs: entry.positionMs)
                } else if let otherServerIdx = detail.servers.firstIndex(where: { s in
                    s.episodes.contains {
                        $0.slug.caseInsensitiveCompare(entry.episodeSlug) == .orderedSame ||
                        $0.name.caseInsensitiveCompare(entry.episodeName) == .orderedSame
                    }
                }), let epIdx = detail.servers[otherServerIdx].episodes.firstIndex(where: {
                    $0.slug.caseInsensitiveCompare(entry.episodeSlug) == .orderedSame ||
                    $0.name.caseInsensitiveCompare(entry.episodeName) == .orderedSame
                }) {
                    self.openPlayer(movie: detail, serverIndex: otherServerIdx, episodeIndex: epIdx, resumePositionMs: entry.positionMs)
                } else {
                    self.openPlayer(movie: detail, serverIndex: prefServer, episodeIndex: 0, resumePositionMs: entry.positionMs)
                }
            } catch {
                // Swallow silently; user can open detail screen
            }
        }
    }

    func closePlayer() {
        guard activePlayerSession != nil else { return }
        isPlayerTransitioning = true
        activePlayerSession = nil
    }

    func didFinishDismissingPlayer() {
        lastPlayerDismissedAt = Date()
        isPlayerTransitioning = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.cloudSyncManager.flushPendingSync()
        }
    }

    // MARK: - Settings

    func updateAccentPreset(_ presetId: String) {
        settings.accentPresetId = presetId
        localStore.saveSettings(settings)
    }

    func updateCustomAccent(hex: UInt32) {
        settings.accentPresetId = KzAccentCatalog.customPresetId
        settings.customAccentHex = hex
        localStore.saveSettings(settings)
    }

    func updateDomain(_ raw: String) {
        settings.motchillDomain = PlayerSettings.normalizeDomain(raw)
        localStore.saveSettings(settings)
        refreshHome(isUserPull: false)
    }

    func testConnection(domain: String) async {
        isTestingConnection = true
        diagnostic = await repository.testConnection(domainOverride: domain)
        isTestingConnection = false
    }

    func updateAutoPlayNext(_ enabled: Bool) {
        settings.autoPlayNext = enabled
        localStore.saveSettings(settings)
    }

    func updatePreferDirect(_ enabled: Bool) {
        settings.preferDirectSource = enabled
        localStore.saveSettings(settings)
    }

    func updateSkipIntroSeconds(_ sec: Int) {
        settings.skipIntroSeconds = min(max(sec, 15), 180)
        localStore.saveSettings(settings)
    }

    func updateDefaultPlaybackSpeed(_ speed: Float) {
        settings.defaultPlaybackSpeed = min(max(speed, 0.5), 2.0)
        localStore.saveSettings(settings)
    }
}
