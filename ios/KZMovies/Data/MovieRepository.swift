import Foundation

struct SecondaryHomeRows {
    var anime: [MovieItem] = []
    var tvShows: [MovieItem] = []
    var thuyetMinh: [MovieItem] = []
    var longTieng: [MovieItem] = []
}

/// Coordinates fast-first-paint Home feeds, secondary hydration, web trending sync,
/// catalog browsing, search, movie details, and verified multi-profile HLS stream resolution.
/// Mirrors Android's `MovieRepository.kt`.
final class MovieRepository {
    let apiClient = PhimApiClient()
    let htmlParser = MotchillHtmlParser()
    let localStore: LocalStore

    private let cacheLock = NSLock()
    private var webSyncedMovieCache: [String: MovieItem] = [:]
    private var activeWebTrendingBase: String = EndpointVault.webTrendingBase

    init(localStore: LocalStore) {
        self.localStore = localStore
    }

    // MARK: - Home Feed

    func loadHomeFeedFast(configuredDomain: String) async throws -> HomeFeedData {
        let apiBase = resolveApiBase(configuredDomain)

        async let latestTask = apiClient.fetchLatestMovies(page: 1, limit: 24, baseUrl: apiBase)
        async let latest2Task = apiClient.fetchLatestMovies(page: 2, limit: 24, baseUrl: apiBase)
        async let seriesTask = apiClient.fetchByCategory("phim-bo", page: 1, limit: 24, baseUrl: apiBase)
        async let moviesTask = apiClient.fetchByCategory("phim-le", page: 1, limit: 24, baseUrl: apiBase)
        async let cinemaTask = apiClient.fetchByCategory("phim-chieu-rap", page: 1, limit: 24, sortField: "year", baseUrl: apiBase)

        let (latest, latestPage2, series, movies, cinema) = await (latestTask, latest2Task, seriesTask, moviesTask, cinemaTask)

        if latest.isEmpty && series.isEmpty && movies.isEmpty && cinema.isEmpty {
            throw NSError(
                domain: "KZMovies",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Không thể kết nối tới \(apiBase). Vui lòng kiểm tra kết nối mạng."]
            )
        }

        let allPool = dedupe(cinema + series + movies + latest + latestPage2)
        let tabs = buildDistinctTrendingTabs(
            cinema: cinema,
            latest: latest,
            weeklyExtra: latestPage2,
            movies: movies,
            series: series
        )

        let rated = allPool
            .filter { $0.rating > 0 }
            .sorted { $0.rating != $1.rating ? $0.rating > $1.rating : $0.year > $1.year }
        let topRated = rated.isEmpty ? tabs.recommended : Array(rated.prefix(18))

        let featuredPool = dedupe(
            Array(tabs.recommended.prefix(2)) +
            Array(cinema.prefix(2)) +
            Array(tabs.today.prefix(2)) +
            Array(tabs.movies.prefix(1))
        )

        return HomeFeedData(
            featured: featuredPool.isEmpty ? Array(latest.prefix(5)) : Array(featuredPool.prefix(6)),
            topRecommended: tabs.recommended,
            topToday: tabs.today,
            topWeek: tabs.week,
            topMovies: tabs.movies,
            topSeries: tabs.series,
            latest: latest,
            series: series.isEmpty ? latest : series,
            movies: movies.isEmpty ? latest : movies,
            cinemaMovies: cinema,
            anime: [],
            topRated: topRated,
            trendingSyncedFromWeb: false,
            trendingSourceLabel: "Tuyển chọn theo danh mục",
            sourceOrigin: .motchillDirect,
            activeDomain: apiBase
        )
    }

    func fetchSecondaryHomeRows(apiBase: String) async -> SecondaryHomeRows {
        async let anime = apiClient.fetchByCategory("hoat-hinh", page: 1, limit: 18, baseUrl: apiBase)
        async let tvShows = apiClient.fetchByCategory("tv-shows", page: 1, limit: 16, baseUrl: apiBase)
        async let thuyetMinh = apiClient.fetchByCategory("phim-thuyet-minh", page: 1, limit: 16, baseUrl: apiBase)
        async let longTieng = apiClient.fetchByCategory("phim-long-tieng", page: 1, limit: 16, baseUrl: apiBase)
        return await SecondaryHomeRows(
            anime: anime,
            tvShows: tvShows,
            thuyetMinh: thuyetMinh,
            longTieng: longTieng
        )
    }

