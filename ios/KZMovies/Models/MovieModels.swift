import Foundation

enum SourceOrigin: String, Codable, Equatable {
    case motchillDirect
    case motchillMirrorApi
}

struct MovieItem: Identifiable, Codable, Equatable, Hashable {
    var id: String { slug }
    let slug: String
    let name: String
    var originName: String = ""
    var posterUrl: String = ""
    var thumbUrl: String = ""
    var year: Int = 0
    var quality: String = "HD"
    var lang: String = "Vietsub"
    var episodeCurrent: String = ""
    var time: String = ""
    var type: String = "series"
    var rating: Double = 0.0
    var categories: [String] = []
    var countries: [String] = []
    var categorySlugs: [String] = []
    var countrySlugs: [String] = []
    var isCinema: Bool = false
    var viewCountLabel: String = ""
    var sourceUrl: String = ""

    var bestPosterUrl: String {
        posterUrl.isEmpty ? thumbUrl : posterUrl
    }

    var bestBackdropUrl: String {
        thumbUrl.isEmpty ? posterUrl : thumbUrl
    }
}

struct EpisodeItem: Identifiable, Codable, Equatable, Hashable {
    var id: String { "\(slug)|\(name)|\(linkM3u8)|\(watchPageUrl)" }
    let name: String
    let slug: String
    var linkM3u8: String = ""
    var linkEmbed: String = ""
    var watchPageUrl: String = ""
}

struct EpisodeServer: Identifiable, Codable, Equatable, Hashable {
    var id: String { serverName }
    let serverName: String
    let episodes: [EpisodeItem]
}

struct MovieDetail: Identifiable, Codable, Equatable {
    var id: String { slug }
    let slug: String
    let name: String
    var originName: String = ""
    var content: String = ""
    var posterUrl: String = ""
    var thumbUrl: String = ""
    var year: Int = 0
    var quality: String = "HD"
    var lang: String = "Vietsub"
    var episodeCurrent: String = ""
    var episodeTotal: String = ""
    var time: String = ""
    var type: String = "series"
    var status: String = ""
    var rating: Double = 0.0
    var actors: [String] = []
    var directors: [String] = []
    var categories: [String] = []
    var countries: [String] = []
    var categorySlugs: [String] = []
    var countrySlugs: [String] = []
    var isCinema: Bool = false
    var servers: [EpisodeServer] = []
    var sourceOrigin: SourceOrigin = .motchillDirect

    var bestPosterUrl: String {
        posterUrl.isEmpty ? thumbUrl : posterUrl
    }

    var bestBackdropUrl: String {
        thumbUrl.isEmpty ? posterUrl : thumbUrl
    }
}

struct HomeFeedData: Equatable {
    var featured: [MovieItem]
    var topRecommended: [MovieItem] = []
    var topToday: [MovieItem] = []
    var topWeek: [MovieItem] = []
    var topMovies: [MovieItem] = []
    var topSeries: [MovieItem] = []
    var latest: [MovieItem]
    var series: [MovieItem]
    var movies: [MovieItem]
    var cinemaMovies: [MovieItem]
    var anime: [MovieItem]
    var tvShows: [MovieItem] = []
    var topRated: [MovieItem] = []
    var thuyetMinh: [MovieItem] = []
    var longTieng: [MovieItem] = []
    var trendingSyncedFromWeb: Bool = false
    var trendingSourceLabel: String = ""
    var sourceOrigin: SourceOrigin
    var activeDomain: String
}

struct ResolvedStream: Equatable {
    var m3u8Url: String = ""
    var alternateM3u8Urls: [String] = []
    var embedUrl: String = ""
    var subtitleUrl: String = ""
    var extraHeaders: [String: String] = [:]
    var referer: String = EndpointVault.playerReferer
    var origin: String = EndpointVault.playerOrigin
    var useRefererHeader: Bool = false
    var geoBlocked: Bool = false
    var diagnosticMessage: String = ""
    var sourceOrigin: SourceOrigin = .motchillDirect
}

