import Foundation

private struct HistoryMergePlan {
    let upsertsToLocal: [WatchHistoryEntry]
    let deletesFromLocal: [String]
    let upsertsToRemote: [RemoteWatchHistoryDto]
}

private struct FavoritesMergePlan {
    let upsertsToLocal: [FavoriteMovieEntry]
    let deletesFromLocal: [String]
    let upsertsToRemote: [RemoteFavoriteMovieDto]
}

/// Coordinates Supabase Auth, Keychain session storage, auto token refresh, offline tombstones,
/// and deterministic two-way Last-Write-Wins sync for watch history & favorites.
/// Matches Android's `CloudSyncManager.kt`.
@MainActor
final class CloudSyncManager: ObservableObject {
    @Published private(set) var uiState: AccountSyncUiState

    private let localStore: LocalStore
    private let supabaseClient: SupabaseClient
    private var onLocalDataChanged: ([WatchHistoryEntry], [FavoriteMovieEntry]) -> Void

    private var isSyncInFlight = false
    private var debouncedSyncTask: Task<Void, Never>?
    private var lastPlaybackPushAtMs: Int64 = 0
    private static let playbackThrottleMs: Int64 = 20_000

    init(
        localStore: LocalStore,
        supabaseClient: SupabaseClient,
        onLocalDataChanged: @escaping ([WatchHistoryEntry], [FavoriteMovieEntry]) -> Void = { _, _ in }
    ) {
        self.localStore = localStore
        self.supabaseClient = supabaseClient
        self.onLocalDataChanged = onLocalDataChanged

        let meta = localStore.loadSyncMetadata()
        let config = localStore.resolvedSupabaseConfig(meta: meta)
        let session = localStore.loadSession(meta: meta)

        self.uiState = AccountSyncUiState(
            config: config,
            hasBuiltInConfig: localStore.hasBuiltInSupabaseConfig,
            session: session,
            autoSyncEnabled: meta.autoSyncEnabled,
            lastSyncAtMs: meta.lastSyncAtMs
        )

        if config.isConfigured && session != nil && meta.autoSyncEnabled {
            Task { [weak self] in
                await self?.syncNow(silent: true)
            }
        }
    }

    func bindLocalDataObserver(_ observer: @escaping ([WatchHistoryEntry], [FavoriteMovieEntry]) -> Void) {
        self.onLocalDataChanged = observer
    }

    func clearMessages() {
        uiState.authError = nil
        uiState.authInfo = nil
        uiState.supabaseTestMessage = nil
        uiState.supabaseTestSuccess = nil
    }

    func saveCustomConfig(rawUrl: String, rawAnonKey: String) {
        uiState.supabaseTestMessage = nil
        uiState.supabaseTestSuccess = nil
        uiState.authError = nil
        do {
            let cfg = try localStore.saveCustomSupabaseConfig(rawUrl: rawUrl, rawAnonKey: rawAnonKey)
            if uiState.session != nil {
                localStore.clearSession()
                uiState.session = nil
                uiState.lastSyncAtMs = 0
            }
            uiState.config = cfg
            uiState.supabaseTestMessage = "Đã lưu cấu hình Supabase. Nhấn Kiểm tra để xác nhận."
            uiState.supabaseTestSuccess = true
        } catch {
            uiState.supabaseTestMessage = error.localizedDescription
            uiState.supabaseTestSuccess = false
        }
    }

    func resetSupabaseConfig() {
        localStore.clearCustomSupabaseConfig()
        localStore.clearSession()
        let meta = localStore.loadSyncMetadata()
        uiState.config = localStore.resolvedSupabaseConfig(meta: meta)
        uiState.session = nil
        uiState.lastSyncAtMs = 0
        uiState.authError = nil
        uiState.authInfo = nil
        uiState.supabaseTestSuccess = true
        uiState.supabaseTestMessage = localStore.hasBuiltInSupabaseConfig
            ? "Đã khôi phục cấu hình Supabase mặc định."
            : "Đã xóa cấu hình Supabase tùy chỉnh."
    }

