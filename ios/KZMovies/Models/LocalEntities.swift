import Foundation

struct WatchHistoryEntry: Identifiable, Codable, Equatable {
    var id: String { movieSlug }
    let movieSlug: String
    var movieName: String
    var originName: String
    var posterUrl: String
    var thumbUrl: String
    var episodeSlug: String
    var episodeName: String
    var serverIndex: Int
    var positionMs: Int64
    var durationMs: Int64
    var updatedAt: Int64

    var progressFraction: Double {
        guard durationMs > 0 else { return 0 }
        return min(max(Double(positionMs) / Double(durationMs), 0), 1)
    }

    var bestPosterUrl: String {
        posterUrl.isEmpty ? thumbUrl : posterUrl
    }

    var bestBackdropUrl: String {
        thumbUrl.isEmpty ? posterUrl : thumbUrl
    }
}

struct FavoriteMovieEntry: Identifiable, Codable, Equatable {
    var id: String { movieSlug }
    let movieSlug: String
    var movieName: String
    var originName: String
    var posterUrl: String
    var thumbUrl: String
    var quality: String
    var lang: String
    var episodeCurrent: String
    var year: Int
    var addedAt: Int64

    var bestPosterUrl: String {
        posterUrl.isEmpty ? thumbUrl : posterUrl
    }

    func toMovieItem() -> MovieItem {
        MovieItem(
            slug: movieSlug,
            name: movieName,
            originName: originName,
            posterUrl: posterUrl,
            thumbUrl: thumbUrl,
            year: year,
            quality: quality.isEmpty ? "HD" : quality,
            lang: lang.isEmpty ? "Vietsub" : lang,
            episodeCurrent: episodeCurrent
        )
    }
}

struct PlayerSettings: Codable, Equatable {
    var motchillDomain: String = EndpointVault.primaryApiBase
    var preferDirectSource: Bool = true
    var autoPlayNext: Bool = true
    var skipIntroSeconds: Int = 85
    var defaultPlaybackSpeed: Float = 1.0
    var accentPresetId: String = KzAccentCatalog.defaultPresetId
    var customAccentHex: UInt32 = KzAccentCatalog.defaultCustomHex

    static func normalizeDomain(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.isEmpty { return EndpointVault.primaryApiBase }
        return EndpointVault.sanitizeHttpsUrl(trimmed)?
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            ?? EndpointVault.primaryApiBase
    }
}

struct StoredSyncMetadata: Codable, Equatable {
    var customSupabaseUrl: String = ""
    var autoSyncEnabled: Bool = true
    var lastSyncAtMs: Int64 = 0
    var pendingHistoryDeletes: [String: Int64] = [:]
    var pendingFavoriteDeletes: [String: Int64] = [:]
    var pendingClearHistoryAt: Int64 = 0
    var sessionUserId: String = ""
    var sessionEmail: String = ""
    var sessionExpiresAtSec: Int64 = 0
}