    func mergeSecondaryRows(feed: HomeFeedData, rows: SecondaryHomeRows) -> HomeFeedData {
        var updated = feed
        let expanded = dedupe(
            feed.cinemaMovies + feed.series + feed.movies +
            rows.anime + rows.tvShows + rows.thuyetMinh + rows.longTieng + feed.latest
        )
        let rated = expanded
            .filter { $0.rating > 0 }
            .sorted { $0.rating != $1.rating ? $0.rating > $1.rating : $0.year > $1.year }

        updated.anime = rows.anime.isEmpty ? feed.anime : rows.anime
        updated.tvShows = rows.tvShows.isEmpty ? feed.tvShows : rows.tvShows
        updated.thuyetMinh = rows.thuyetMinh.isEmpty ? feed.thuyetMinh : rows.thuyetMinh
        updated.longTieng = rows.longTieng.isEmpty ? feed.longTieng : rows.longTieng
        updated.topRated = rated.isEmpty ? feed.topRated : Array(rated.prefix(18))

        if !feed.trendingSyncedFromWeb && feed.topWeek.count < 10 {
            let excluded = Set((feed.topRecommended + feed.topToday).map { $0.slug })
            let extra = dedupe(feed.topWeek + rows.thuyetMinh + rows.longTieng + rows.anime + rows.tvShows)
                .filter { !excluded.contains($0.slug) }
            if !extra.isEmpty {
                updated.topWeek = Array(extra.prefix(10))
            }
        }
        return updated
    }

    func fetchWebTrendingBundle(configuredDomain: String) async -> WebTrendingBundle? {
        let candidates = Array(NSOrderedSet(array: [
            resolveWebTrendingBase(configuredDomain),
            EndpointVault.webTrendingBase
        ]).compactMap { $0 as? String })

        for candidate in candidates {
            if let bundle = await htmlParser.fetchWebTrending(baseUrl: candidate), bundle.hasAny {
                cacheLock.lock()
                activeWebTrendingBase = candidate
                cacheLock.unlock()
                return bundle
            }
        }
        return nil
    }

    func mergeWebTrending(feed: HomeFeedData, webTrending: WebTrendingBundle) -> HomeFeedData {
        guard webTrending.hasAny else { return feed }

        let allPool = dedupe(
            feed.cinemaMovies + feed.series + feed.movies + feed.anime +
            feed.tvShows + feed.thuyetMinh + feed.longTieng + feed.latest
        )
        var poolBySlug: [String: MovieItem] = [:]
        var poolByTitle: [String: MovieItem] = [:]
        for m in allPool {
            poolBySlug[m.slug.lowercased()] = m
            let key = Formatters.normalizeMatchWords(m.name)
            if !key.isEmpty && poolByTitle[key] == nil { poolByTitle[key] = m }
        }

        var accepted: [[MovieItem]] = []
        func acceptIfDistinct(_ raw: [MovieItem]) -> [MovieItem]? {
            guard raw.count >= 4 else { return nil }
            let enriched = enrichAndCache(raw, bySlug: poolBySlug, byTitle: poolByTitle)
            guard enriched.count >= 4, isDistinct(enriched, from: accepted, maxOverlap: 0.55) else { return nil }
            accepted.append(enriched)
            return enriched
        }

        let webRec = acceptIfDistinct(webTrending.recommended)
        let webToday = acceptIfDistinct(webTrending.today)
        let webWeek = acceptIfDistinct(webTrending.week)
        let webMovies = acceptIfDistinct(webTrending.movies)
        let webSeries = acceptIfDistinct(webTrending.series)

        guard !accepted.isEmpty else { return feed }

        let preExcluded = Set(((webRec ?? []) + (webToday ?? [])).map { $0.slug })
        let fallback = buildDistinctTrendingTabs(
            cinema: feed.cinemaMovies,
            latest: feed.latest,
            weeklyExtra: dedupe(feed.topWeek + feed.anime + feed.tvShows + feed.thuyetMinh + feed.longTieng),
            movies: feed.movies,
            series: feed.series,
            preExcludedSlugs: preExcluded
        )

        var updated = feed
        updated.topRecommended = webRec ?? fallback.recommended
        updated.topToday = webToday ?? fallback.today
        updated.topWeek = webWeek ?? fallback.week
        updated.topMovies = webMovies ?? fallback.movies
        updated.topSeries = webSeries ?? fallback.series
        updated.trendingSyncedFromWeb = true
        updated.trendingSourceLabel = webTrending.sourceHost.isEmpty ? EndpointVault.webTrendingHost : webTrending.sourceHost
        return updated
    }