    func testSupabaseConfig(rawUrlOverride: String? = nil, rawKeyOverride: String? = nil) async {
        uiState.isTestingSupabase = true
        uiState.supabaseTestMessage = nil
        uiState.supabaseTestSuccess = nil

        let target: SupabaseConfig
        if let u = rawUrlOverride, !u.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let k = rawKeyOverride, !k.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            target = SupabaseConfig(
                url: LocalStore.normalizeSupabaseUrl(u),
                anonKey: k.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        } else {
            target = uiState.config
        }

        guard target.isConfigured else {
            uiState.isTestingSupabase = false
            uiState.supabaseTestMessage = "Vui lòng nhập đầy đủ Project URL (HTTPS) và Anon Key."
            uiState.supabaseTestSuccess = false
            return
        }

        let res = await supabaseClient.testConnection(config: target)
        uiState.isTestingSupabase = false
        switch res {
        case .success(let msg):
            uiState.supabaseTestMessage = msg
            uiState.supabaseTestSuccess = true
        case .failure(let err):
            uiState.supabaseTestMessage = err.localizedDescription
            uiState.supabaseTestSuccess = false
        }
    }

    func signIn(email: String, password: String) async {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidEmail(cleanEmail) else {
            uiState.authError = "Địa chỉ email không hợp lệ."
            uiState.authInfo = nil
            return
        }
        guard password.count >= 6 else {
            uiState.authError = "Mật khẩu phải có ít nhất 6 ký tự."
            uiState.authInfo = nil
            return
        }
        guard uiState.config.isConfigured else {
            uiState.authError = "Chưa cấu hình máy chủ Supabase. Hãy nhập Project URL & Anon Key trong Cài đặt."
            uiState.authInfo = nil
            return
        }

        uiState.isAuthBusy = true
        uiState.authError = nil
        uiState.authInfo = nil

        let res = await supabaseClient.signIn(config: uiState.config, email: cleanEmail, password: password)
        uiState.isAuthBusy = false
        switch res {
        case .success(let session):
            localStore.saveSession(session)
            uiState.session = session
            uiState.authError = nil
            uiState.authInfo = "Đăng nhập thành công! Đang đồng bộ dữ liệu…"
            Task { [weak self] in
                await self?.syncNow(silent: false)
            }
        case .failure(let err):
            uiState.authError = err.localizedDescription
        }
    }

    func signUp(email: String, password: String) async {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidEmail(cleanEmail) else {
            uiState.authError = "Địa chỉ email không hợp lệ."
            uiState.authInfo = nil
            return
        }
        guard password.count >= 6 else {
            uiState.authError = "Mật khẩu phải có ít nhất 6 ký tự."
            uiState.authInfo = nil
            return
        }
        guard uiState.config.isConfigured else {
            uiState.authError = "Chưa cấu hình máy chủ Supabase. Hãy nhập Project URL & Anon Key trong Cài đặt."
            uiState.authInfo = nil
            return
        }

        uiState.isAuthBusy = true
        uiState.authError = nil
        uiState.authInfo = nil

        let res = await supabaseClient.signUp(config: uiState.config, email: cleanEmail, password: password)
        uiState.isAuthBusy = false
        switch res {
        case .success(let outcome):
            switch outcome {
            case .authenticated(let session):
                localStore.saveSession(session)
                uiState.session = session
                uiState.authError = nil
                uiState.authInfo = "Tạo tài khoản thành công! Đang đồng bộ dữ liệu…"
                Task { [weak self] in
                    await self?.syncNow(silent: false)
                }
            case .emailConfirmationRequired(let confirmEmail):
                uiState.authError = nil
                uiState.authInfo = "Đã gửi email xác nhận tới \(confirmEmail). Vui lòng mở hộp thư để kích hoạt rồi đăng nhập."
            }
        case .failure(let err):
            uiState.authError = err.localizedDescription
        }
    }

    func signOut() async {
        debouncedSyncTask?.cancel()
        if let session = uiState.session, uiState.config.isConfigured {
            await supabaseClient.signOut(config: uiState.config, accessToken: session.accessToken)
        }
        localStore.clearSession()
        uiState.session = nil
        uiState.lastSyncAtMs = 0
        uiState.syncStatus = .idle
        uiState.authError = nil
        uiState.authInfo = "Đã đăng xuất. Dữ liệu trên thiết bị vẫn được giữ nguyên."
    }

    func setAutoSyncEnabled(_ enabled: Bool) {
        var meta = localStore.loadSyncMetadata()
        meta.autoSyncEnabled = enabled
        localStore.saveSyncMetadata(meta)
        uiState.autoSyncEnabled = enabled
        if enabled && uiState.session != nil {
            Task { [weak self] in
                await self?.syncNow(silent: true)
            }
        }
    }

