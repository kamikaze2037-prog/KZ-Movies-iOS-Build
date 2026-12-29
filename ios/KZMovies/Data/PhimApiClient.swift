import Foundation

/// Resilient Vietnamese movie catalog API client (KKPhim / OPhim / NguonC ecosystem).
/// Full Swift port of Android's `PhimApiClient.kt`.
final class PhimApiClient {
    enum HlsProbeResult {
        case alive(finalUrl: String)
        case geoBlocked(httpCode: Int, host: String)
        case httpError(httpCode: Int, host: String)
        case notHls(host: String)
        case networkError(reason: String)
    }

    private let catalogSession: URLSession
    private let probeSession: URLSession

    init() {
        let catConfig = URLSessionConfiguration.default
        catConfig.timeoutIntervalForRequest = 8
        catConfig.timeoutIntervalForResource = 12
        catConfig.httpMaximumConnectionsPerHost = 10
        catConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
        catConfig.httpAdditionalHeaders = [
            "User-Agent": EndpointVault.userAgent,
            "Accept": "application/json"
        ]
        self.catalogSession = URLSession(configuration: catConfig)

        let probeConfig = URLSessionConfiguration.default
        probeConfig.timeoutIntervalForRequest = 6
        probeConfig.timeoutIntervalForResource = 10
        probeConfig.httpMaximumConnectionsPerHost = 8
        probeConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.probeSession = URLSession(configuration: probeConfig)
    }

    private var primaryApi: String { EndpointVault.primaryApiBase }
    private var primaryImgCdn: String { EndpointVault.primaryImageCdn }
    private var backupApi: String { EndpointVault.backupApiBase }
    private var backupImgCdn: String { EndpointVault.backupImageCdn }
    private var nguoncApi: String { EndpointVault.nguoncApiBase }

    func probeApi(baseUrl: String? = nil) async -> (Bool, Int64) {
        let start = Date()
        let items = await fetchLatestMovies(page: 1, limit: 10, baseUrl: baseUrl ?? primaryApi)
        let ms = Int64(max(1, Date().timeIntervalSince(start) * 1000))
        return (!items.isEmpty, ms)
    }

    func fetchLatestMovies(page: Int = 1, limit: Int = 20, baseUrl: String? = nil) async -> [MovieItem] {
        let apiBase = normalizeApiBase(baseUrl ?? primaryApi)
        if let v1Obj = await requestJson("\(apiBase)/v1/api/danh-sach/phim-moi-cap-nhat?page=\(page)&limit=\(limit)") {
            let parsed = parseV1DataList(v1Obj, defaultCdn: primaryImgCdn)
            if !parsed.isEmpty { return parsed }
        }
        if let legacyObj = await requestJson("\(apiBase)/danh-sach/phim-moi-cap-nhat?page=\(page)") {
            let parsed = parseTopLevelList(legacyObj, defaultCdn: primaryImgCdn)
            if !parsed.isEmpty { return parsed }
        }
        if let backupObj = await requestJson("\(backupApi)/danh-sach/phim-moi-cap-nhat?page=\(page)") {
            return parseTopLevelList(backupObj, defaultCdn: backupImgCdn)
        }
        return []
    }

    func fetchByCategory(
        _ categorySlug: String,
        page: Int = 1,
        limit: Int = 20,
        sortField: String = "modified.time",
        baseUrl: String? = nil
    ) async -> [MovieItem] {
        if categorySlug.isEmpty || categorySlug == "phim-moi" || categorySlug == "phim-moi-cap-nhat" {
            return await fetchLatestMovies(page: page, limit: limit, baseUrl: baseUrl)
        }
        let apiBase = normalizeApiBase(baseUrl ?? primaryApi)
        let url = "\(apiBase)/v1/api/danh-sach/\(categorySlug)?page=\(page)&limit=\(limit)&sort_field=\(sortField)&sort_type=desc"
        guard let obj = await requestJson(url) else { return [] }
        return parseV1DataList(obj, defaultCdn: primaryImgCdn)
    }

    func fetchFilteredCatalog(
        categorySlug: String,
        genreSlugs: [String] = [],
        countrySlug: String = "",
        year: String = "",
        page: Int = 1,
        limit: Int = 24,
        baseUrl: String? = nil
    ) async -> [MovieItem] {
        let apiBase = normalizeApiBase(baseUrl ?? primaryApi)
        let cleanCategory = categorySlug.trimmingCharacters(in: .whitespacesAndNewlines)
        var seenGenre = Set<String>()
        let cleanGenres = genreSlugs
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seenGenre.insert($0).inserted }
        let cleanCountry = countrySlug.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanYear = year.trimmingCharacters(in: .whitespacesAndNewlines)