    // MARK: - Explore / Search / Detail

    func browseCatalog(
        configuredDomain: String,
        categorySlug: String,
        genreSlugs: [String],
        countrySlug: String,
        year: String,
        page: Int
    ) async -> [MovieItem] {
        let apiBase = resolveApiBase(configuredDomain)
        return await apiClient.fetchFilteredCatalog(
            categorySlug: categorySlug,
            genreSlugs: genreSlugs,
            countrySlug: countrySlug,
            year: year,
            page: page,
            limit: 24,
            baseUrl: apiBase
        )
    }

    func searchMovies(configuredDomain: String, keyword: String, page: Int = 1) async -> [MovieItem] {
        guard !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let apiBase = resolveApiBase(configuredDomain)
        return await apiClient.searchMovies(keyword: keyword, page: page, baseUrl: apiBase)
    }

    func loadMovieDetail(configuredDomain: String, slug: String) async throws -> MovieDetail {
        let apiBase = resolveApiBase(configuredDomain)

        if let direct = await apiClient.fetchMovieDetail(slug: slug, baseUrl: apiBase) {
            var copy = direct
            copy.sourceOrigin = .motchillDirect
            return copy
        }

        cacheLock.lock()
        let cachedWeb = webSyncedMovieCache[slug]
        let webBase = activeWebTrendingBase
        cacheLock.unlock()

        if let cachedWeb = cachedWeb, let matchedSlug = await findBestPhimApiSlug(for: cachedWeb, apiBase: apiBase),
           let resolved = await apiClient.fetchMovieDetail(slug: matchedSlug, baseUrl: apiBase) {
            var copy = resolved
            copy.sourceOrigin = .motchillDirect
            return copy
        }

        if let htmlDetail = await htmlParser.fetchMovieDetail(baseUrl: webBase, slug: slug) {
            return htmlDetail
        }

        throw NSError(
            domain: "KZMovies",
            code: 404,
            userInfo: [NSLocalizedDescriptionKey: "Không tìm thấy thông tin phim từ \(apiBase)."]
        )
    }

    func loadSimilarMovies(configuredDomain: String, movie: MovieDetail) async -> [MovieItem] {
        let apiBase = resolveApiBase(configuredDomain)
        return await apiClient.fetchSimilarMovies(movie: movie, limit: 12, baseUrl: apiBase)
    }

    // MARK: - Stream Resolution (AVPlayer + Custom Referer/Origin)

    private struct ProbedCandidate {
        let url: String
        let referer: String
        let origin: String
        let useHeaders: Bool
    }

