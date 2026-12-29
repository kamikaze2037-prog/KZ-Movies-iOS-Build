import Foundation

/// Pure URLSession + Codable Supabase REST client matching Android's `SupabaseClient.kt` 100%.
/// Uses GoTrue (`/auth/v1/`) for Email/Password auth and PostgREST (`/rest/v1/`) for RLS-protected sync.
final class SupabaseClient {
    private let session: URLSession
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private static let batchSize = 100

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 20
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: cfg)
    }

    func testConnection(config: SupabaseConfig) async -> Result<String, Error> {
        do {
            let baseUrl = try requireBaseUrl(config)
            let req = try buildRequest(config: config, urlString: "\(baseUrl)/auth/v1/settings", method: "GET", accessToken: nil)
            let start = Date()
            let (data, resp) = try await session.data(for: req)
            let ms = Int64(max(1, Date().timeIntervalSince(start) * 1000))
            let http = resp as? HTTPURLResponse
            let code = http?.statusCode ?? 0
            if !(200...299).contains(code) {
                throw SupabaseHttpError(statusCode: code, message: Self.translateError(statusCode: code, data: data))
            }
            return .success("Kết nối Supabase thành công (\(ms)ms).")
        } catch {
            return .failure(error)
        }
    }

    func signUp(config: SupabaseConfig, email: String, password: String) async -> Result<SignUpOutcome, Error> {
        do {
            let baseUrl = try requireBaseUrl(config)
            let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
            let body = try encoder.encode(SupabaseAuthRequest(email: cleanEmail, password: password))
            let req = try buildRequest(config: config, urlString: "\(baseUrl)/auth/v1/signup", method: "POST", accessToken: nil, body: body)
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if !(200...299).contains(code) {
                throw SupabaseHttpError(statusCode: code, message: Self.translateError(statusCode: code, data: data))
            }
            guard let parsed = try? decoder.decode(SupabaseAuthResponse.self, from: data) else {
                throw SupabaseHttpError(statusCode: code, message: "Phản hồi đăng ký Supabase không hợp lệ.")
            }
            if let access = parsed.accessToken, !access.isEmpty,
               let refresh = parsed.refreshToken, !refresh.isEmpty {
                return .success(.authenticated(toAuthSession(parsed, fallbackEmail: cleanEmail)))
            }
            let confirmEmail = parsed.user?.email ?? parsed.email ?? cleanEmail
            return .success(.emailConfirmationRequired(confirmEmail))
        } catch {
            return .failure(error)
        }
    }

    func signIn(config: SupabaseConfig, email: String, password: String) async -> Result<AuthSession, Error> {
        do {
            let baseUrl = try requireBaseUrl(config)
            let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
            let body = try encoder.encode(SupabaseAuthRequest(email: cleanEmail, password: password))
            let req = try buildRequest(
                config: config,
                urlString: "\(baseUrl)/auth/v1/token?grant_type=password",
                method: "POST",
                accessToken: nil,
                body: body
            )
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if !(200...299).contains(code) {
                throw SupabaseHttpError(statusCode: code, message: Self.translateError(statusCode: code, data: data))
            }
            guard let parsed = try? decoder.decode(SupabaseAuthResponse.self, from: data) else {
                throw SupabaseHttpError(statusCode: code, message: "Phản hồi đăng nhập Supabase không hợp lệ.")
            }
            guard let access = parsed.accessToken, !access.isEmpty,
                  let refresh = parsed.refreshToken, !refresh.isEmpty else {
                throw SupabaseHttpError(statusCode: code, message: "Không nhận được phiên đăng nhập từ Supabase.")
            }
            return .success(toAuthSession(parsed, fallbackEmail: cleanEmail))
        } catch {
            return .failure(error)
        }
    }

    func refreshSession(config: SupabaseConfig, refreshToken: String, fallbackEmail: String) async -> Result<AuthSession, Error> {
        do {
            let baseUrl = try requireBaseUrl(config)
            let body = try encoder.encode(SupabaseRefreshRequest(refreshToken: refreshToken))
            let req = try buildRequest(
                config: config,
                urlString: "\(baseUrl)/auth/v1/token?grant_type=refresh_token",
                method: "POST",
                accessToken: nil,
                body: body
            )
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if !(200...299).contains(code) {
                throw SupabaseHttpError(statusCode: code, message: Self.translateError(statusCode: code, data: data))
            }
            let parsed = try decoder.decode(SupabaseAuthResponse.self, from: data)
            guard let access = parsed.accessToken, !access.isEmpty,
                  let refresh = parsed.refreshToken, !refresh.isEmpty else {
                throw SupabaseHttpError(statusCode: 401, message: "Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.")
            }
            return .success(toAuthSession(parsed, fallbackEmail: fallbackEmail))
        } catch {
            return .failure(error)
        }
    }

    func signOut(config: SupabaseConfig, accessToken: String) async {
        guard let baseUrl = try? requireBaseUrl(config),
              let req = try? buildRequest(
                config: config,
                urlString: "\(baseUrl)/auth/v1/logout",
                method: "POST",
                accessToken: accessToken,
                body: Data()
              ) else { return }
        _ = try? await session.data(for: req)
    }

    func fetchWatchHistory(config: SupabaseConfig, accessToken: String) async throws -> [RemoteWatchHistoryDto] {
        let baseUrl = try requireBaseUrl(config)
        let req = try buildRequest(
            config: config,
            urlString: "\(baseUrl)/rest/v1/watch_history?select=*&order=updated_at.desc",
            method: "GET",
            accessToken: accessToken
        )
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if !(200...299).contains(code) {
            throw SupabaseHttpError(statusCode: code, message: Self.translateError(statusCode: code, data: data))
        }
        guard !data.isEmpty else { return [] }
        return try decoder.decode([RemoteWatchHistoryDto].self, from: data)
    }

    func upsertWatchHistory(config: SupabaseConfig, accessToken: String, rows: [RemoteWatchHistoryDto]) async throws {
        guard !rows.isEmpty else { return }
        let baseUrl = try requireBaseUrl(config)
        let endpoint = "\(baseUrl)/rest/v1/watch_history?on_conflict=user_id,movie_slug"

        for start in stride(from: 0, to: rows.count, by: Self.batchSize) {
            let chunk = Array(rows[start..<min(start + Self.batchSize, rows.count)])
            let body = try encoder.encode(chunk)
            var req = try buildRequest(config: config, urlString: endpoint, method: "POST", accessToken: accessToken, body: body)
            req.setValue("resolution=merge-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if !(200...299).contains(code) {
                throw SupabaseHttpError(statusCode: code, message: Self.translateError(statusCode: code, data: data))
            }
        }
    }

    func markAllHistoryDeleted(config: SupabaseConfig, accessToken: String, userId: String, clearedAtMs: Int64) async throws {
        let baseUrl = try requireBaseUrl(config)
        let endpoint = "\(baseUrl)/rest/v1/watch_history?user_id=eq.\(userId)&is_deleted=eq.false&updated_at=lte.\(clearedAtMs)"
        let body = try encoder.encode(SupabasePatchDeletedBody(isDeleted: true, updatedAt: clearedAtMs))
        var req = try buildRequest(config: config, urlString: endpoint, method: "PATCH", accessToken: accessToken, body: body)
        req.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if !(200...299).contains(code) {
            throw SupabaseHttpError(statusCode: code, message: Self.translateError(statusCode: code, data: data))
        }
    }

    func fetchFavorites(config: SupabaseConfig, accessToken: String) async throws -> [RemoteFavoriteMovieDto] {
        let baseUrl = try requireBaseUrl(config)
        let req = try buildRequest(
            config: config,
            urlString: "\(baseUrl)/rest/v1/favorite_movies?select=*&order=updated_at.desc",
            method: "GET",
            accessToken: accessToken
        )
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if !(200...299).contains(code) {
            throw SupabaseHttpError(statusCode: code, message: Self.translateError(statusCode: code, data: data))
        }
        guard !data.isEmpty else { return [] }
        return try decoder.decode([RemoteFavoriteMovieDto].self, from: data)
    }

    func upsertFavorites(config: SupabaseConfig, accessToken: String, rows: [RemoteFavoriteMovieDto]) async throws {
        guard !rows.isEmpty else { return }
        let baseUrl = try requireBaseUrl(config)
        let endpoint = "\(baseUrl)/rest/v1/favorite_movies?on_conflict=user_id,movie_slug"

        for start in stride(from: 0, to: rows.count, by: Self.batchSize) {
            let chunk = Array(rows[start..<min(start + Self.batchSize, rows.count)])
            let body = try encoder.encode(chunk)
            var req = try buildRequest(config: config, urlString: endpoint, method: "POST", accessToken: accessToken, body: body)
            req.setValue("resolution=merge-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if !(200...299).contains(code) {
                throw SupabaseHttpError(statusCode: code, message: Self.translateError(statusCode: code, data: data))
            }
        }
    }

    // MARK: - Helpers

    private func requireBaseUrl(_ config: SupabaseConfig) throws -> String {
        guard config.isConfigured else {
            throw SupabaseHttpError(statusCode: 0, message: "Chưa cấu hình máy chủ Supabase.")
        }
        guard let sanitized = EndpointVault.sanitizeHttpsUrl(config.url)?.trimmingCharacters(in: CharacterSet(charactersIn: "/")) else {
            throw SupabaseHttpError(statusCode: 0, message: "Project URL Supabase không hợp lệ (cần HTTPS).")
        }
        return sanitized
    }

    private func buildRequest(
        config: SupabaseConfig,
        urlString: String,
        method: String,
        accessToken: String?,
        body: Data? = nil
    ) throws -> URLRequest {
        guard let url = URL(string: urlString) else {
            throw SupabaseHttpError(statusCode: 0, message: "URL Supabase không hợp lệ.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        let cleanKey = config.anonKey.trimmingCharacters(in: .whitespacesAndNewlines)
        req.setValue(cleanKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        if let access = accessToken, !access.isEmpty {
            req.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        } else if cleanKey.hasPrefix("eyJ") {
            // Legacy JWT anon keys accept Authorization header; sb_publishable_ keys only need apikey.
            req.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        }

        if let body = body {
            req.httpBody = body
        }
        return req
    }

    private func toAuthSession(_ resp: SupabaseAuthResponse, fallbackEmail: String) -> AuthSession {
        let userId = (resp.user?.id?.isEmpty == false ? resp.user?.id : nil) ?? resp.id ?? ""
        let resolvedEmail = (resp.user?.email?.isEmpty == false ? resp.user?.email : nil)
            ?? (resp.email?.isEmpty == false ? resp.email : nil)
            ?? fallbackEmail
        let nowSec = Int64(Date().timeIntervalSince1970)
        let expiresAt = resp.expiresAt ?? (nowSec + max(resp.expiresIn ?? 3600, 60))
        return AuthSession(
            userId: userId,
            email: resolvedEmail,
            accessToken: resp.accessToken ?? "",
            refreshToken: resp.refreshToken ?? "",
            expiresAtEpochSec: expiresAt
        )
    }

    static func translateError(statusCode: Int, data: Data) -> String {
        let rawBody = String(data: data, encoding: .utf8) ?? ""
        let parsed = try? JSONDecoder().decode(SupabaseErrorDto.self, from: data)
        let detail = [
            parsed?.errorDescription,
            parsed?.msg,
            parsed?.message,
            parsed?.errorCode,
            parsed?.error,
            String(rawBody.prefix(240))
        ]
        .compactMap { $0 }
        .joined(separator: " ")
        .lowercased()

        if detail.contains("invalid login credentials") || detail.contains("invalid_credentials") {
            return "Email hoặc mật khẩu không chính xác."
        }
        if detail.contains("email not confirmed") || detail.contains("email_not_confirmed") {
            return "Email chưa được xác nhận. Hãy mở hộp thư để xác nhận tài khoản."
        }
        if detail.contains("user already registered") || detail.contains("already exists") || detail.contains("email_exists") {
            return "Email này đã được đăng ký. Hãy chuyển sang tab Đăng nhập."
        }
        if detail.contains("password should be at least") || detail.contains("weak_password") {
            return "Mật khẩu quá ngắn (tối thiểu 6 ký tự)."
        }
        if detail.contains("invalid email") || detail.contains("unable to validate email") {
            return "Địa chỉ email không hợp lệ."
        }
        if detail.contains("rate limit") || detail.contains("over_email_send_rate_limit") || statusCode == 429 {
            return "Thao tác quá nhanh. Vui lòng thử lại sau ít phút."
        }
        if (detail.contains("relation") && detail.contains("does not exist")) || detail.contains("pgrst205") {
            return "Chưa tạo bảng dữ liệu trên Supabase. Hãy chạy file supabase/schema.sql trong SQL Editor."
        }
        if detail.contains("invalid api key") || detail.contains("no api key") {
            return "Supabase Anon Key không hợp lệ."
        }
        if detail.contains("jwt expired") || detail.contains("invalid jwt") || statusCode == 401 {
            return "Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại."
        }
        if statusCode == 403 {
            return "Không có quyền truy cập dữ liệu (kiểm tra lại RLS policy trong supabase/schema.sql)."
        }
        if (500...599).contains(statusCode) {
            return "Máy chủ Supabase đang gặp sự cố (HTTP \(statusCode))."
        }
        return parsed?.errorDescription ?? parsed?.msg ?? parsed?.message ?? "Lỗi kết nối Supabase (HTTP \(statusCode))."
    }
}