        let isDefaultCategory = cleanCategory.isEmpty || cleanCategory == "phim-moi-cap-nhat" || cleanCategory == "phim-moi"
        let isTopRated = cleanCategory == "top-rated"

        if isDefaultCategory && cleanGenres.isEmpty && cleanCountry.isEmpty && cleanYear.isEmpty {
            return await fetchLatestMovies(page: page, limit: limit, baseUrl: apiBase)
        }

        let activeDimensions = ((!isDefaultCategory && !isTopRated) ? 1 : 0)
            + cleanGenres.count
            + (cleanCountry.isEmpty ? 0 : 1)
            + (cleanYear.isEmpty ? 0 : 1)

        let fetchLimit: Int
        if activeDimensions >= 2 {
            fetchLimit = 48
        } else if isTopRated {
            fetchLimit = 36
        } else {
            fetchLimit = max(limit, 24)
        }
        let sortField = isTopRated ? "year" : "modified.time"

        func buildUrl(
            base: String,
            path: String,
            page: Int,
            lim: Int,
            catParam: String = "",
            countryParam: String = "",
            yearParam: String = ""
        ) -> String {
            var params = [
                "page=\(page)",
                "limit=\(lim)",
                "sort_field=\(sortField)",
                "sort_type=desc"
            ]
            if !catParam.isEmpty {
                params.append("category=\(Self.urlEncode(catParam))")
            }
            if !countryParam.isEmpty {
                params.append("country=\(Self.urlEncode(countryParam))")
            }
            if !yearParam.isEmpty {
                params.append("year=\(Self.urlEncode(yearParam))")
            }
            return "\(base)\(path)?\(params.joined(separator: "&"))"
        }

        let primaryGenre = cleanGenres.first ?? ""
        let primaryUrl: String
        if !isDefaultCategory && !isTopRated {
            primaryUrl = buildUrl(
                base: apiBase,
                path: "/v1/api/danh-sach/\(cleanCategory)",
                page: page,
                lim: fetchLimit,
                catParam: primaryGenre,
                countryParam: cleanCountry,
                yearParam: cleanYear
            )
        } else if !cleanGenres.isEmpty {
            primaryUrl = buildUrl(
                base: apiBase,
                path: "/v1/api/the-loai/\(primaryGenre)",
                page: page,
                lim: fetchLimit,
                countryParam: cleanCountry,
                yearParam: cleanYear
            )
        } else if !cleanCountry.isEmpty {
            primaryUrl = buildUrl(
                base: apiBase,
                path: "/v1/api/quoc-gia/\(cleanCountry)",
                page: page,
                lim: fetchLimit,
                yearParam: cleanYear
            )
        } else if !cleanYear.isEmpty {
            primaryUrl = buildUrl(
                base: apiBase,
                path: "/v1/api/nam/\(cleanYear)",
                page: page,
                lim: fetchLimit
            )
        } else {
            primaryUrl = buildUrl(
                base: apiBase,
                path: "/v1/api/danh-sach/phim-chieu-rap",
                page: page,
                lim: fetchLimit
            )
        }

        let trustedCinema = (cleanCategory == "phim-chieu-rap")
        let primaryObj = await requestJson(primaryUrl)
        var rawPool: [MovieItem] = []
        if let primaryObj = primaryObj {
            rawPool.append(contentsOf: parseV1DataList(primaryObj, defaultCdn: primaryImgCdn))
        } else {
            let backupUrl = primaryUrl.replacingOccurrences(of: apiBase, with: backupApi)
            if let backupObj = await requestJson(backupUrl) {
                rawPool.append(contentsOf: parseV1DataList(backupObj, defaultCdn: backupImgCdn))
            }
        }

        var seenSlugs = Set<String>()
        var strictMatches = rawPool.filter { item in
            guard seenSlugs.insert(item.slug).inserted else { return false }
            return matchesAllFilters(
                movie: item,
                categorySlug: cleanCategory,
                genreSlugs: cleanGenres,
                countrySlug: cleanCountry,
                year: cleanYear,
                trustedCinemaEndpoint: trustedCinema
            )
        }

        let needsSupplement = (activeDimensions >= 2 && strictMatches.count < 14)
            || (isTopRated && strictMatches.count < 18)
            || (cleanGenres.count >= 2 && strictMatches.count < 14)

