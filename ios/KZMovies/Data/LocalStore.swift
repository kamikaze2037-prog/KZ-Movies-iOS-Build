import Foundation

/// Atomic JSON persistence in Application Support + UserDefaults for settings.
/// Keeps storage zero-dependency, fast, and crash-safe on iOS 15 (no SwiftData).
/// Sensitive tokens are ALWAYS stored in `KeychainStore`, never here.
final class LocalStore {
    private let queue = DispatchQueue(label: "com.kamikaze.kzmovies.localstore")
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private let historyURL: URL
    private let favoritesURL: URL
    private let syncMetaURL: URL
    private let settingsKey = "kz_movies_player_settings_v1"

    private let keychainAccessToken = "supabase_access_token"
    private let keychainRefreshToken = "supabase_refresh_token"
    private let keychainCustomAnonKey = "supabase_custom_anon_key"

    init() {
        let fm = FileManager.default
        let baseDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let appDir = baseDir.appendingPathComponent("KZMovies", isDirectory: true)
        if !fm.fileExists(atPath: appDir.path) {
            try? fm.createDirectory(at: appDir, withIntermediateDirectories: true)
        }
        self.historyURL = appDir.appendingPathComponent("watch_history.json")
        self.favoritesURL = appDir.appendingPathComponent("favorite_movies.json")
        self.syncMetaURL = appDir.appendingPathComponent("sync_metadata.json")
    }

    // MARK: - Watch History