    func resolveEpisodeStream(configuredDomain: String, movie: MovieDetail, episode: EpisodeItem) async -> ResolvedStream {
        let apiBase = resolveApiBase(configuredDomain)
        let defaultReferer = EndpointVault.playerReferer
        let defaultOrigin = EndpointVault.playerOrigin

        var m3u8Ordered: [String] = []
        var m3u8Set = Set<String>()
        func addM3u8(_ url: String) {
            if !url.isEmpty && m3u8Set.insert(url).inserted { m3u8Ordered.append(url) }
        }

        var embedCandidate = episode.linkEmbed
        var detectedGeoBlockHost: String?
        var lastErrorSummary = ""

        addM3u8(episode.linkM3u8)
        if let q = extractEmbeddedM3u8QueryParam(embedCandidate) { addM3u8(q) }

        for server in movie.servers {
            if let sibling = server.episodes.first(where: {
                $0.slug.caseInsensitiveCompare(episode.slug) == .orderedSame ||
                $0.name.caseInsensitiveCompare(episode.name) == .orderedSame
            }) {
                addM3u8(sibling.linkM3u8)
                if let q = extractEmbeddedM3u8QueryParam(sibling.linkEmbed) { addM3u8(q) }
                if embedCandidate.isEmpty && !sibling.linkEmbed.isEmpty {
                    embedCandidate = sibling.linkEmbed
                }
            }
        }

        if m3u8Ordered.isEmpty && !episode.watchPageUrl.isEmpty {
            if let extracted = await htmlParser.extractStreamFromWatchPage(watchUrl: episode.watchPageUrl, refererBase: apiBase) {
                addM3u8(extracted.m3u8Url)
                if embedCandidate.isEmpty && !extracted.embedUrl.isEmpty {
                    embedCandidate = extracted.embedUrl
                    if let q = extractEmbeddedM3u8QueryParam(embedCandidate) { addM3u8(q) }
                }
            }
        }

        func probeWithProfiles(_ candidateUrl: String, associatedEmbed: String) async -> ProbedCandidate? {
            let embedOrigin = EndpointVault.extractOrigin(from: associatedEmbed)
            let streamOrigin = EndpointVault.extractOrigin(from: candidateUrl)
            let baseOrigin = EndpointVault.extractOrigin(from: apiBase)

            var profiles: [(String?, String?, Bool)] = [
                (defaultReferer, defaultOrigin, true),
                (nil, nil, false)
            ]
            if !embedOrigin.isEmpty && embedOrigin != defaultOrigin {
                profiles.append(("\(embedOrigin)/", embedOrigin, true))
            }
            if !streamOrigin.isEmpty && streamOrigin != embedOrigin {
                profiles.append(("\(streamOrigin)/", streamOrigin, true))
            }
            if !baseOrigin.isEmpty && baseOrigin != embedOrigin && baseOrigin != streamOrigin {
                profiles.append(("\(baseOrigin)/", baseOrigin, true))
            }

            for (ref, org, useHdr) in profiles {
                switch await apiClient.probeHlsStream(url: candidateUrl, referer: ref, origin: org) {
                case .alive(let finalUrl):
                    return ProbedCandidate(url: finalUrl, referer: ref ?? "", origin: org ?? "", useHeaders: useHdr)
                case .geoBlocked(_, let host):
                    if detectedGeoBlockHost == nil { detectedGeoBlockHost = host }
                    return nil
                case .httpError(let code, let host):
                    lastErrorSummary = "HTTP \(code) (\(host))"
                case .notHls(let host):
                    lastErrorSummary = "Định dạng luồng không hợp lệ (\(host))"
                case .networkError(let reason):
                    lastErrorSummary = reason
                }
            }
            return nil
        }

        var alivePrimary: [ProbedCandidate] = []
        for candidate in m3u8Ordered {
            if let verified = await probeWithProfiles(candidate, associatedEmbed: embedCandidate) {
                alivePrimary.append(verified)
                if alivePrimary.count >= 2 { break }
            }
        }
        if let best = alivePrimary.first {
            return ResolvedStream(
                m3u8Url: best.url,
                alternateM3u8Urls: alivePrimary.dropFirst().map { $0.url },
                embedUrl: embedCandidate,
                referer: best.referer.isEmpty ? defaultReferer : best.referer,
                origin: best.origin.isEmpty ? defaultOrigin : best.origin,
                useRefererHeader: best.useHeaders,
                sourceOrigin: .motchillDirect
            )
        }

        if !embedCandidate.isEmpty {
            if let extracted = await htmlParser.extractStreamFromWatchPage(watchUrl: embedCandidate, refererBase: apiBase),
               !extracted.m3u8Url.isEmpty, !m3u8Set.contains(extracted.m3u8Url),
               let verified = await probeWithProfiles(extracted.m3u8Url, associatedEmbed: embedCandidate) {
                return ResolvedStream(
                    m3u8Url: verified.url,
                    embedUrl: embedCandidate,
                    referer: verified.referer.isEmpty ? defaultReferer : verified.referer,
                    origin: verified.origin.isEmpty ? defaultOrigin : verified.origin,
                    useRefererHeader: verified.useHeaders,
                    sourceOrigin: .motchillDirect
                )
            }
        }

        let backup = await apiClient.fetchBackupStreams(
            slug: movie.slug,
            episodeSlug: episode.slug,
            episodeName: episode.name,
            movieName: movie.name,
            originName: movie.originName
        )
        if embedCandidate.isEmpty, let firstEmbed = backup.embeds.first {
            embedCandidate = firstEmbed
        }

        var backupCandidates: [String] = []
        var backupSet = Set<String>()
        for u in backup.m3u8 where !u.isEmpty && !m3u8Set.contains(u) && backupSet.insert(u).inserted {
            backupCandidates.append(u)
        }
        for e in backup.embeds {
            if let q = extractEmbeddedM3u8QueryParam(e), !m3u8Set.contains(q), backupSet.insert(q).inserted {
                backupCandidates.append(q)
            }
        }

        var aliveBackups: [ProbedCandidate] = []
        let firstBackupEmbed = backup.embeds.first ?? ""
        for candidate in backupCandidates {
            if let verified = await probeWithProfiles(candidate, associatedEmbed: firstBackupEmbed) {
                aliveBackups.append(verified)
                if aliveBackups.count >= 2 { break }
            }
        }

        if aliveBackups.isEmpty {
            for bEmbed in backup.embeds {
                let bOrigin = EndpointVault.extractOrigin(from: bEmbed)
                if let extracted = await htmlParser.extractStreamFromWatchPage(watchUrl: bEmbed, refererBase: bOrigin.isEmpty ? apiBase : bOrigin),
                   !extracted.m3u8Url.isEmpty, !m3u8Set.contains(extracted.m3u8Url), !backupSet.contains(extracted.m3u8Url),
                   let verified = await probeWithProfiles(extracted.m3u8Url, associatedEmbed: bEmbed) {
                    aliveBackups.append(verified)
                    break
                }
            }
        }

        if let best = aliveBackups.first {
            return ResolvedStream(
                m3u8Url: best.url,
                alternateM3u8Urls: aliveBackups.dropFirst().map { $0.url },
                embedUrl: embedCandidate,
                referer: best.referer.isEmpty ? defaultReferer : best.referer,
                origin: best.origin.isEmpty ? defaultOrigin : best.origin,
                useRefererHeader: best.useHeaders,
                sourceOrigin: .motchillMirrorApi
            )
        }

        let diagnostic: String
        if let geoHost = detectedGeoBlockHost {
            diagnostic = "Máy chủ video \(geoHost) chỉ cho phép truy cập từ IP Việt Nam. Hãy thử đổi Server hoặc tắt VPN."
        } else if !lastErrorSummary.isEmpty {
            diagnostic = "Luồng phát trực tiếp cho \(episode.name) tạm gián đoạn (\(lastErrorSummary)). Hãy thử lại hoặc đổi Server khác."
        } else if !embedCandidate.isEmpty {
            diagnostic = "Tập \(episode.name) hiện chỉ có liên kết nhúng web. Hãy thử đổi Server khác."
        } else {
            diagnostic = "Không tìm thấy luồng phát trực tiếp cho \(episode.name). Hãy thử chọn Server khác."
        }

        return ResolvedStream(
            m3u8Url: "",
            embedUrl: embedCandidate,
            referer: defaultReferer,
            origin: defaultOrigin,
            useRefererHeader: false,
            geoBlocked: detectedGeoBlockHost != null,
            diagnosticMessage: diagnostic,
            sourceOrigin: .motchillDirect
        )
    }