        if needsSupplement {
            var secondaryUrls: [String] = []
            if isTopRated && cleanGenres.isEmpty && cleanCountry.isEmpty && cleanYear.isEmpty {
                secondaryUrls.append(buildUrl(base: apiBase, path: "/v1/api/danh-sach/phim-bo", page: page, lim: fetchLimit))
            }
            if cleanGenres.count >= 2 {
                secondaryUrls.append(buildUrl(
                    base: apiBase,
                    path: "/v1/api/the-loai/\(cleanGenres[1])",
                    page: page,
                    lim: fetchLimit,
                    countryParam: cleanCountry,
                    yearParam: cleanYear
                ))
            }
            if !cleanCountry.isEmpty && ((!isDefaultCategory && !isTopRated) || !cleanGenres.isEmpty) {
                secondaryUrls.append(buildUrl(
                    base: apiBase,
                    path: "/v1/api/quoc-gia/\(cleanCountry)",
                    page: page,
                    lim: fetchLimit,
                    catParam: primaryGenre,
                    yearParam: cleanYear
                ))
            }
            if !primaryGenre.isEmpty && !isDefaultCategory && !isTopRated {
                secondaryUrls.append(buildUrl(
                    base: apiBase,
                    path: "/v1/api/the-loai/\(primaryGenre)",
                    page: page,
                    lim: fetchLimit,
                    countryParam: cleanCountry,
                    yearParam: cleanYear
                ))
            }
            if rawPool.count >= 16 {
                secondaryUrls.append(primaryUrl.replacingOccurrences(of: "page=\(page)", with: "page=\(page + 1)"))
            }

            let uniqueUrls = Array(Set(secondaryUrls)).prefix(3)
            if !uniqueUrls.isEmpty {
                let extraItems = await withTaskGroup(of: [MovieItem].self) { group -> [MovieItem] in
                    for secUrl in uniqueUrls {
                        group.addTask { [weak self] in
                            guard let self = self, let obj = await self.requestJson(secUrl) else { return [] }
                            return self.parseV1DataList(obj, defaultCdn: self.primaryImgCdn)
                        }
                    }
                    var combined: [MovieItem] = []
                    for await batch in group {
                        combined.append(contentsOf: batch)
                    }
                    return combined
                }

                for candidate in extraItems {
                    guard !seenSlugs.contains(candidate.slug) else { continue }
                    if matchesAllFilters(
                        movie: candidate,
                        categorySlug: cleanCategory,
                        genreSlugs: cleanGenres,
                        countrySlug: cleanCountry,
                        year: cleanYear,
                        trustedCinemaEndpoint: false
                    ) {
                        strictMatches.append(candidate)
                        seenSlugs.insert(candidate.slug)
                    }
                }
            }
        }

