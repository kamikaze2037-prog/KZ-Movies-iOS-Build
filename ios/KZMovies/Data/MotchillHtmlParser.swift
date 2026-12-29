import Foundation

struct WebTrendingBundle {
    let sourceHost: String
    var recommended: [MovieItem] = []
    var today: [MovieItem] = []
    var week: [MovieItem] = []
    var movies: [MovieItem] = []
    var series: [MovieItem] = []

    var hasAny: Bool {
        !recommended.isEmpty || !today.isEmpty || !week.isEmpty || !movies.isEmpty || !series.isEmpty
    }
}

/// Lightweight, zero-dependency HTML & stream parser for motphim.click / motchill mirrors.
/// Swift equivalent of Android's `MotchillHtmlParser.kt` (no third-party DOM dependency for lean iOS builds).
final class MotchillHtmlParser {
    private let fastSession: URLSession
    private let session: URLSession

    private static let m3u8Pattern = #"https?://[^"'\\\s<>]+\.m3u8(?:\?[^"'\\\s<>]*)?"#
    private static let iframePattern = #"(?:link_embed|embed_url|player_url|iframe)["']?\s*[:=]\s*["'](https?://[^"'\\\s<>]+)["']"#
    private static let trendingApiPattern = #"["']((?:https?://[^"'\s]+)?/api/[^"'\s]*(?:trend|top|hot|home|rank|recommend)[^"'\s]*)["']"#
    private static let nextDataPattern = #"<script[^>]*id=["']__NEXT_DATA__["'][^>]*>([\s\S]*?)</script>"#
    private static let anchorCardPattern = #"<a[^>]*href=["']([^"']*(?:/phim/|/movie/)[^"']*)["'][^>]*>([\s\S]*?)</a>"#

