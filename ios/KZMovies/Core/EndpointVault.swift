import Foundation

/// Runtime-decoded endpoint vault and strict HTTPS / anti-SSRF URL sanitizer.
/// Mirrors Android's `EndpointVault.kt` using reversed + XOR-masked byte payloads.
enum EndpointVault {
    private static let mask: UInt8 = 0x55

    private static let httpsSchemeBytes: [UInt8] = [0x7A, 0x7A, 0x6F, 0x26, 0x25, 0x21, 0x21, 0x3D]

    private static let primaryApiHostBytes: [UInt8] = [
        0x38, 0x3A, 0x36, 0x7B, 0x3C, 0x25, 0x34, 0x38, 0x3C, 0x3D, 0x25
    ]

    private static let primaryImgHostBytes: [UInt8] = [
        0x38, 0x3A, 0x36, 0x7B, 0x32, 0x38, 0x3C, 0x38, 0x3C, 0x3D, 0x25
    ]

    private static let backupApiHostBytes: [UInt8] = [
        0x38, 0x3A, 0x36, 0x7B, 0x64, 0x38, 0x3C, 0x3D, 0x25, 0x3A
    ]

    private static let backupImgPathBytes: [UInt8] = [
        0x26, 0x30, 0x3C, 0x23, 0x3A, 0x38, 0x7A,
        0x26, 0x31, 0x34, 0x3A, 0x39, 0x25, 0x20, 0x7A,
        0x30, 0x23, 0x3C, 0x39, 0x7B,
        0x38, 0x3C, 0x3D, 0x25, 0x3A, 0x7B,
        0x32, 0x38, 0x3C
    ]

    private static let nguoncHostBytes: [UInt8] = [
        0x38, 0x3A, 0x36, 0x7B,
        0x36, 0x3B, 0x3A, 0x20, 0x32, 0x3B, 0x7B,
        0x38, 0x3C, 0x3D, 0x25
    ]

    private static let webTrendingHostBytes: [UInt8] = [
        0x3E, 0x36, 0x3C, 0x39, 0x36, 0x7B,
        0x38, 0x3C, 0x3D, 0x25, 0x21, 0x3A, 0x38
    ]

    private static let playerOriginHostBytes: [UInt8] = [
        0x38, 0x3A, 0x36, 0x7B,
        0x3C, 0x25, 0x34, 0x38, 0x3C, 0x3D, 0x25, 0x7B,
        0x27, 0x30, 0x2C, 0x34, 0x39, 0x25
    ]

    private static func decode(_ payload: [UInt8]) -> String {
        let bytes = payload.reversed().map { $0 ^ mask }
        return String(bytes: bytes, encoding: .utf8) ?? ""
    }

    private static let httpsPrefix: String = decode(httpsSchemeBytes)

    static let primaryApiBase: String = httpsPrefix + decode(primaryApiHostBytes)
    static let primaryImageCdn: String = httpsPrefix + decode(primaryImgHostBytes)
    static let backupApiBase: String = httpsPrefix + decode(backupApiHostBytes)
    static let backupImageCdn: String = httpsPrefix + decode(backupImgPathBytes)
    static let nguoncApiBase: String = httpsPrefix + decode(nguoncHostBytes)
    static let webTrendingHost: String = decode(webTrendingHostBytes)
    static let webTrendingBase: String = httpsPrefix + webTrendingHost
    static let playerOrigin: String = httpsPrefix + decode(playerOriginHostBytes)
    static let playerReferer: String = "\(playerOrigin)/"

    static let userAgent: String =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 15_8_3 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.6.6 Mobile/15E148 Safari/604.1"

    /// Validates and enforces HTTPS on external URLs, blocking unsafe schemes and private/SSRF hosts.
    static func sanitizeHttpsUrl(_ rawUrl: String) -> String? {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Handle unescaped xcconfig `$()` artifact if present
        let cleaned = trimmed.replacingOccurrences(of: "$()", with: "")
        let lower = cleaned.lowercased()

        let upgraded: String
        if lower.hasPrefix("https://") {
            upgraded = cleaned
        } else if lower.hasPrefix("http://") {
            let idx = cleaned.index(cleaned.startIndex, offsetBy: 7)
            upgraded = "https://" + String(cleaned[idx...])
        } else if cleaned.hasPrefix("//") {
            upgraded = "https:" + cleaned
        } else if cleaned.contains("://") {
            return nil
        } else {
            upgraded = "https://" + cleaned
        }

        guard let components = URLComponents(string: upgraded),
              let scheme = components.scheme?.lowercased(),
              scheme == "https",
              var host = components.host?.lowercased(),
              !host.isEmpty else {
            return nil
        }

        while host.hasSuffix(".") {
            host.removeLast()
        }

        guard host.contains("."), !isBlockedInternalHost(host) else {
            return nil
        }

        return upgraded
    }

    static func isSafeExternalHost(_ url: String) -> Bool {
        sanitizeHttpsUrl(url) != nil
    }

    static func extractOrigin(from rawUrl: String) -> String {
        guard let url = URL(string: rawUrl),
              let scheme = url.scheme, !scheme.isEmpty,
              let host = url.host, !host.isEmpty else {
            return ""
        }
        return "\(scheme)://\(host)"
    }

    private static func isBlockedInternalHost(_ host: String) -> Bool {
        if host == "localhost"
            || host.hasSuffix(".localhost")
            || host.hasSuffix(".local")
            || host.hasSuffix(".internal")
            || host == "0.0.0.0"
            || host == "::1"
            || host == "[::1]" {
            return true
        }

        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4 {
            let nums = parts.compactMap { Int($0) }
            if nums.count == 4 && nums.allSatisfy({ (0...255).contains($0) }) {
                let a = nums[0]
                let b = nums[1]
                if a == 0 || a == 10 || a == 127 { return true }
                if a == 169 && b == 254 { return true }
                if a == 172 && (16...31).contains(b) { return true }
                if a == 192 && b == 168 { return true }
                if a == 100 && (64...127).contains(b) { return true }
            }
        }

        if host.hasPrefix("[") && host.hasSuffix("]") {
            return true
        }

        return false
    }
}