    func testConnection(domainOverride: String) async -> ConnectionDiagnostic {
        let normalized = PlayerSettings.normalizeDomain(domainOverride)
        let apiBase = resolveApiBase(normalized)
        let (ok, ms) = await apiClient.probeApi(baseUrl: apiBase)
        let msg = ok
            ? "Kết nối thẳng API \(apiBase) thành công (\(ms)ms)."
            : "Không thể kết nối tới \(apiBase). Vui lòng kiểm tra mạng."
        return ConnectionDiagnostic(
            domain: apiBase,
            directReachable: ok,
            directLatencyMs: ms,
            mirrorReachable: ok,
            mirrorLatencyMs: ms,
            statusMessage: msg
        )
    }

    // MARK: - Helpers

    private struct DistinctTrendingTabs {
        let recommended: [MovieItem]
        let today: [MovieItem]
        let week: [MovieItem]
        let movies: [MovieItem]
        let series: [MovieItem]
    }

    private func buildDistinctTrendingTabs(
        cinema: [MovieItem],
        latest: [MovieItem],
        weeklyExtra: [MovieItem],
        movies: [MovieItem],
        series: [MovieItem],
        preExcludedSlugs: Set<String> = []
    ) -> DistinctTrendingTabs {
        let allPool = dedupe(cinema + latest + weeklyExtra + movies + series)
        let cinemaSlugs = Set(cinema.map { $0.slug })
        let weeklySlugs = Set(weeklyExtra.map { $0.slug })
        let movieSlugs = Set(movies.map { $0.slug })
        let seriesSlugs = Set(series.map { $0.slug })

        func pickDistinct(_ candidates: [MovieItem], exclude: Set<String>, limit: Int = 10) -> [MovieItem] {
            let unique = dedupe(candidates)
            let fresh = unique.filter { !exclude.contains($0.slug) }
            if fresh.count >= limit { return Array(fresh.prefix(limit)) }
            let fallback = unique.filter { exclude.contains($0.slug) }
            return Array((fresh + fallback).prefix(limit))
        }

        let recCandidates = dedupe(cinema + movies + series + latest).sorted { a, b in
            func s(_ item: MovieItem) -> Double {
                let r = item.rating > 0 ? item.rating * 14.0 : 44.0
                let c = (item.isCinema || cinemaSlugs.contains(item.slug)) ? 16.0 : 0.0
                let q = item.quality.uppercased().contains("4K") ? 10.0 : (item.quality.uppercased().contains("FHD") ? 6.0 : 2.0)
                let p = item.posterUrl.isEmpty ? 0.0 : 4.0
                return r + c + q + p
            }
            let sa = s(a), sb = s(b)
            return sa != sb ? sa > sb : a.rating > b.rating
        }
        let topRecommended = pickDistinct(recCandidates, exclude: preExcludedSlugs)
        var used = preExcludedSlugs.union(topRecommended.map { $0.slug })

        let todayBase = dedupe(latest + Array(series.prefix(8)) + Array(movies.prefix(8)))
        let todayRanked = todayBase.enumerated().sorted { a, b in
            func s(_ idx: Int, _ item: MovieItem) -> Double {
                let rec = Double(max(0, todayBase.count - idx)) * 3.0
                let ongoing = item.episodeCurrent.lowercased().contains("tập") ? 12.0 : 0.0
                let yr = item.year >= 2026 ? 16.0 : (item.year == 2025 ? 10.0 : 0.0)
                return rec + ongoing + yr + item.rating * 1.5
            }
            return s(a.offset, a.element) > s(b.offset, b.element)
        }.map { $0.element }
        let topToday = pickDistinct(todayRanked, exclude: used)
        used.formUnion(topToday.map { $0.slug })

        let weekRanked = dedupe(weeklyExtra + series + movies + latest + cinema).sorted { a, b in
            func s(_ item: MovieItem) -> Double {
                let wb = weeklySlugs.contains(item.slug) ? 22.0 : 0.0
                let r = item.rating > 0 ? item.rating * 9.5 : 40.0
                let ep = item.episodeCurrent.lowercased()
                let done = (ep.contains("hoàn") || ep.contains("full")) ? 8.0 : 0.0
                let l = item.lang.lowercased()
                let audio = (l.contains("thuyết") || l.contains("lồng")) ? 5.0 : 0.0
                let yr = item.year >= 2024 ? 7.0 : 0.0
                return wb + r + done + audio + yr
            }
            let sa = s(a), sb = s(b)
            return sa != sb ? sa > sb : a.year > b.year
        }
        let topWeek = pickDistinct(weekRanked, exclude: used)
        used.formUnion(topWeek.map { $0.slug })

        let singlePool = dedupe(movies + cinema + allPool)
            .filter { movieSlugs.contains($0.slug) || isLikelySingle($0) }
            .sorted { a, b in
                func s(_ item: MovieItem) -> Double {
                    let r = item.rating > 0 ? item.rating * 11.5 : 42.0
                    let yr = item.year >= 2025 ? 14.0 : (item.year >= 2023 ? 7.0 : 0.0)
                    let q = (item.quality.uppercased().contains("4K") || item.quality.uppercased().contains("FHD")) ? 6.0 : 2.0
                    let nb = movieSlugs.contains(item.slug) ? 8.0 : 0.0
                    return r + yr + q + nb
                }
                let sa = s(a), sb = s(b)
                return sa != sb ? sa > sb : a.year > b.year
            }
        let topMovies = pickDistinct(singlePool, exclude: used)

        let seriesPool = dedupe(series + allPool)
            .filter { (seriesSlugs.contains($0.slug) || isLikelySeries($0)) && $0.type.lowercased() != "single" }
            .sorted { a, b in
                func s(_ item: MovieItem) -> Double {
                    let r = item.rating > 0 ? item.rating * 11.5 : 42.0
                    let yr = item.year >= 2025 ? 12.0 : (item.year >= 2023 ? 6.0 : 0.0)
                    let sb = seriesSlugs.contains(item.slug) ? 8.0 : 0.0
                    let ep = item.episodeCurrent.lowercased()
                    let st = (ep.contains("tập") || ep.contains("hoàn")) ? 6.0 : 0.0
                    return r + yr + sb + st
                }
                let sa = s(a), sb = s(b)
                return sa != sb ? sa > sb : a.year > b.year
            }
        let excludeSeries = used.union(topMovies.map { $0.slug })
        let topSeries = pickDistinct(seriesPool, exclude: excludeSeries)

        return DistinctTrendingTabs(
            recommended: topRecommended,
            today: topToday,
            week: topWeek,
            movies: topMovies,
            series: topSeries
        )
    }