    init() {
        let fastCfg = URLSessionConfiguration.default
        fastCfg.timeoutIntervalForRequest = 4
        fastCfg.timeoutIntervalForResource = 5
        fastCfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.fastSession = URLSession(configuration: fastCfg)

        let normalCfg = URLSessionConfiguration.default
        normalCfg.timeoutIntervalForRequest = 8
        normalCfg.timeoutIntervalForResource = 12
        normalCfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: normalCfg)
    }

    func fetchWebTrending(baseUrl: String) async -> WebTrendingBundle? {
        let cleanBase = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanBase.isEmpty else { return nil }
        let hostLabel = URL(string: cleanBase)?.host ?? cleanBase
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")

        guard let html = await fetchHtml(url: cleanBase, referer: cleanBase, fast: true),
              !isBotChallenge(html) else {
            return nil
        }

        var recommended: [MovieItem] = []
        var today: [MovieItem] = []
        var week: [MovieItem] = []
        var movies: [MovieItem] = []
        var series: [MovieItem] = []

        // Strategy 1: __NEXT_DATA__ or Next.js RSC embedded JSON
        if let bundle = extractTrendingFromScripts(html: html, baseUrl: cleanBase, hostLabel: hostLabel) {
            if !bundle.recommended.isEmpty { recommended = bundle.recommended }
            if !bundle.today.isEmpty { today = bundle.today }
            if !bundle.week.isEmpty { week = bundle.week }
            if !bundle.movies.isEmpty { movies = bundle.movies }
            if !bundle.series.isEmpty { series = bundle.series }
        }

        // Strategy 2: Discovered trending JSON API endpoints inside inline scripts
        if recommended.isEmpty || today.isEmpty {
            let discovered = Array(Set(regexMatches(in: html, pattern: Self.trendingApiPattern, group: 1))).prefix(3)
            for rawApi in discovered {
                let apiUrl: String
                if rawApi.hasPrefix("http://") || rawApi.hasPrefix("https://") {
                    apiUrl = rawApi
                } else if rawApi.hasPrefix("/") {
                    apiUrl = cleanBase + rawApi
                } else {
                    apiUrl = cleanBase + "/" + rawApi
                }
                guard let body = await fetchText(url: apiUrl, referer: cleanBase, fast: true, xhr: true),
                      let data = body.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) else { continue }
                if let bundle = extractTrendingFromJson(obj, baseUrl: cleanBase, hostLabel: hostLabel) {
                    if recommended.isEmpty { recommended = bundle.recommended }
                    if today.isEmpty { today = bundle.today }
                    if week.isEmpty { week = bundle.week }
                    if movies.isEmpty { movies = bundle.movies }
                    if series.isEmpty { series = bundle.series }
                }
            }
        }

        // Strategy 3: Lightweight anchor-card fallback for rendered SSR lists
        if recommended.isEmpty {
            let cards = parseAnchorMovieCards(html: html, baseUrl: cleanBase)
            if cards.count >= 4 {
                recommended = Array(cards.prefix(10))
            }
        }

        let result = WebTrendingBundle(
            sourceHost: hostLabel,
            recommended: Array(recommended.prefix(10)),
            today: Array(today.prefix(10)),
            week: Array(week.prefix(10)),
            movies: Array(movies.prefix(10)),
            series: Array(series.prefix(10))
        )
        return result.hasAny ? result : nil
    }

    func fetchMovieDetail(baseUrl: String, slug: String) async -> MovieDetail? {
        let cleanBase = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let candidates = [
            "\(cleanBase)/phim/\(slug)",
            "\(cleanBase)/info/\(slug)",
            "\(cleanBase)/\(slug)"
        ]

        var matchedHtml: String?
        for url in candidates {
            guard let html = await fetchHtml(url: url, referer: cleanBase, fast: false),
                  !isBotChallenge(html),
                  let title = firstRegexMatch(in: html, pattern: #"<h1[^>]*>([\s\S]*?)</h1>"#, group: 1),
                  !Formatters.cleanHtmlText(title).isEmpty else {
                continue
            }
            matchedHtml = html
            break
        }
        guard let html = matchedHtml else { return nil }

        guard let rawTitle = firstRegexMatch(in: html, pattern: #"<h1[^>]*>([\s\S]*?)</h1>"#, group: 1) else {
            return nil
        }
        let title = Formatters.cleanHtmlText(rawTitle)
        let origin = firstRegexMatch(in: html, pattern: #"<h2[^>]*>([\s\S]*?)</h2>"#, group: 1)
            .map(Formatters.cleanHtmlText) ?? ""
        let ogImage = firstRegexMatch(in: html, pattern: #"<meta[^>]*property=["']og:image["'][^>]*content=["']([^"']+)["']"#, group: 1) ?? ""
        let description = firstRegexMatch(in: html, pattern: #"<meta[^>]*name=["']description["'][^>]*content=["']([^"']+)["']"#, group: 1)
            .map(Formatters.cleanHtmlText) ?? ""

        let epMatches = allMatches(in: html, pattern: #"<a[^>]*href=["']([^"']*(?:/xem-phim/|tap-)[^"']*)["'][^>]*>([\s\S]*?)</a>"#)
        var seenUrls = Set<String>()
        let episodes: [EpisodeItem] = epMatches.compactMap { groups in
            guard groups.count >= 3 else { return nil }
            let rawHref = groups[1]
            let label = Formatters.cleanHtmlText(groups[2])
            guard !rawHref.isEmpty && !label.isEmpty else { return nil }
            let absUrl: String
            if rawHref.hasPrefix("http") {
                absUrl = rawHref
            } else {
                absUrl = "\(cleanBase)/\(rawHref.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
            }
            guard seenUrls.insert(absUrl).inserted else { return nil }
            let epSlug = absUrl
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                .components(separatedBy: "/").last?
                .components(separatedBy: "?").first ?? Formatters.slugifyVietnamese(label)
            return EpisodeItem(name: label, slug: epSlug, watchPageUrl: absUrl)
        }

        let servers = episodes.isEmpty ? [] : [EpisodeServer(serverName: "MotChill #1 (Vietsub)", episodes: episodes)]
        let normImage = normalizeAssetUrl(ogImage, baseUrl: cleanBase)

        return MovieDetail(
            slug: slug,
            name: title,
            originName: origin,
            content: description,
            posterUrl: normImage,
            thumbUrl: normImage,
            quality: "HD",
            lang: "Vietsub",
            episodeCurrent: episodes.last?.name ?? "",
            episodeTotal: episodes.count > 1 ? "\(episodes.count) Tập" : "Full",
            servers: servers,
            sourceOrigin: .motchillDirect
        )
    }

    func extractStreamFromWatchPage(watchUrl: String, refererBase: String) async -> ResolvedStream? {
        guard let html = await fetchHtml(url: watchUrl, referer: refererBase, fast: false),
              !isBotChallenge(html) else {
            return nil
        }

        let normalized = html.replacingOccurrences(of: "\\/", with: "/")
        if let m3u8 = firstRegexMatch(in: normalized, pattern: Self.m3u8Pattern, group: 0) {
            return ResolvedStream(
                m3u8Url: m3u8,
                referer: "\(refererBase.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/",
                sourceOrigin: .motchillDirect
            )
        }

        let iframeSrc = firstRegexMatch(in: normalized, pattern: #"<iframe[^>]*src=["'](https?://[^"']+)["']"#, group: 1)
            ?? firstRegexMatch(in: normalized, pattern: Self.iframePattern, group: 1)

        if let iframeSrc = iframeSrc, !iframeSrc.isEmpty {
            let iframeHtml = await fetchHtml(url: iframeSrc, referer: watchUrl, fast: false)?
                .replacingOccurrences(of: "\\/", with: "/")
            let nestedM3u8 = iframeHtml.flatMap { firstRegexMatch(in: $0, pattern: Self.m3u8Pattern, group: 0) } ?? ""
            return ResolvedStream(
                m3u8Url: nestedM3u8,
                embedUrl: iframeSrc,
                referer: watchUrl,
                sourceOrigin: .motchillDirect
            )
        }

        return nil
    }

    // MARK: - Script & JSON Extraction

    private func extractTrendingFromScripts(html: String, baseUrl: String, hostLabel: String) -> WebTrendingBundle? {
        if let nextData = firstRegexMatch(in: html, pattern: Self.nextDataPattern, group: 1),
           let data = nextData.data(using: .utf8),
           let jsonObj = try? JSONSerialization.jsonObject(with: data),
           let bundle = extractTrendingFromJson(jsonObj, baseUrl: baseUrl, hostLabel: hostLabel),
           bundle.hasAny {
            return bundle
        }

        if html.contains("__next_f") {
            let unescaped = html
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\/", with: "/")
            let bundle = WebTrendingBundle(
                sourceHost: hostLabel,
                recommended: extractNamedJsonMovieArray(text: unescaped, keys: ["recommended", "featured", "deXuat", "trendingRecommended", "topRecommend"], baseUrl: baseUrl),
                today: extractNamedJsonMovieArray(text: unescaped, keys: ["today", "topDay", "trendingDay", "daily", "homNay"], baseUrl: baseUrl),
                week: extractNamedJsonMovieArray(text: unescaped, keys: ["week", "topWeek", "trendingWeek", "weekly", "tuan"], baseUrl: baseUrl),
                movies: extractNamedJsonMovieArray(text: unescaped, keys: ["single", "topSingle", "topMovies", "phimLe", "trendingSingle"], baseUrl: baseUrl),
                series: extractNamedJsonMovieArray(text: unescaped, keys: ["series", "topSeries", "phimBo", "trendingSeries"], baseUrl: baseUrl)
            )
            if bundle.hasAny { return bundle }
        }

        return nil
    }

    private func extractNamedJsonMovieArray(text: String, keys: [String], baseUrl: String) -> [MovieItem] {
        for key in keys {
            let escaped = NSRegularExpression.escapedPattern(for: key)
            let pattern = #"["']\#(escaped)["']\s*:\s*\["#
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range, in: text) else { continue }
            let bracketIdx = text.index(before: range.upperBound)
            guard let rawArray = sliceBalancedJsonArray(in: text, from: bracketIdx),
                  let data = rawArray.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data) else { continue }
            let items = extractMovieList(from: parsed, baseUrl: baseUrl)
            if items.count >= 3 { return items }
        }
        return []
    }

    private func sliceBalancedJsonArray(in text: String, from openIndex: String.Index) -> String? {
        guard openIndex < text.endIndex, text[openIndex] == "[" else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var idx = openIndex
        var count = 0
        let maxCount = 100_000

        while idx < text.endIndex && count < maxCount {
            let ch = text[idx]
            if escaped {
                escaped = false
            } else if ch == "\\" && inString {
                escaped = true
            } else if ch == "\"" {
                inString.toggle()
            } else if !inString {
                if ch == "[" {
                    depth += 1
                } else if ch == "]" {
                    depth -= 1
                    if depth == 0 {
                        return String(text[openIndex...idx])
                    }
                }
            }
            idx = text.index(after: idx)
            count += 1
        }
        return nil
    }

    private func extractTrendingFromJson(_ root: Any, baseUrl: String, hostLabel: String) -> WebTrendingBundle? {
        var recommended: [MovieItem] = []
        var today: [MovieItem] = []
        var week: [MovieItem] = []
        var movies: [MovieItem] = []
        var series: [MovieItem] = []

        func matchesHint(_ key: String, _ tokens: String...) -> Bool {
            tokens.contains { key.contains($0) }
        }

        func walk(_ node: Any, depth: Int) {
            if depth > 7 { return }
            if let dict = node as? [String: Any] {
                for (k, v) in dict {
                    let keyLower = k.lowercased()
                    if let arr = v as? [Any], arr.count >= 3 {
                        let parsed = extractMovieList(from: arr, baseUrl: baseUrl)
                        if parsed.count >= 3 {
                            if recommended.isEmpty && matchesHint(keyLower, "recommend", "dexuat", "de_xuat", "featured", "suggest", "trending") {
                                recommended = parsed
                            } else if today.isEmpty && matchesHint(keyLower, "today", "day", "daily", "homnay") {
                                today = parsed
                            } else if week.isEmpty && matchesHint(keyLower, "week", "weekly", "tuan") {
                                week = parsed
                            } else if movies.isEmpty && matchesHint(keyLower, "single", "phimle", "topmovie", "movies") {
                                movies = parsed
                            } else if series.isEmpty && matchesHint(keyLower, "series", "phimbo", "topseries") {
                                series = parsed
                            }
                        }
                    } else {
                        walk(v, depth: depth + 1)
                    }
                }
            } else if let arr = node as? [Any] {
                for item in arr.prefix(12) {
                    walk(item, depth: depth + 1)
                }
            }
        }

        walk(root, depth: 0)
        let bundle = WebTrendingBundle(
            sourceHost: hostLabel,
            recommended: recommended,
            today: today,
            week: week,
            movies: movies,
            series: series
        )
        return bundle.hasAny ? bundle : nil
    }

    private func extractMovieList(from el: Any, baseUrl: String) -> [MovieItem] {
        let arr: [[String: Any]]
        if let direct = el as? [[String: Any]] {
            arr = direct
        } else if let dict = el as? [String: Any] {
            if let a = dict["items"] as? [[String: Any]] { arr = a }
            else if let a = dict["data"] as? [[String: Any]] { arr = a }
            else if let d = dict["data"] as? [String: Any], let a = d["items"] as? [[String: Any]] { arr = a }
            else if let a = dict["movies"] as? [[String: Any]] { arr = a }
            else { return [] }
        } else {
            return []
        }

        var seen = Set<String>()
        var results: [MovieItem] = []

        for obj in arr {
            let slug = str(obj, "slug")
            let name = firstNonEmpty(str(obj, "name"), str(obj, "title"))
            guard !slug.isEmpty && !name.isEmpty && seen.insert(slug).inserted else { continue }

            let posterRaw = firstNonEmpty(str(obj, "poster_url"), str(obj, "posterUrl"), str(obj, "poster"), str(obj, "thumb_url"))
            let thumbRaw = firstNonEmpty(str(obj, "thumb_url"), str(obj, "thumbUrl"), posterRaw)

            let views = (obj["view"] as? Int) ?? (obj["views"] as? Int) ?? 0
            let viewLabel: String
            if views >= 1_000_000 {
                viewLabel = String(format: "%.1fM", Double(views) / 1_000_000.0)
            } else if views >= 1_000 {
                viewLabel = "\(views / 1000)K"
            } else if views > 0 {
                viewLabel = "\(views)"
            } else {
                viewLabel = firstNonEmpty(str(obj, "view_text"), str(obj, "views_formatted"))
            }

            let rating: Double
            if let tmdb = obj["tmdb"] as? [String: Any], let vote = tmdb["vote_average"] as? NSNumber {
                rating = vote.doubleValue
            } else if let r = obj["rating"] as? NSNumber {
                rating = r.doubleValue
            } else {
                rating = 0.0
            }

            results.append(MovieItem(
                slug: slug,
                name: Formatters.cleanHtmlText(name),
                originName: firstNonEmpty(str(obj, "origin_name"), str(obj, "originName")),
                posterUrl: normalizeAssetUrl(posterRaw, baseUrl: baseUrl),
                thumbUrl: normalizeAssetUrl(thumbRaw, baseUrl: baseUrl),
                year: (obj["year"] as? NSNumber)?.intValue ?? 0,
                quality: firstNonEmpty(str(obj, "quality"), "FHD"),
                lang: firstNonEmpty(str(obj, "lang"), "Vietsub"),
                episodeCurrent: firstNonEmpty(str(obj, "episode_current"), str(obj, "episodeCurrent")),
                type: firstNonEmpty(str(obj, "type"), "series"),
                rating: rating,
                viewCountLabel: viewLabel,
                sourceUrl: "\(baseUrl)/phim/\(slug)"
            ))
        }
        return results
    }

    private func parseAnchorMovieCards(html: String, baseUrl: String) -> [MovieItem] {
        let matches = allMatches(in: html, pattern: Self.anchorCardPattern)
        var seen = Set<String>()
        var results: [MovieItem] = []

        for groups in matches {
            guard groups.count >= 3 else { continue }
            let href = groups[1]
            let inner = groups[2]
            let slug = extractSlugFromHref(href)
            guard !slug.isEmpty && seen.insert(slug).inserted else { continue }

            let rawTitle = firstRegexMatch(in: inner, pattern: #"alt=["']([^"']+)["']"#, group: 1)
                ?? firstRegexMatch(in: inner, pattern: #"<h[234][^>]*>([\s\S]*?)</h[234]>"#, group: 1)
                ?? inner
            let cleanTitle = Formatters.cleanHtmlText(rawTitle)
            guard cleanTitle.count >= 2 else { continue }

            let imgSrc = firstRegexMatch(in: inner, pattern: #"(?:data-src|data-original|src)=["']([^"']+)["']"#, group: 1) ?? ""
            let poster = imgSrc.hasPrefix("data:image") ? "" : normalizeAssetUrl(imgSrc, baseUrl: baseUrl)

            results.append(MovieItem(
                slug: slug,
                name: cleanTitle,
                posterUrl: poster,
                thumbUrl: poster,
                quality: "HD",
                lang: "Vietsub",
                sourceUrl: href.hasPrefix("http") ? href : "\(baseUrl)/\(href.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
            ))
            if results.count >= 12 { break }
        }
        return results
    }

    private func extractSlugFromHref(_ href: String) -> String {
        let marker: String
        if href.contains("/phim/") { marker = "/phim/" }
        else if href.contains("/movie/") { marker = "/movie/" }
        else { return "" }
        guard let range = href.range(of: marker) else { return "" }
        let after = String(href[range.upperBound...])
        return after
            .components(separatedBy: "/").first?
            .components(separatedBy: "?").first?
            .components(separatedBy: "#").first?
            .replacingOccurrences(of: ".html", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private func normalizeAssetUrl(_ raw: String, baseUrl: String) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }
        if clean.hasPrefix("http://") || clean.hasPrefix("https://") {
            return EndpointVault.sanitizeHttpsUrl(clean) ?? clean
        }
        if clean.hasPrefix("//") { return "https:" + clean }
        if clean.hasPrefix("/") { return baseUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + clean }
        return "\(EndpointVault.primaryImageCdn)/\(clean.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
    }

    // MARK: - Networking

    private func fetchHtml(url: String, referer: String, fast: Bool) async -> String? {
        await fetchText(url: url, referer: referer, fast: fast, xhr: false)
    }

    private func fetchText(url: String, referer: String, fast: Bool, xhr: Bool) async -> String? {
        guard let safe = EndpointVault.sanitizeHttpsUrl(url),
              let parsed = URL(string: safe) else { return nil }
        var req = URLRequest(url: parsed)
        req.timeoutInterval = fast ? 4 : 8
        req.setValue(EndpointVault.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(
            xhr ? "application/json, text/html, */*;q=0.8" : "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            forHTTPHeaderField: "Accept"
        )
        req.setValue("vi-VN,vi;q=0.9,en-US;q=0.8,en;q=0.7", forHTTPHeaderField: "Accept-Language")
        req.setValue("\(referer.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/", forHTTPHeaderField: "Referer")
        if xhr {
            req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        }

        let targetSession = fast ? fastSession : session
        do {
            let (data, response) = try await targetSession.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    private func isBotChallenge(_ html: String) -> Bool {
        let sample = String(html.prefix(4000)).lowercased()
        return sample.contains("just a moment")
            || sample.contains("cf-browser-verification")
            || sample.contains("challenge-platform")
            || sample.contains("attention required! | cloudflare")
    }

    // MARK: - Regex Helpers

    private func firstRegexMatch(in text: String, pattern: String, group: Int) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              group < match.numberOfRanges,
              let range = Range(match.range(at: group), in: text) else { return nil }
        return String(text[range])
    }

    private func regexMatches(in text: String, pattern: String, group: Int) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            guard group < m.numberOfRanges, let range = Range(m.range(at: group), in: text) else { return nil }
            return String(text[range])
        }
    }

    private func allMatches(in text: String, pattern: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { m in
            (0..<m.numberOfRanges).map { i in
                guard let r = Range(m.range(at: i), in: text) else { return "" }
                return String(text[r])
            }
        }
    }

    private func str(_ dict: [String: Any], _ key: String) -> String {
        guard let val = dict[key], !(val is NSNull) else { return "" }
        let s = String(describing: val).trimmingCharacters(in: .whitespacesAndNewlines)
        return s == "null" ? "" : s
    }

    private func firstNonEmpty(_ values: String...) -> String {
        values.first { !$0.isEmpty } ?? ""
    }
}