    // MARK: - Local Event Hooks (LWW + Tombstones)

    func onLocalHistoryUpserted(slug: String) {
        var meta = localStore.loadSyncMetadata()
        if meta.pendingHistoryDeletes.removeValue(forKey: slug) != nil {
            localStore.saveSyncMetadata(meta)
        }
        guard meta.autoSyncEnabled, uiState.session != nil, uiState.config.isConfigured else { return }
        let now = Self.nowMs()
        if now - lastPlaybackPushAtMs >= Self.playbackThrottleMs {
            lastPlaybackPushAtMs = now
            scheduleDebouncedSync(delayMs: 1500)
        }
    }

    func onLocalHistoryDeleted(slug: String) {
        guard uiState.session != nil else { return }
        var meta = localStore.loadSyncMetadata()
        meta.pendingHistoryDeletes[slug] = Self.nowMs()
        localStore.saveSyncMetadata(meta)
        if meta.autoSyncEnabled && uiState.config.isConfigured {
            scheduleDebouncedSync(delayMs: 600)
        }
    }

    func onLocalHistoryCleared() {
        guard uiState.session != nil else { return }
        var meta = localStore.loadSyncMetadata()
        meta.pendingClearHistoryAt = Self.nowMs()
        meta.pendingHistoryDeletes = [:]
        localStore.saveSyncMetadata(meta)
        if meta.autoSyncEnabled && uiState.config.isConfigured {
            scheduleDebouncedSync(delayMs: 300)
        }
    }

    func onLocalFavoriteUpserted(slug: String) {
        var meta = localStore.loadSyncMetadata()
        if meta.pendingFavoriteDeletes.removeValue(forKey: slug) != nil {
            localStore.saveSyncMetadata(meta)
        }
        if meta.autoSyncEnabled && uiState.session != nil && uiState.config.isConfigured {
            scheduleDebouncedSync(delayMs: 600)
        }
    }

    func onLocalFavoriteDeleted(slug: String) {
        guard uiState.session != nil else { return }
        var meta = localStore.loadSyncMetadata()
        meta.pendingFavoriteDeletes[slug] = Self.nowMs()
        localStore.saveSyncMetadata(meta)
        if meta.autoSyncEnabled && uiState.config.isConfigured {
            scheduleDebouncedSync(delayMs: 600)
        }
    }

    func flushPendingSync() {
        guard uiState.autoSyncEnabled, uiState.session != nil, uiState.config.isConfigured else { return }
        lastPlaybackPushAtMs = Self.nowMs()
        debouncedSyncTask?.cancel()
        Task { [weak self] in
            await self?.syncNow(silent: true)
        }
    }