struct ConnectionDiagnostic: Equatable {
    let domain: String
    let directReachable: Bool
    let directLatencyMs: Int64
    let mirrorReachable: Bool
    let mirrorLatencyMs: Int64
    let statusMessage: String
}

struct FilterOption: Identifiable, Equatable, Hashable {
    var id: String { slug.isEmpty ? "__all__" : slug }
    let slug: String
    let label: String
}

enum MotchillCatalogFilters {
    static let categories: [FilterOption] = [
        FilterOption(slug: "phim-moi-cap-nhat", label: "Tất cả"),
        FilterOption(slug: "phim-bo", label: "Phim bộ"),
        FilterOption(slug: "phim-le", label: "Phim lẻ"),
        FilterOption(slug: "phim-chieu-rap", label: "Chiếu rạp"),
        FilterOption(slug: "hoat-hinh", label: "Hoạt hình"),
        FilterOption(slug: "tv-shows", label: "TV Shows"),
        FilterOption(slug: "top-rated", label: "Top IMDb / TMDB"),
        FilterOption(slug: "phim-vietsub", label: "Phim Vietsub"),
        FilterOption(slug: "phim-thuyet-minh", label: "Thuyết minh"),
        FilterOption(slug: "phim-long-tieng", label: "Lồng tiếng")
    ]

    static let genres: [FilterOption] = [
        FilterOption(slug: "", label: "Tất cả"),
        FilterOption(slug: "hanh-dong", label: "Hành Động"),
        FilterOption(slug: "tinh-cam", label: "Tình Cảm"),
        FilterOption(slug: "co-trang", label: "Cổ Trang"),
        FilterOption(slug: "hai-huoc", label: "Hài Hước"),
        FilterOption(slug: "kinh-di", label: "Kinh Dị"),
        FilterOption(slug: "vien-tuong", label: "Viễn Tưởng"),
        FilterOption(slug: "tam-ly", label: "Tâm Lý"),
        FilterOption(slug: "hinh-su", label: "Hình Sự"),
        FilterOption(slug: "phieu-luu", label: "Phiêu Lưu"),
        FilterOption(slug: "vo-thuat", label: "Võ Thuật"),
        FilterOption(slug: "bi-an", label: "Bí Ẩn"),
        FilterOption(slug: "chien-tranh", label: "Chiến Tranh"),
        FilterOption(slug: "gia-dinh", label: "Gia Đình"),
        FilterOption(slug: "khoa-hoc", label: "Khoa Học"),
        FilterOption(slug: "chinh-kich", label: "Chính Kịch")
    ]

    static let countries: [FilterOption] = [
        FilterOption(slug: "", label: "Tất cả"),
        FilterOption(slug: "trung-quoc", label: "Trung Quốc"),
        FilterOption(slug: "han-quoc", label: "Hàn Quốc"),
        FilterOption(slug: "nhat-ban", label: "Nhật Bản"),
        FilterOption(slug: "au-my", label: "Âu Mỹ"),
        FilterOption(slug: "thai-lan", label: "Thái Lan"),
        FilterOption(slug: "viet-nam", label: "Việt Nam"),
        FilterOption(slug: "dai-loan", label: "Đài Loan"),
        FilterOption(slug: "hong-kong", label: "Hồng Kông"),
        FilterOption(slug: "an-do", label: "Ấn Độ"),
        FilterOption(slug: "anh", label: "Anh")
    ]

    static let years: [FilterOption] = [
        FilterOption(slug: "", label: "Tất cả"),
        FilterOption(slug: "2026", label: "2026"),
        FilterOption(slug: "2025", label: "2025"),
        FilterOption(slug: "2024", label: "2024"),
        FilterOption(slug: "2023", label: "2023"),
        FilterOption(slug: "2022", label: "2022"),
        FilterOption(slug: "2021", label: "2021"),
        FilterOption(slug: "2020", label: "2020"),
        FilterOption(slug: "2019", label: "2019")
    ]

    static let trendingKeywords: [String] = [
        "Cổ trang",
        "Hành động",
        "Hàn Quốc",
        "Hoạt hình",
        "Kinh dị",
        "One Piece",
        "Marvel",
        "Tiên hiệp"
    ]
}