        if isTopRated {
            return strictMatches.sorted {
                if $0.rating != $1.rating { return $0.rating > $1.rating }
                return $0.year > $1.year
            }
        }
        return strictMatches
    }

    func fetchSimilarMovies(movie: MovieDetail, limit: Int = 12, baseUrl: String? = nil) async -> [MovieItem] {
        let apiBase = normalizeApiBase(baseUrl ?? primaryApi)
        let genreSlugs = (movie.categorySlugs.isEmpty ? movie.categories.map(Formatters.slugifyVietnamese) : movie.categorySlugs)
            .filter { !$0.isEmpty }
        let countrySlugs = (movie.countrySlugs.isEmpty ? movie.countries.map(Formatters.slugifyVietnamese) : movie.countrySlugs)
            .filter { !$0.isEmpty }

        let typeListSlug: String
        switch movie.type.lowercased() {
        case "single": typeListSlug = "phim-le"
        case "hoathinh": typeListSlug = "hoat-hinh"
        case "tvshows": typeListSlug = "tv-shows"
        default: typeListSlug = "phim-bo"
        }

        let primaryGenre = genreSlugs.first ?? ""
        let secondGenre = genreSlugs.count > 1 ? genreSlugs[1] : ""
        let primaryCountry = countrySlugs.first ?? ""

        var candidateUrls: [String] = []
        if !primaryGenre.isEmpty && !primaryCountry.isEmpty {
            candidateUrls.append("\(apiBase)/v1/api/the-loai/\(primaryGenre)?page=1&limit=24&country=\(primaryCountry)")
        }
        if !primaryGenre.isEmpty {
            candidateUrls.append("\(apiBase)/v1/api/danh-sach/\(typeListSlug)?page=1&limit=24&category=\(primaryGenre)")
        }
        if !secondGenre.isEmpty {
            let countryQuery = primaryCountry.isEmpty ? "" : "&country=\(primaryCountry)"
            candidateUrls.append("\(apiBase)/v1/api/the-loai/\(secondGenre)?page=1&limit=18\(countryQuery)")
        } else if !primaryCountry.isEmpty {
            candidateUrls.append("\(apiBase)/v1/api/quoc-gia/\(primaryCountry)?page=1&limit=18")
        }
        if candidateUrls.isEmpty {
            candidateUrls.append("\(apiBase)/v1/api/danh-sach/\(typeListSlug)?page=1&limit=20")
        }

        let urls = Array(NSOrderedSet(array: candidateUrls).compactMap { $0 as? String }).prefix(3)
        let fetched = await withTaskGroup(of: [MovieItem].self) { group -> [MovieItem] in
            for url in urls {
                group.addTask { [weak self] in
                    guard let self = self, let obj = await self.requestJson(url) else { return [] }
                    return self.parseV1DataList(obj, defaultCdn: self.primaryImgCdn)
                }
            }
            var out: [MovieItem] = []
            for await batch in group { out.append(contentsOf: batch) }
            return out
        }

        var seen = Set<String>()
        let unique = fetched.filter { $0.slug != movie.slug && seen.insert($0.slug).inserted }

        let targetGenres = Set(genreSlugs)
        let targetCountries = Set(countrySlugs)

        func score(_ item: MovieItem) -> Double {
            let itemGenres = Set(item.categorySlugs.isEmpty ? item.categories.map(Formatters.slugifyVietnamese) : item.categorySlugs)
            let itemCountries = Set(item.countrySlugs.isEmpty ? item.countries.map(Formatters.slugifyVietnamese) : item.countrySlugs)
            let sharedGenres = targetGenres.intersection(itemGenres).count
            let sharedCountries = targetCountries.intersection(itemCountries).count
            let sameType = item.type.caseInsensitiveCompare(movie.type) == .orderedSame ? 22.0 : 0.0
            let yearDiff = (item.year > 0 && movie.year > 0) ? abs(item.year - movie.year) : 10
            let yearBonus: Double = yearDiff <= 2 ? 10.0 : (yearDiff <= 5 ? 5.0 : 0.0)
            let ratingBonus = min(max(item.rating, 0), 10) * 1.4
            return Double(sharedGenres) * 36.0 + Double(sharedCountries) * 18.0 + sameType + yearBonus + ratingBonus
        }

        return Array(
            unique.sorted {
                let s0 = score($0), s1 = score($1)
                if s0 != s1 { return s0 > s1 }
                if $0.rating != $1.rating { return $0.rating > $1.rating }
                return $0.year > $1.year
            }.prefix(limit)
        )
    }

    func searchMovies(keyword: String, page: Int = 1, limit: Int = 24, baseUrl: String? = nil) async -> [MovieItem] {
        let apiBase = normalizeApiBase(baseUrl ?? primaryApi)
        let encoded = Self.urlEncode(keyword.trimmingCharacters(in: .whitespacesAndNewlines))
        let url = "\(apiBase)/v1/api/tim-kiem?keyword=\(encoded)&page=\(page)&limit=\(limit)"
        guard let obj = await requestJson(url) else { return [] }
        return parseV1DataList(obj, defaultCdn: primaryImgCdn)
    }

    func fetchMovieDetail(slug: String, baseUrl: String? = nil) async -> MovieDetail? {
        let apiBase = normalizeApiBase(baseUrl ?? primaryApi)
        if let primary = await requestJson("\(apiBase)/phim/\(slug)"),
           let parsed = parseMovieDetail(primary, defaultCdn: primaryImgCdn) {
            return parsed
        }
        if let backup = await requestJson("\(backupApi)/phim/\(slug)") {
            return parseMovieDetail(backup, defaultCdn: backupImgCdn)
        }
        return nil
    }

    func fetchBackupStreams(
        slug: String,
        episodeSlug: String,
        episodeName: String,
        movieName: String = "",
        originName: String = ""
    ) async -> (m3u8: [String], embeds: [String]) {
        var m3u8Ordered: [String] = []
        var m3u8Set = Set<String>()
        var embedOrdered: [String] = []
        var embedSet = Set<String>()

        func addM3u8(_ url: String) {
            if !url.isEmpty && m3u8Set.insert(url).inserted { m3u8Ordered.append(url) }
        }
        func addEmbed(_ url: String) {
            if !url.isEmpty && embedSet.insert(url).inserted { embedOrdered.append(url) }
        }

        func collectOphim(_ detail: MovieDetail?) {
            guard let detail = detail else { return }
            for server in detail.servers {
                if let ep = matchEpisode(server.episodes, targetSlug: episodeSlug, targetName: episodeName) {
                    addM3u8(ep.linkM3u8)
                    addEmbed(ep.linkEmbed)
                }
            }
        }

        func collectNguonc(_ root: [String: Any]?) {
            guard let movie = root?["movie"] as? [String: Any],
                  let servers = movie["episodes"] as? [[String: Any]] else { return }
            for server in servers {
                guard let items = server["items"] as? [[String: Any]] else { continue }
                let eps = items.map { o in
                    EpisodeItem(
                        name: Self.str(o, "name"),
                        slug: Self.str(o, "slug"),
                        linkM3u8: Self.str(o, "m3u8"),
                        linkEmbed: Self.str(o, "embed")
                    )
                }
                if let ep = matchEpisode(eps, targetSlug: episodeSlug, targetName: episodeName) {
                    addM3u8(ep.linkM3u8)
                    addEmbed(ep.linkEmbed)
                }
            }
        }

        if let ophimObj = await requestJson("\(backupApi)/phim/\(slug)") {
            collectOphim(parseMovieDetail(ophimObj, defaultCdn: backupImgCdn))
        }
        collectNguonc(await requestJson("\(nguoncApi)/api/film/\(slug)"))

        let queries = Array(NSOrderedSet(array: [movieName, originName]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 }).compactMap { $0 as? String })

        if !queries.isEmpty && m3u8Ordered.isEmpty {
            let targetKeys = Set(queries.map(Formatters.normalizeTitleKey).filter { !$0.isEmpty })

            for q in queries {
                let encoded = Self.urlEncode(q)
                guard let searchRes = await requestJson("\(backupApi)/v1/api/tim-kiem?keyword=\(encoded)&limit=8"),
                      let data = searchRes["data"] as? [String: Any],
                      let items = data["items"] as? [[String: Any]] else { continue }

                if let matchedSlug = items.first(where: { item in
                    let itemSlug = Self.str(item, "slug")
                    guard !itemSlug.isEmpty && itemSlug != slug else { return false }
                    let n1 = Formatters.normalizeTitleKey(Self.str(item, "name"))
                    let n2 = Formatters.normalizeTitleKey(Self.str(item, "origin_name"))
                    return targetKeys.contains(n1) || targetKeys.contains(n2) ||
                        targetKeys.contains { k in
                            (!n1.isEmpty && (n1.contains(k) || k.contains(n1))) ||
                            (!n2.isEmpty && (n2.contains(k) || k.contains(n2)))
                        }
                }).map({ Self.str($0, "slug") }), !matchedSlug.isEmpty {
                    if let detailObj = await requestJson("\(backupApi)/phim/\(matchedSlug)") {
                        collectOphim(parseMovieDetail(detailObj, defaultCdn: backupImgCdn))
                    }
                    break
                }
            }

            for q in queries {
                let encoded = Self.urlEncode(q)
                guard let searchRes = await requestJson("\(nguoncApi)/api/films/search?keyword=\(encoded)"),
                      let items = searchRes["items"] as? [[String: Any]] else { continue }

                if let matchedSlug = items.first(where: { item in
                    let itemSlug = Self.str(item, "slug")
                    guard !itemSlug.isEmpty && itemSlug != slug else { return false }
                    let n1 = Formatters.normalizeTitleKey(Self.str(item, "name"))
                    let n2 = Formatters.normalizeTitleKey(Self.str(item, "original_name"))
                    return targetKeys.contains(n1) || targetKeys.contains(n2) ||
                        targetKeys.contains { k in
                            (!n1.isEmpty && (n1.contains(k) || k.contains(n1))) ||
                            (!n2.isEmpty && (n2.contains(k) || k.contains(n2)))
                        }
                }).map({ Self.str($0, "slug") }), !matchedSlug.isEmpty {
                    collectNguonc(await requestJson("\(nguoncApi)/api/film/\(matchedSlug)"))
                    break
                }
            }
        }

        return (m3u8Ordered, embedOrdered)
    }

    func probeHlsStream(url: String, referer: String? = nil, origin: String? = nil) async -> HlsProbeResult {
        guard !url.isEmpty else { return .networkError(reason: "Empty URL") }
        return await verifyHlsManifestRecursive(url: url, referer: referer, origin: origin, depth: 0)
    }

    private func verifyHlsManifestRecursive(url: String, referer: String?, origin: String?, depth: Int) async -> HlsProbeResult {
        if depth > 2 { return .alive(finalUrl: url) }
        guard let safeUrl = EndpointVault.sanitizeHttpsUrl(url),
              let parsedUrl = URL(string: safeUrl) else {
            return .notHls(host: "blocked")
        }

        var request = URLRequest(url: parsedUrl)
        request.httpMethod = "GET"
        request.timeoutInterval = 6
        request.setValue(EndpointVault.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        if let referer = referer, !referer.isEmpty {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        if let origin = origin, !origin.isEmpty {
            request.setValue(origin, forHTTPHeaderField: "Origin")
        }

        do {
            let (data, response) = try await probeSession.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .networkError(reason: "Invalid response")
            }
            let finalUrl = http.url ?? parsedUrl
            let host = finalUrl.host ?? parsedUrl.host ?? ""
            let previewData = data.prefix(16_384)
            let preview = String(data: previewData, encoding: .utf8) ?? ""

            if !(200...299).contains(http.statusCode) {
                let lower = preview.lowercased()
                let isGeoBlock = lower.contains("mạng trong nước")
                    || lower.contains("mang trong nuoc")
                    || (lower.contains("debug: ip") && lower.contains("country"))
                return isGeoBlock
                    ? .geoBlocked(httpCode: http.statusCode, host: host)
                    : .httpError(httpCode: http.statusCode, host: host)
            }

            let trimmed = preview.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("#EXTM3U") else {
                return .notHls(host: host)
            }

            if trimmed.contains("#EXT-X-STREAM-INF") {
                let variantLines = trimmed
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && !$0.hasPrefix("#") }
                guard !variantLines.isEmpty else { return .notHls(host: host) }

                var lastFailure: HlsProbeResult = .notHls(host: host)
                for line in variantLines {
                    guard let resolved = URL(string: line, relativeTo: finalUrl)?.absoluteURL.absoluteString else { continue }
                    let sub = await verifyHlsManifestRecursive(url: resolved, referer: referer, origin: origin, depth: depth + 1)
                    if case .alive = sub {
                        return .alive(finalUrl: finalUrl.absoluteString)
                    }
                    if case .geoBlocked = sub {
                        return sub
                    }
                    lastFailure = sub
                }
                return lastFailure
            }

            return .alive(finalUrl: finalUrl.absoluteString)
        } catch {
            return .networkError(reason: error.localizedDescription)
        }
    }

    // MARK: - Filtering & Matching

    private func matchesAllFilters(
        movie: MovieItem,
        categorySlug: String,
        genreSlugs: [String],
        countrySlug: String,
        year: String,
        trustedCinemaEndpoint: Bool
    ) -> Bool {
        if !categorySlug.isEmpty && categorySlug != "phim-moi-cap-nhat" && categorySlug != "phim-moi" && categorySlug != "top-rated" {
            let typeLower = movie.type.lowercased()
            let langLower = movie.lang.lowercased()
            let epLower = movie.episodeCurrent.lowercased()
            let ok: Bool
            switch categorySlug {
            case "phim-bo":
                ok = typeLower == "series" || (typeLower != "single" && epLower.contains("tập"))
            case "phim-le":
                ok = typeLower == "single" || (typeLower != "series" && epLower == "full")
            case "hoat-hinh":
                ok = typeLower == "hoathinh"
                    || movie.categorySlugs.contains("hoat-hinh")
                    || movie.categories.contains { $0.lowercased().contains("hoạt hình") }
            case "tv-shows":
                ok = typeLower == "tvshows" || movie.categorySlugs.contains("tv-shows")
            case "phim-vietsub":
                ok = langLower.contains("vietsub") || langLower.contains("phụ đề")
            case "phim-thuyet-minh":
                ok = langLower.contains("thuyết minh") || langLower.contains("thuyet minh")
            case "phim-long-tieng":
                ok = langLower.contains("lồng tiếng") || langLower.contains("long tieng")
            case "phim-chieu-rap":
                ok = movie.isCinema || trustedCinemaEndpoint
            default:
                ok = true
            }
            if !ok { return false }
        }

        if !genreSlugs.isEmpty {
            let itemGenres = Set((movie.categorySlugs + movie.categories.map(Formatters.slugifyVietnamese)).filter { !$0.isEmpty })
            if !itemGenres.isEmpty && !genreSlugs.allSatisfy({ itemGenres.contains($0) }) {
                return false
            }
        }

        if !countrySlug.isEmpty {
            let itemCountries = Set((movie.countrySlugs + movie.countries.map(Formatters.slugifyVietnamese)).filter { !$0.isEmpty })
            if !itemCountries.isEmpty && !itemCountries.contains(countrySlug) {
                return false
            }
        }

        if let targetYear = Int(year), movie.year > 0 && movie.year != targetYear {
            return false
        }

        return true
    }

    private func matchEpisode(_ episodes: [EpisodeItem], targetSlug: String, targetName: String) -> EpisodeItem? {
        guard !episodes.isEmpty else { return nil }
        let normName = normalizeEpToken(targetName)
        let normSlug = normalizeEpToken(targetSlug)
        if let exact = episodes.first(where: {
            $0.slug.caseInsensitiveCompare(targetSlug) == .orderedSame ||
            $0.name.caseInsensitiveCompare(targetName) == .orderedSame
        }) {
            return exact
        }
        if let fuzzy = episodes.first(where: {
            let n1 = normalizeEpToken($0.name)
            let n2 = normalizeEpToken($0.slug)
            return (!normName.isEmpty && (n1 == normName || n2 == normName)) ||
                   (!normSlug.isEmpty && (n1 == normSlug || n2 == normSlug))
        }) {
            return fuzzy
        }
        return episodes.count == 1 ? episodes.first : nil
    }

    private func normalizeEpToken(_ raw: String) -> String {
        if let range = raw.range(of: "\\d+", options: .regularExpression) {
            let stripped = String(raw[range]).drop { $0 == "0" }
            return stripped.isEmpty ? "0" : String(stripped)
        }
        return raw.lowercased().replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
    }

    // MARK: - JSON Parsing

    private func normalizeApiBase(_ raw: String) -> String {
        EndpointVault.sanitizeHttpsUrl(raw)?.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? primaryApi
    }

    private func requestJson(_ urlString: String) async -> [String: Any]? {
        guard let safe = EndpointVault.sanitizeHttpsUrl(urlString),
              let url = URL(string: safe) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        do {
            let (data, response) = try await catalogSession.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return try JSONSerialization.jsonObject(with: data) as? [String: Any]
        } catch {
            return nil
        }
    }

    private func parseTopLevelList(_ root: [String: Any], defaultCdn: String) -> [MovieItem] {
        let pathImage = Self.str(root, "pathImage")
        let cdn = pathImage.isEmpty ? defaultCdn : pathImage
        guard let items = root["items"] as? [[String: Any]] else { return [] }
        return items.compactMap { parseMovieObject($0, cdnBase: cdn) }
    }

    private func parseV1DataList(_ root: [String: Any], defaultCdn: String) -> [MovieItem] {
        guard let data = root["data"] as? [String: Any],
              let items = data["items"] as? [[String: Any]] else { return [] }
        let appCdn = Self.str(data, "APP_DOMAIN_CDN_IMAGE")
        let cdn = appCdn.isEmpty ? defaultCdn : appCdn
        return items.compactMap { parseMovieObject($0, cdnBase: cdn) }
    }

    private func parseMovieObject(_ obj: [String: Any], cdnBase: String) -> MovieItem? {
        let slug = Self.str(obj, "slug")
        let name = Self.str(obj, "name")
        guard !slug.isEmpty && !name.isEmpty else { return nil }

        let posterRaw = Self.str(obj, "poster_url")
        let thumbRaw = Self.str(obj, "thumb_url")
        let tmdbVote = Self.double((obj["tmdb"] as? [String: Any])?["vote_average"])

        let catArray = obj["category"] as? [[String: Any]] ?? []
        let categories = catArray.map { Self.str($0, "name") }.filter { !$0.isEmpty }
        let categorySlugs = catArray.map { o in
            let s = Self.str(o, "slug")
            return s.isEmpty ? Formatters.slugifyVietnamese(Self.str(o, "name")) : s
        }.filter { !$0.isEmpty }

        let countryArray = obj["country"] as? [[String: Any]] ?? []
        let countries = countryArray.map { Self.str($0, "name") }.filter { !$0.isEmpty }
        let countrySlugs = countryArray.map { o in
            let s = Self.str(o, "slug")
            return s.isEmpty ? Formatters.slugifyVietnamese(Self.str(o, "name")) : s
        }.filter { !$0.isEmpty }

        let isCinema = (obj["chieurap"] as? Bool) ?? false
        let quality = Self.str(obj, "quality")
        let lang = Self.str(obj, "lang")
        let type = Self.str(obj, "type")

        return MovieItem(
            slug: slug,
            name: Formatters.cleanHtmlText(name),
            originName: Formatters.cleanHtmlText(Self.str(obj, "origin_name")),
            posterUrl: normalizeImageUrl(posterRaw, cdnBase: cdnBase),
            thumbUrl: normalizeImageUrl(thumbRaw, cdnBase: cdnBase),
            year: Self.int(obj, "year"),
            quality: quality.isEmpty ? "HD" : quality,
            lang: lang.isEmpty ? "Vietsub" : lang,
            episodeCurrent: Self.str(obj, "episode_current"),
            time: Self.str(obj, "time"),
            type: type.isEmpty ? "series" : type,
            rating: tmdbVote,
            categories: categories,
            countries: countries,
            categorySlugs: categorySlugs,
            countrySlugs: countrySlugs,
            isCinema: isCinema
        )
    }

    private func parseMovieDetail(_ root: [String: Any], defaultCdn: String) -> MovieDetail? {
        guard let movieObj = root["movie"] as? [String: Any] else { return nil }
        let slug = Self.str(movieObj, "slug")
        let name = Self.str(movieObj, "name")
        guard !slug.isEmpty && !name.isEmpty else { return nil }

        let tmdbVote = Self.double((movieObj["tmdb"] as? [String: Any])?["vote_average"])
        let actors = (movieObj["actor"] as? [Any] ?? [])
            .compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "Đang cập nhật" }
        let directors = (movieObj["director"] as? [Any] ?? [])
            .compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "Đang cập nhật" }

        let catArray = movieObj["category"] as? [[String: Any]] ?? []
        let categories = catArray.map { Self.str($0, "name") }.filter { !$0.isEmpty }
        let categorySlugs = catArray.map { o in
            let s = Self.str(o, "slug")
            return s.isEmpty ? Formatters.slugifyVietnamese(Self.str(o, "name")) : s
        }.filter { !$0.isEmpty }

        let countryArray = movieObj["country"] as? [[String: Any]] ?? []
        let countries = countryArray.map { Self.str($0, "name") }.filter { !$0.isEmpty }
        let countrySlugs = countryArray.map { o in
            let s = Self.str(o, "slug")
            return s.isEmpty ? Formatters.slugifyVietnamese(Self.str(o, "name")) : s
        }.filter { !$0.isEmpty }

        let isCinema = (movieObj["chieurap"] as? Bool) ?? false

        let rawServers = root["episodes"] as? [[String: Any]] ?? []
        let servers: [EpisodeServer] = rawServers.compactMap { serverObj in
            let rawName = Self.str(serverObj, "server_name")
            let serverName = rawName.isEmpty ? "Server #1" : rawName
            let dataArr = serverObj["server_data"] as? [[String: Any]] ?? []
            let eps: [EpisodeItem] = dataArr.compactMap { epObj in
                let epName = Self.str(epObj, "name")
                let epSlug = Self.str(epObj, "slug")
                let m3u8 = Self.str(epObj, "link_m3u8")
                let embed = Self.str(epObj, "link_embed")
                guard !epName.isEmpty || !m3u8.isEmpty || !embed.isEmpty else { return nil }
                return EpisodeItem(
                    name: epName.isEmpty ? "Full" : epName,
                    slug: epSlug.isEmpty ? epName : epSlug,
                    linkM3u8: m3u8,
                    linkEmbed: embed
                )
            }
            return eps.isEmpty ? nil : EpisodeServer(serverName: serverName, episodes: eps)
        }

        let quality = Self.str(movieObj, "quality")
        let lang = Self.str(movieObj, "lang")
        let type = Self.str(movieObj, "type")

        return MovieDetail(
            slug: slug,
            name: Formatters.cleanHtmlText(name),
            originName: Formatters.cleanHtmlText(Self.str(movieObj, "origin_name")),
            content: Formatters.cleanHtmlText(Self.str(movieObj, "content")),
            posterUrl: normalizeImageUrl(Self.str(movieObj, "poster_url"), cdnBase: defaultCdn),
            thumbUrl: normalizeImageUrl(Self.str(movieObj, "thumb_url"), cdnBase: defaultCdn),
            year: Self.int(movieObj, "year"),
            quality: quality.isEmpty ? "HD" : quality,
            lang: lang.isEmpty ? "Vietsub" : lang,
            episodeCurrent: Self.str(movieObj, "episode_current"),
            episodeTotal: Self.str(movieObj, "episode_total"),
            time: Self.str(movieObj, "time"),
            type: type.isEmpty ? "series" : type,
            status: Self.str(movieObj, "status"),
            rating: tmdbVote,
            actors: actors,
            directors: directors,
            categories: categories,
            countries: countries,
            categorySlugs: categorySlugs,
            countrySlugs: countrySlugs,
            isCinema: isCinema,
            servers: servers,
            sourceOrigin: .motchillMirrorApi
        )
    }

    private func normalizeImageUrl(_ raw: String, cdnBase: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return EndpointVault.sanitizeHttpsUrl(trimmed) ?? ""
        }
        let cleanCdn = cdnBase.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleanPath = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return "\(cleanCdn)/\(cleanPath)"
    }

    private static func urlEncode(_ raw: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }

    private static func str(_ dict: [String: Any], _ key: String) -> String {
        guard let val = dict[key], !(val is NSNull) else { return "" }
        let s = String(describing: val).trimmingCharacters(in: .whitespacesAndNewlines)
        return s == "null" ? "" : s
    }

    private static func int(_ dict: [String: Any], _ key: String) -> Int {
        guard let val = dict[key] else { return 0 }
        if let n = val as? Int { return n }
        if let n = val as? NSNumber { return n.intValue }
        if let s = val as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 }
        return 0
    }

    private static func double(_ val: Any?) -> Double {
        guard let val = val else { return 0.0 }
        if let d = val as? Double { return d }
        if let n = val as? NSNumber { return n.doubleValue }
        if let s = val as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0.0 }
        return 0.0
    }
}