    private func isLikelySingle(_ item: MovieItem) -> Bool {
        let t = item.type.lowercased()
        if t == "single" { return true }
        if t == "series" || t == "tvshows" { return false }
        let ep = item.episodeCurrent.lowercased()
        return ep.contains("full") && !ep.contains("tập")
    }

    private func isLikelySeries(_ item: MovieItem) -> Bool {
        let t = item.type.lowercased()
        if t == "series" { return true }
        if t == "single" { return false }
        let ep = item.episodeCurrent.lowercased()
        return ep.contains("tập") || ep.contains("hoàn tất")
    }

    private func isDistinct(_ candidate: [MovieItem], from existing: [[MovieItem]], maxOverlap: Double) -> Bool {
        let cSlugs = Set(candidate.map { $0.slug })
        guard !cSlugs.isEmpty else { return false }
        for list in existing {
            let eSlugs = Set(list.map { $0.slug })
            let overlap = cSlugs.intersection(eSlugs).count
            if Double(overlap) / Double(cSlugs.count) >= maxOverlap { return false }
        }
        return true
    }

    private func enrichAndCache(_ webList: [MovieItem], bySlug: [String: MovieItem], byTitle: [String: MovieItem]) -> [MovieItem] {
        var result: [MovieItem] = []
        cacheLock.lock()
        defer { cacheLock.unlock() }
        for web in webList.prefix(10) {
            let matched = bySlug[web.slug.lowercased()] ?? byTitle[Formatters.normalizeMatchWords(web.name)]
            let merged: MovieItem
            if let m = matched {
                merged = MovieItem(
                    slug: m.slug,
                    name: web.name,
                    originName: web.originName.isEmpty ? m.originName : web.originName,
                    posterUrl: web.posterUrl.isEmpty ? m.posterUrl : web.posterUrl,
                    thumbUrl: m.thumbUrl.isEmpty ? web.thumbUrl : m.thumbUrl,
                    year: web.year > 0 ? web.year : m.year,
                    quality: web.quality.isEmpty ? m.quality : web.quality,
                    lang: web.lang.isEmpty ? m.lang : web.lang,
                    episodeCurrent: web.episodeCurrent.isEmpty ? m.episodeCurrent : web.episodeCurrent,
                    type: m.type.isEmpty ? web.type : m.type,
                    rating: web.rating > 0 ? web.rating : m.rating,
                    categorySlugs: m.categorySlugs.isEmpty ? web.categorySlugs : m.categorySlugs,
                    countrySlugs: m.countrySlugs.isEmpty ? web.countrySlugs : m.countrySlugs,
                    viewCountLabel: web.viewCountLabel,
                    sourceUrl: web.sourceUrl
                )
            } else {
                merged = web
            }
            webSyncedMovieCache[merged.slug] = merged
            if web.slug != merged.slug { webSyncedMovieCache[web.slug] = merged }
            result.append(merged)
        }
        return result
    }

