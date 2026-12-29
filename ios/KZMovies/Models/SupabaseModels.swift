import Foundation

struct SupabaseAuthRequest: Codable {
    let email: String
    let password: String
}

struct SupabaseRefreshRequest: Codable {
    let refreshToken: String

    enum CodingKeys: String, CodingKey {
        case refreshToken = "refresh_token"
    }
}

struct SupabaseUserDto: Codable {
    let id: String?
    let email: String?
}

struct SupabaseAuthResponse: Codable {
    let accessToken: String?
    let refreshToken: String?
    let expiresIn: Int64?
    let expiresAt: Int64?
    let tokenType: String?
    let user: SupabaseUserDto?
    let id: String?
    let email: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case expiresAt = "expires_at"
        case tokenType = "token_type"
        case user
        case id
        case email
    }
}

struct SupabaseErrorDto: Codable {
    let error: String?
    let errorDescription: String?
    let msg: String?
    let message: String?
    let errorCode: String?
    let code: String?

    enum CodingKeys: String, CodingKey {
        case error
        case errorDescription = "error_description"
        case msg
        case message
        case errorCode = "error_code"
        case code
    }
}

/// Maps 1:1 with `public.watch_history` in `supabase/schema.sql`.
struct RemoteWatchHistoryDto: Codable, Equatable {
    let userId: String
    let movieSlug: String
    var movieName: String = ""
    var originName: String = ""
    var posterUrl: String = ""
    var thumbUrl: String = ""
    var episodeSlug: String = ""
    var episodeName: String = ""
    var serverIndex: Int = 0
    var positionMs: Int64 = 0
    var durationMs: Int64 = 0
    var updatedAt: Int64 = 0
    var isDeleted: Bool = false

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case movieSlug = "movie_slug"
        case movieName = "movie_name"
        case originName = "origin_name"
        case posterUrl = "poster_url"
        case thumbUrl = "thumb_url"
        case episodeSlug = "episode_slug"
        case episodeName = "episode_name"
        case serverIndex = "server_index"
        case positionMs = "position_ms"
        case durationMs = "duration_ms"
        case updatedAt = "updated_at"
        case isDeleted = "is_deleted"
    }

    init(
        userId: String,
        movieSlug: String,
        movieName: String = "",
        originName: String = "",
        posterUrl: String = "",
        thumbUrl: String = "",
        episodeSlug: String = "",
        episodeName: String = "",
        serverIndex: Int = 0,
        positionMs: Int64 = 0,
        durationMs: Int64 = 0,
        updatedAt: Int64 = 0,
        isDeleted: Bool = false
    ) {
        self.userId = userId
        self.movieSlug = movieSlug
        self.movieName = movieName
        self.originName = originName
        self.posterUrl = posterUrl
        self.thumbUrl = thumbUrl
        self.episodeSlug = episodeSlug
        self.episodeName = episodeName
        self.serverIndex = serverIndex
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.updatedAt = updatedAt
        self.isDeleted = isDeleted
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decode(String.self, forKey: .userId)
        movieSlug = try c.decode(String.self, forKey: .movieSlug)
        movieName = try c.decodeIfPresent(String.self, forKey: .movieName) ?? ""
        originName = try c.decodeIfPresent(String.self, forKey: .originName) ?? ""
        posterUrl = try c.decodeIfPresent(String.self, forKey: .posterUrl) ?? ""
        thumbUrl = try c.decodeIfPresent(String.self, forKey: .thumbUrl) ?? ""
        episodeSlug = try c.decodeIfPresent(String.self, forKey: .episodeSlug) ?? ""
        episodeName = try c.decodeIfPresent(String.self, forKey: .episodeName) ?? ""
        serverIndex = try c.decodeIfPresent(Int.self, forKey: .serverIndex) ?? 0
        positionMs = try c.decodeIfPresent(Int64.self, forKey: .positionMs) ?? 0
        durationMs = try c.decodeIfPresent(Int64.self, forKey: .durationMs) ?? 0
        updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0
        isDeleted = try c.decodeIfPresent(Bool.self, forKey: .isDeleted) ?? false
    }
}