    private func scheduleDebouncedSync(delayMs: UInt64) {
        debouncedSyncTask?.cancel()
        debouncedSyncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
            guard !Task.isCancelled else { return }
            await self?.syncNow(silent: true)
        }
    }

    // MARK: - Two-Way Sync

    func syncNow(silent: Bool = false) async {
        guard !isSyncInFlight else { return }
        let meta = localStore.loadSyncMetadata()
        let config = localStore.resolvedSupabaseConfig(meta: meta)
        guard config.isConfigured else {
            if !silent { uiState.syncStatus = .error("Chưa cấu hình máy chủ Supabase.") }
            return
        }
        guard let storedSession = localStore.loadSession(meta: meta) else {
            if !silent { uiState.syncStatus = .error("Hãy đăng nhập tài khoản để đồng bộ.") }
            return
        }

        isSyncInFlight = true
        defer { isSyncInFlight = false }

        uiState.syncStatus = .syncing

        do {
            var activeSession = try await ensureFreshSession(config: config, session: storedSession)
            let summary: String
            do {
                summary = try await performTwoWaySync(config: config, session: activeSession, snapshot: localStore.loadSyncMetadata())
            } catch let httpErr as SupabaseHttpError where httpErr.statusCode == 401 {
                activeSession = try await refreshOrSignOut(config: config, session: activeSession)
                summary = try await performTwoWaySync(config: config, session: activeSession, snapshot: localStore.loadSyncMetadata())
            }
            let nowMs = Self.nowMs()
            uiState.lastSyncAtMs = nowMs
            uiState.syncStatus = .success(syncedAtMs: nowMs, summary: summary)
        } catch {
            uiState.syncStatus = .error(error.localizedDescription)
        }
    }

    private func ensureFreshSession(config: SupabaseConfig, session: AuthSession) async throws -> AuthSession {
        if session.isExpiredOrExpiringSoon() {
            return try await refreshOrSignOut(config: config, session: session)
        }
        return session
    }

    private func refreshOrSignOut(config: SupabaseConfig, session: AuthSession) async throws -> AuthSession {
        let res = await supabaseClient.refreshSession(config: config, refreshToken: session.refreshToken, fallbackEmail: session.email)
        switch res {
        case .success(let refreshed):
            localStore.saveSession(refreshed)
            uiState.session = refreshed
            return refreshed
        case .failure(let err):
            if let httpErr = err as? SupabaseHttpError, (httpErr.statusCode == 400 || httpErr.statusCode == 401) {
                localStore.clearSession()
                uiState.session = nil
                uiState.authError = "Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại."
            }
            throw err
        }
    }

    private func performTwoWaySync(config: SupabaseConfig, session: AuthSession, snapshot: StoredSyncMetadata) async throws -> String {
        let clearAt = snapshot.pendingClearHistoryAt
        let historyTombstones = snapshot.pendingHistoryDeletes
        let favoriteTombstones = snapshot.pendingFavoriteDeletes

        if clearAt > 0 {
            try await supabaseClient.markAllHistoryDeleted(
                config: config,
                accessToken: session.accessToken,
                userId: session.userId,
                clearedAtMs: clearAt
            )
        }

        async let remoteHistoryTask = supabaseClient.fetchWatchHistory(config: config, accessToken: session.accessToken)
        async let remoteFavoritesTask = supabaseClient.fetchFavorites(config: config, accessToken: session.accessToken)
        let (remoteHistory, remoteFavorites) = try await (remoteHistoryTask, remoteFavoritesTask)

        let localHistory = localStore.loadWatchHistory()
        let localFavorites = localStore.loadFavorites()

        let historyPlan = Self.mergeWatchHistory(
            userId: session.userId,
            localEntries: localHistory,
            remoteEntries: remoteHistory,
            pendingDeletes: historyTombstones,
            pendingClearHistoryAt: clearAt
        )
        let favoritesPlan = Self.mergeFavorites(
            userId: session.userId,
            localItems: localFavorites,
            remoteItems: remoteFavorites,
            pendingDeletes: favoriteTombstones
        )

        // Push local changes / tombstones first
        if !historyPlan.upsertsToRemote.isEmpty {
            try await supabaseClient.upsertWatchHistory(config: config, accessToken: session.accessToken, rows: historyPlan.upsertsToRemote)
        }
        if !favoritesPlan.upsertsToRemote.isEmpty {
            try await supabaseClient.upsertFavorites(config: config, accessToken: session.accessToken, rows: favoritesPlan.upsertsToRemote)
        }

        // Apply remote changes locally
        var updatedHistory = localHistory
        if !historyPlan.deletesFromLocal.isEmpty {
            for slug in historyPlan.deletesFromLocal {
                updatedHistory = localStore.deleteWatchHistory(slug: slug)
            }
        }
        if !historyPlan.upsertsToLocal.isEmpty {
            updatedHistory = localStore.upsertWatchHistoryAll(historyPlan.upsertsToLocal)
        }

        var updatedFavorites = localFavorites
        if !favoritesPlan.deletesFromLocal.isEmpty {
            for slug in favoritesPlan.deletesFromLocal {
                updatedFavorites = localStore.deleteFavorite(slug: slug)
            }
        }
        if !favoritesPlan.upsertsToLocal.isEmpty {
            updatedFavorites = localStore.upsertFavoritesAll(favoritesPlan.upsertsToLocal)
        }

        onLocalDataChanged(updatedHistory, updatedFavorites)

        // Clear only synced tombstones that haven't been superseded locally
        let completedAt = Self.nowMs()
        var latestMeta = localStore.loadSyncMetadata()
        for (slug, ts) in historyTombstones where (latestMeta.pendingHistoryDeletes[slug] ?? 0) <= ts {
            latestMeta.pendingHistoryDeletes.removeValue(forKey: slug)
        }
        for (slug, ts) in favoriteTombstones where (latestMeta.pendingFavoriteDeletes[slug] ?? 0) <= ts {
            latestMeta.pendingFavoriteDeletes.removeValue(forKey: slug)
        }
        if clearAt > 0 && latestMeta.pendingClearHistoryAt <= clearAt {
            latestMeta.pendingClearHistoryAt = 0
        }
        latestMeta.lastSyncAtMs = completedAt
        localStore.saveSyncMetadata(latestMeta)

        let pulled = historyPlan.upsertsToLocal.count + favoritesPlan.upsertsToLocal.count
        let pushed = historyPlan.upsertsToRemote.count + favoritesPlan.upsertsToRemote.count
        if pulled == 0 && pushed == 0 {
            return "Dữ liệu đã mới nhất"
        }
        return "Đã đồng bộ (+\(pulled) tải về • +\(pushed) tải lên)"
    }

    // MARK: - Deterministic LWW + Tombstone Merge (identical to Android)

    private static func mergeWatchHistory(
        userId: String,
        localEntries: [WatchHistoryEntry],
        remoteEntries: [RemoteWatchHistoryDto],
        pendingDeletes: [String: Int64],
        pendingClearHistoryAt: Int64
    ) -> HistoryMergePlan {
        let localMap = Dictionary(uniqueKeysWithValues: localEntries.map { ($0.movieSlug, $0) })
        let remoteMap = Dictionary(uniqueKeysWithValues: remoteEntries.map { ($0.movieSlug, $0) })
        let allSlugs = Set(localMap.keys).union(remoteMap.keys).union(pendingDeletes.keys)

        var upsertsToLocal: [WatchHistoryEntry] = []
        var deletesFromLocal: [String] = []
        var upsertsToRemote: [RemoteWatchHistoryDto] = []

        for slug in allSlugs {
            let local = localMap[slug]
            let remote = remoteMap[slug]
            let localDeletedAt = max(pendingDeletes[slug] ?? 0, pendingClearHistoryAt > 0 ? pendingClearHistoryAt : 0)
            let localActiveTs = local?.updatedAt ?? Int64.min
            let localDeleteWins = localDeletedAt > 0 && localDeletedAt >= localActiveTs
            let remoteTs = remote?.updatedAt ?? Int64.min

            if localDeleteWins {
                if local != nil { deletesFromLocal.append(slug) }
                if remote == nil || (!(remote?.isDeleted ?? false) && localDeletedAt >= remoteTs) {
                    if (pendingDeletes[slug] ?? 0) >= pendingClearHistoryAt || remote != nil {
                        upsertsToRemote.append(RemoteWatchHistoryDto(
                            userId: userId,
                            movieSlug: slug,
                            movieName: remote?.movieName ?? "",
                            updatedAt: localDeletedAt,
                            isDeleted: true
                        ))
                    }
                } else if let r = remote, !r.isDeleted, remoteTs > localDeletedAt {
                    upsertsToLocal.append(r.toEntity())
                }
                continue
            }

            switch (local, remote) {
            case (let l?, nil):
                upsertsToRemote.append(l.toRemoteDto(userId: userId, isDeleted: false))
            case (nil, let r?):
                if !r.isDeleted { upsertsToLocal.append(r.toEntity()) }
            case (let l?, let r?):
                if r.isDeleted && remoteTs >= localActiveTs {
                    deletesFromLocal.append(slug)
                } else if !r.isDeleted && remoteTs > localActiveTs {
                    upsertsToLocal.append(r.toEntity())
                } else if localActiveTs > remoteTs {
                    upsertsToRemote.append(l.toRemoteDto(userId: userId, isDeleted: false))
                }
            case (nil, nil):
                break
            }
        }

        return HistoryMergePlan(
            upsertsToLocal: upsertsToLocal,
            deletesFromLocal: deletesFromLocal,
            upsertsToRemote: upsertsToRemote
        )
    }

    private static func mergeFavorites(
        userId: String,
        localItems: [FavoriteMovieEntry],
        remoteItems: [RemoteFavoriteMovieDto],
        pendingDeletes: [String: Int64]
    ) -> FavoritesMergePlan {
        let localMap = Dictionary(uniqueKeysWithValues: localItems.map { ($0.movieSlug, $0) })
        let remoteMap = Dictionary(uniqueKeysWithValues: remoteItems.map { ($0.movieSlug, $0) })
        let allSlugs = Set(localMap.keys).union(remoteMap.keys).union(pendingDeletes.keys)

        var upsertsToLocal: [FavoriteMovieEntry] = []
        var deletesFromLocal: [String] = []
        var upsertsToRemote: [RemoteFavoriteMovieDto] = []

        for slug in allSlugs {
            let local = localMap[slug]
            let remote = remoteMap[slug]
            let localDeletedAt = pendingDeletes[slug] ?? 0
            let localActiveTs = local?.addedAt ?? Int64.min
            let localDeleteWins = localDeletedAt > 0 && localDeletedAt >= localActiveTs
            let remoteTs = remote.map { max($0.updatedAt, $0.addedAt) } ?? Int64.min

            if localDeleteWins {
                if local != nil { deletesFromLocal.append(slug) }
                if remote == nil || (!(remote?.isDeleted ?? false) && localDeletedAt >= remoteTs) {
                    upsertsToRemote.append(RemoteFavoriteMovieDto(
                        userId: userId,
                        movieSlug: slug,
                        movieName: remote?.movieName ?? "",
                        addedAt: remote?.addedAt ?? localDeletedAt,
                        updatedAt: localDeletedAt,
                        isDeleted: true
                    ))
                } else if let r = remote, !r.isDeleted, remoteTs > localDeletedAt {
                    upsertsToLocal.append(r.toEntity())
                }
                continue
            }

            switch (local, remote) {
            case (let l?, nil):
                upsertsToRemote.append(l.toRemoteDto(userId: userId, isDeleted: false))
            case (nil, let r?):
                if !r.isDeleted { upsertsToLocal.append(r.toEntity()) }
            case (let l?, let r?):
                if r.isDeleted && remoteTs >= localActiveTs {
                    deletesFromLocal.append(slug)
                } else if !r.isDeleted && remoteTs > localActiveTs {
                    upsertsToLocal.append(r.toEntity())
                } else if localActiveTs > remoteTs {
                    upsertsToRemote.append(l.toRemoteDto(userId: userId, isDeleted: false))
                }
            case (nil, nil):
                break
            }
        }

        return FavoritesMergePlan(
            upsertsToLocal: upsertsToLocal,
            deletesFromLocal: deletesFromLocal,
            upsertsToRemote: upsertsToRemote
        )
    }

    static func isValidEmail(_ email: String) -> Bool {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = "^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$"
        return trimmed.range(of: pattern, options: .regularExpression) != nil
    }

    static func nowMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000.0)
    }
}