    private func findBestPhimApiSlug(for webMovie: MovieItem, apiBase: String) async -> String? {
        let baseTitle = webMovie.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = baseTitle.replacingOccurrences(of: #"\s*\([^)]*\)\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let queries = Array(NSOrderedSet(array: [baseTitle, stripped, webMovie.originName].filter { !$0.isEmpty }).compactMap { $0 as? String })

        let titleKey = Formatters.normalizeMatchWords(baseTitle)
        let strippedKey = Formatters.normalizeMatchWords(stripped)
        let originKey = Formatters.normalizeMatchWords(webMovie.originName)

        var bestSlug: String?
        var bestScore = -1

        for query in queries {
            let results = await apiClient.searchMovies(keyword: query, page: 1, baseUrl: apiBase)
            for item in results {
                var score = 0
                let itemTitle = Formatters.normalizeMatchWords(item.name)
                let itemOrigin = Formatters.normalizeMatchWords(item.originName)
                if item.slug.caseInsensitiveCompare(webMovie.slug) == .orderedSame { score += 100 }
                if !titleKey.isEmpty && itemTitle == titleKey { score += 80 }
                else if !strippedKey.isEmpty && itemTitle == strippedKey { score += 60 }
                else if !strippedKey.isEmpty && itemTitle.contains(strippedKey) { score += 35 }
                if !originKey.isEmpty && itemOrigin == originKey { score += 70 }
                if webMovie.year > 0 && item.year == webMovie.year { score += 25 }
                if score > bestScore {
                    bestScore = score
                    bestSlug = item.slug
                }
            }
            if bestScore >= 80 { break }
        }
        return bestScore >= 35 ? bestSlug : nil
    }

    private func extractEmbeddedM3u8QueryParam(_ embedUrl: String) -> String? {
        guard !embedUrl.isEmpty, embedUrl.contains("?"),
              let components = URLComponents(string: embedUrl),
              let items = components.queryItems else { return nil }
        for item in items {
            guard let val = item.value else { continue }
            let decoded = val.removingPercentEncoding ?? val
            let lower = decoded.lowercased()
            if (lower.hasPrefix("http://") || lower.hasPrefix("https://")),
               let pathPart = decoded.components(separatedBy: "?").first,
               pathPart.lowercased().hasSuffix(".m3u8") {
                return decoded
            }
        }
        return nil
    }

    private func resolveWebTrendingBase(_ configured: String) -> String {
        let clean = configured.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let lower = clean.lowercased()
        if lower.contains("motphim") || lower.contains("motchill") {
            return (lower.hasPrefix("http://") || lower.hasPrefix("https://")) ? clean : "https://\(clean)"
        }
        return EndpointVault.webTrendingBase
    }

    private func resolveApiBase(_ configured: String) -> String {
        let clean = configured.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let lower = clean.lowercased()
        if lower.contains("motchill") || lower.contains("motphim") || clean.isEmpty {
            return EndpointVault.primaryApiBase
        }
        return EndpointVault.sanitizeHttpsUrl(clean)?.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? EndpointVault.primaryApiBase
    }

    private func dedupe(_ items: [MovieItem]) -> [MovieItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.slug).inserted }
    }
}