/// Maps 1:1 with `public.favorite_movies` in `supabase/schema.sql`.
struct RemoteFavoriteMovieDto: Codable, Equatable {
    let userId: String
    let movieSlug: String
    var movieName: String = ""
    var originName: String = ""
    var posterUrl: String = ""
    var thumbUrl: String = ""
    var quality: String = ""
    var lang: String = ""
    var episodeCurrent: String = ""
    var year: Int = 0
    var addedAt: Int64 = 0
    var updatedAt: Int64 = 0
    var isDeleted: Bool = false

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case movieSlug = "movie_slug"
        case movieName = "movie_name"
        case originName = "origin_name"
        case posterUrl = "poster_url"
        case thumbUrl = "thumb_url"
        case quality
        case lang
        case episodeCurrent = "episode_current"
        case year
        case addedAt = "added_at"
        case updatedAt = "updated_at"
        case isDeleted = "is_deleted"
    }

    init(
        userId: String,
        movieSlug: String,
        movieName: String = "",
        originName: String = "",
        posterUrl: String = "",
        thumbUrl: String = "",
        quality: String = "",
        lang: String = "",
        episodeCurrent: String = "",
        year: Int = 0,
        addedAt: Int64 = 0,
        updatedAt: Int64 = 0,
        isDeleted: Bool = false
    ) {
        self.userId = userId
        self.movieSlug = movieSlug
        self.movieName = movieName
        self.originName = originName
        self.posterUrl = posterUrl
        self.thumbUrl = thumbUrl
        self.quality = quality
        self.lang = lang
        self.episodeCurrent = episodeCurrent
        self.year = year
        self.addedAt = addedAt
        self.updatedAt = updatedAt
        self.isDeleted = isDeleted
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decode(String.self, forKey: .userId)
        movieSlug = try c.decode(String.self, forKey: .movieSlug)
        movieName = try c.decodeIfPresent(String.self, forKey: .movieName) ?? ""
        originName = try c.decodeIfPresent(String.self, forKey: .originName) ?? ""
        posterUrl = try c.decodeIfPresent(String.self, forKey: .posterUrl) ?? ""
        thumbUrl = try c.decodeIfPresent(String.self, forKey: .thumbUrl) ?? ""
        quality = try c.decodeIfPresent(String.self, forKey: .quality) ?? ""
        lang = try c.decodeIfPresent(String.self, forKey: .lang) ?? ""
        episodeCurrent = try c.decodeIfPresent(String.self, forKey: .episodeCurrent) ?? ""
        year = try c.decodeIfPresent(Int.self, forKey: .year) ?? 0
        addedAt = try c.decodeIfPresent(Int64.self, forKey: .addedAt) ?? 0
        updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0
        isDeleted = try c.decodeIfPresent(Bool.self, forKey: .isDeleted) ?? false
    }
}

struct SupabasePatchDeletedBody: Codable {
    let isDeleted: Bool
    let updatedAt: Int64

    enum CodingKeys: String, CodingKey {
        case isDeleted = "is_deleted"
        case updatedAt = "updated_at"
    }
}

struct SupabaseConfig: Equatable {
    var url: String = ""
    var anonKey: String = ""
    var isCustomOverride: Bool = false

    var isConfigured: Bool {
        !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !anonKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct AuthSession: Equatable {
    let userId: String
    let email: String
    let accessToken: String
    let refreshToken: String
    let expiresAtEpochSec: Int64

    func isExpiredOrExpiringSoon(
        nowEpochSec: Int64 = Int64(Date().timeIntervalSince1970),
        skewSec: Int64 = 60
    ) -> Bool {
        expiresAtEpochSec <= nowEpochSec + skewSec
    }
}

enum SignUpOutcome {
    case authenticated(AuthSession)
    case emailConfirmationRequired(String)
}

enum SyncStatus: Equatable {
    case idle
    case syncing
    case success(syncedAtMs: Int64, summary: String)
    case error(String)
}

struct AccountSyncUiState: Equatable {
    var config: SupabaseConfig = SupabaseConfig()
    var hasBuiltInConfig: Bool = false
    var session: AuthSession?
    var autoSyncEnabled: Bool = true
    var lastSyncAtMs: Int64 = 0
    var syncStatus: SyncStatus = .idle
    var isAuthBusy: Bool = false
    var isTestingSupabase: Bool = false
    var authError: String?
    var authInfo: String?
    var supabaseTestMessage: String?
    var supabaseTestSuccess: Bool?

    var isSignedIn: Bool { session != nil }
}

struct SupabaseHttpError: LocalizedError {
    let statusCode: Int
    let message: String

    var errorDescription: String? { message }
}
