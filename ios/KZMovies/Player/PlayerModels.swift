import Foundation

enum AspectRatioMode: String, CaseIterable, Identifiable {
    case fit = "Vừa khung"
    case zoom = "Lấp đầy"
    case fill = "Kéo giãn"

    var id: String { rawValue }

    var next: AspectRatioMode {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .fit }
        return all[(idx + 1) % all.count]
    }
}

enum SleepTimerOption: String, CaseIterable, Identifiable {
    case off = "Tắt"
    case min15 = "15 phút"
    case min30 = "30 phút"
    case min45 = "45 phút"
    case min60 = "60 phút"
    case endOfEpisode = "Hết tập này"

    var id: String { rawValue }

    var minutes: Int? {
        switch self {
        case .off: return nil
        case .min15: return 15
        case .min30: return 30
        case .min45: return 45
        case .min60: return 60
        case .endOfEpisode: return -1
        }
    }
}

enum PlayerSheetType: String, Identifiable {
    case episodes
    case servers
    case speed
    case sleepTimer

    var id: String { rawValue }
}

let playbackSpeedOptions: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]

struct PlayerSession: Identifiable, Equatable {
    let id = UUID()
    var movie: MovieDetail
    var serverIndex: Int
    var episodeIndex: Int
    var resumePositionMs: Int64

    var currentServer: EpisodeServer? {
        guard movie.servers.indices.contains(serverIndex) else { return nil }
        return movie.servers[serverIndex]
    }

    var currentEpisode: EpisodeItem? {
        guard let server = currentServer, server.episodes.indices.contains(episodeIndex) else { return nil }
        return server.episodes[episodeIndex]
    }

    var hasNextEpisode: Bool {
        guard let server = currentServer else { return false }
        return episodeIndex + 1 < server.episodes.count
    }

    var hasPreviousEpisode: Bool {
        episodeIndex > 0
    }
}