    func loadWatchHistory() -> [WatchHistoryEntry] {
        queue.sync {
            let list: [WatchHistoryEntry] = readJSON(from: historyURL) ?? []
            return list.sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    func saveWatchHistory(_ items: [WatchHistoryEntry]) {
        queue.sync {
            let sorted = items.sorted { $0.updatedAt > $1.updatedAt }
            writeJSON(sorted, to: historyURL)
        }
    }

    func upsertWatchHistory(_ entry: WatchHistoryEntry) -> [WatchHistoryEntry] {
        queue.sync {
            var list: [WatchHistoryEntry] = readJSON(from: historyURL) ?? []
            list.removeAll { $0.movieSlug == entry.movieSlug }
            list.append(entry)
            list.sort { $0.updatedAt > $1.updatedAt }
            writeJSON(list, to: historyURL)
            return list
        }
    }

    func upsertWatchHistoryAll(_ entries: [WatchHistoryEntry]) -> [WatchHistoryEntry] {
        guard !entries.isEmpty else { return loadWatchHistory() }
        return queue.sync {
            var map: [String: WatchHistoryEntry] = [:]
            for item in (readJSON(from: historyURL) as [WatchHistoryEntry]? ?? []) {
                map[item.movieSlug] = item
            }
            for item in entries {
                map[item.movieSlug] = item
            }
            let sorted = Array(map.values).sorted { $0.updatedAt > $1.updatedAt }
            writeJSON(sorted, to: historyURL)
            return sorted
        }
    }

    func deleteWatchHistory(slug: String) -> [WatchHistoryEntry] {
        queue.sync {
            var list: [WatchHistoryEntry] = readJSON(from: historyURL) ?? []
            list.removeAll { $0.movieSlug == slug }
            list.sort { $0.updatedAt > $1.updatedAt }
            writeJSON(list, to: historyURL)
            return list
        }
    }

    func clearWatchHistory() -> [WatchHistoryEntry] {
        queue.sync {
            writeJSON([WatchHistoryEntry](), to: historyURL)
            return []
        }
    }

    // MARK: - Favorites

    func loadFavorites() -> [FavoriteMovieEntry] {
        queue.sync {
            let list: [FavoriteMovieEntry] = readJSON(from: favoritesURL) ?? []
            return list.sorted { $0.addedAt > $1.addedAt }
        }
    }

    func upsertFavorite(_ entry: FavoriteMovieEntry) -> [FavoriteMovieEntry] {
        queue.sync {
            var list: [FavoriteMovieEntry] = readJSON(from: favoritesURL) ?? []
            list.removeAll { $0.movieSlug == entry.movieSlug }
            list.append(entry)
            list.sort { $0.addedAt > $1.addedAt }
            writeJSON(list, to: favoritesURL)
            return list
        }
    }

    func upsertFavoritesAll(_ entries: [FavoriteMovieEntry]) -> [FavoriteMovieEntry] {
        guard !entries.isEmpty else { return loadFavorites() }
        return queue.sync {
            var map: [String: FavoriteMovieEntry] = [:]
            for item in (readJSON(from: favoritesURL) as [FavoriteMovieEntry]? ?? []) {
                map[item.movieSlug] = item
            }
            for item in entries {
                map[item.movieSlug] = item
            }
            let sorted = Array(map.values).sorted { $0.addedAt > $1.addedAt }
            writeJSON(sorted, to: favoritesURL)
            return sorted
        }
    }

    func deleteFavorite(slug: String) -> [FavoriteMovieEntry] {
        queue.sync {
            var list: [FavoriteMovieEntry] = readJSON(from: favoritesURL) ?? []
            list.removeAll { $0.movieSlug == slug }
            list.sort { $0.addedAt > $1.addedAt }
            writeJSON(list, to: favoritesURL)
            return list
        }
    }

    // MARK: - Player Settings

    func loadSettings() -> PlayerSettings {
        guard let data = UserDefaults.standard.data(forKey: settingsKey),
              let decoded = try? decoder.decode(PlayerSettings.self, from: data) else {
            return PlayerSettings()
        }
        return decoded
    }

    func saveSettings(_ settings: PlayerSettings) {
        if let data = try? encoder.encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
    }

    // MARK: - Supabase Built-in Config (from xcconfig -> Info.plist)

    var builtInSupabaseConfig: SupabaseConfig {
        let rawUrl = (Bundle.main.object(forInfoDictionaryKey: "SUPABASE_URL") as? String) ?? ""
        let rawKey = (Bundle.main.object(forInfoDictionaryKey: "SUPABASE_ANON_KEY") as? String) ?? ""
        let cleanUrl = Self.normalizeSupabaseUrl(rawUrl)
        let cleanKey = Self.cleanInfoValue(rawKey)
        return SupabaseConfig(url: cleanUrl, anonKey: cleanKey, isCustomOverride: false)
    }

    var hasBuiltInSupabaseConfig: Bool {
        builtInSupabaseConfig.isConfigured
    }

    // MARK: - Sync Metadata + Keychain Tokens

    func loadSyncMetadata() -> StoredSyncMetadata {
        queue.sync {
            readJSON(from: syncMetaURL) ?? StoredSyncMetadata()
        }
    }

    func saveSyncMetadata(_ meta: StoredSyncMetadata) {
        queue.sync {
            writeJSON(meta, to: syncMetaURL)
        }
    }

    func resolvedSupabaseConfig(meta: StoredSyncMetadata) -> SupabaseConfig {
        let customUrl = Self.normalizeSupabaseUrl(meta.customSupabaseUrl)
        let customKey = (KeychainStore.getString(forKey: keychainCustomAnonKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !customUrl.isEmpty && !customKey.isEmpty {
            return SupabaseConfig(url: customUrl, anonKey: customKey, isCustomOverride: true)
        }
        return builtInSupabaseConfig
    }

    func saveCustomSupabaseConfig(rawUrl: String, rawAnonKey: String) throws -> SupabaseConfig {
        let normalizedUrl = Self.normalizeSupabaseUrl(rawUrl)
        let cleanKey = rawAnonKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedUrl.isEmpty else {
            throw NSError(domain: "KZMovies", code: 400, userInfo: [NSLocalizedDescriptionKey: "Project URL Supabase không hợp lệ (cần HTTPS)."])
        }
        guard !cleanKey.isEmpty else {
            throw NSError(domain: "KZMovies", code: 400, userInfo: [NSLocalizedDescriptionKey: "Vui lòng nhập Supabase Anon / Publishable Key."])
        }
        KeychainStore.setString(cleanKey, forKey: keychainCustomAnonKey)
        var meta = loadSyncMetadata()
        meta.customSupabaseUrl = normalizedUrl
        saveSyncMetadata(meta)
        return SupabaseConfig(url: normalizedUrl, anonKey: cleanKey, isCustomOverride: true)
    }

    func clearCustomSupabaseConfig() {
        KeychainStore.delete(forKey: keychainCustomAnonKey)
        var meta = loadSyncMetadata()
        meta.customSupabaseUrl = ""
        saveSyncMetadata(meta)
    }

    func loadSession(meta: StoredSyncMetadata) -> AuthSession? {
        guard !meta.sessionUserId.isEmpty,
              let access = KeychainStore.getString(forKey: keychainAccessToken), !access.isEmpty,
              let refresh = KeychainStore.getString(forKey: keychainRefreshToken), !refresh.isEmpty else {
            return nil
        }
        return AuthSession(
            userId: meta.sessionUserId,
            email: meta.sessionEmail,
            accessToken: access,
            refreshToken: refresh,
            expiresAtEpochSec: meta.sessionExpiresAtSec
        )
    }

    func saveSession(_ session: AuthSession) {
        KeychainStore.setString(session.accessToken, forKey: keychainAccessToken)
        KeychainStore.setString(session.refreshToken, forKey: keychainRefreshToken)
        var meta = loadSyncMetadata()
        meta.sessionUserId = session.userId
        meta.sessionEmail = session.email
        meta.sessionExpiresAtSec = session.expiresAtEpochSec
        saveSyncMetadata(meta)
    }

    func clearSession() {
        KeychainStore.delete(forKey: keychainAccessToken)
        KeychainStore.delete(forKey: keychainRefreshToken)
        var meta = loadSyncMetadata()
        meta.sessionUserId = ""
        meta.sessionEmail = ""
        meta.sessionExpiresAtSec = 0
        meta.lastSyncAtMs = 0
        meta.pendingHistoryDeletes = [:]
        meta.pendingFavoriteDeletes = [:]
        meta.pendingClearHistoryAt = 0
        saveSyncMetadata(meta)
    }

    static func normalizeSupabaseUrl(_ raw: String) -> String {
        let cleaned = cleanInfoValue(raw).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleaned.isEmpty else { return "" }
        return EndpointVault.sanitizeHttpsUrl(cleaned)?
            .trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
    }

    private static func cleanInfoValue(_ raw: String) -> String {
        let trimmed = raw
            .replacingOccurrences(of: "$()", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("$(") && trimmed.hasSuffix(")") {
            return ""
        }
        return trimmed
    }

    // MARK: - Private JSON IO

    private func readJSON<T: Decodable>(from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    private func writeJSON<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: [.atomic])
    }
}