private extension WatchHistoryEntry {
    func toRemoteDto(userId: String, isDeleted: Bool) -> RemoteWatchHistoryDto {
        RemoteWatchHistoryDto(
            userId: userId,
            movieSlug: movieSlug,
            movieName: movieName,
            originName: originName,
            posterUrl: posterUrl,
            thumbUrl: thumbUrl,
            episodeSlug: episodeSlug,
            episodeName: episodeName,
            serverIndex: serverIndex,
            positionMs: positionMs,
            durationMs: durationMs,
            updatedAt: updatedAt,
            isDeleted: isDeleted
        )
    }
}

private extension RemoteWatchHistoryDto {
    func toEntity() -> WatchHistoryEntry {
        WatchHistoryEntry(
            movieSlug: movieSlug,
            movieName: movieName,
            originName: originName,
            posterUrl: posterUrl,
            thumbUrl: thumbUrl,
            episodeSlug: episodeSlug,
            episodeName: episodeName,
            serverIndex: serverIndex,
            positionMs: positionMs,
            durationMs: durationMs,
            updatedAt: updatedAt
        )
    }
}

private extension FavoriteMovieEntry {
    func toRemoteDto(userId: String, isDeleted: Bool) -> RemoteFavoriteMovieDto {
        RemoteFavoriteMovieDto(
            userId: userId,
            movieSlug: movieSlug,
            movieName: movieName,
            originName: originName,
            posterUrl: posterUrl,
            thumbUrl: thumbUrl,
            quality: quality,
            lang: lang,
            episodeCurrent: episodeCurrent,
            year: year,
            addedAt: addedAt,
            updatedAt: addedAt,
            isDeleted: isDeleted
        )
    }
}

private extension RemoteFavoriteMovieDto {
    func toEntity() -> FavoriteMovieEntry {
        FavoriteMovieEntry(
            movieSlug: movieSlug,
            movieName: movieName,
            originName: originName,
            posterUrl: posterUrl,
            thumbUrl: thumbUrl,
            quality: quality,
            lang: lang,
            episodeCurrent: episodeCurrent,
            year: year,
            addedAt: addedAt > 0 ? addedAt : updatedAt
        )
    }
}
