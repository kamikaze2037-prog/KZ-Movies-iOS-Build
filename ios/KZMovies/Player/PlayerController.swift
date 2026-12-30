import AVFoundation
import Combine
import Foundation
import MediaPlayer
import SwiftUI
import UIKit

/// Native AVPlayer controller for HLS `.m3u8` streams with custom `Referer`/`Origin` headers
/// via `AVURLAssetHTTPHeaderFieldsKey`, exact-second resume, periodic progress saving, and auto-next.
@MainActor
final class PlayerController: ObservableObject {
    @Published private(set) var player: AVPlayer = AVPlayer()
    @Published private(set) var isResolving = true
    @Published private(set) var isBuffering = false
    @Published private(set) var isPlaying = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var resolvedStream: ResolvedStream?
    @Published var currentTimeSec: Double = 0
    @Published var durationSec: Double = 0
    @Published var isSeeking = false
    @Published var aspectMode: AspectRatioMode = .fit
    @Published var playbackSpeed: Float = 1.0
    @Published var isSpeedBoosting2x = false
    @Published var sleepTimerOption: SleepTimerOption = .off
    @Published var sleepRemainingSec: Int?
    @Published var controlsVisible = true
    @Published var isLocked = false
    @Published var activeSheet: PlayerSheetType?
    @Published var statusToast: String?

    private var timeObserverToken: Any?
    private var statusObservation: NSKeyValueObservation?
    private var bufferEmptyObservation: NSKeyValueObservation?
    private var keepUpObservation: NSKeyValueObservation?
    private var rateObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var autoHideTask: Task<Void, Never>?
    private var sleepTimerTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var resolveTask: Task<Void, Never>?
    private var candidateQueue: [(url: String, referer: String, origin: String, useHeaders: Bool)] = []
    private var lastSavedAt: Date = .distantPast
    private var currentResumeMs: Int64 = 0
    private var didSeekToResume = false
    private var isCleanedUp = false
    private var preBoostSpeed: Float = 1.0

    private var onSaveProgress: ((_ positionMs: Int64, _ durationMs: Int64) -> Void)?
    private var onEpisodeEnded: (() -> Void)?

    init() {
        configureAudioSession()
    }

    func configureCallbacks(
        initialSpeed: Float,
        onSaveProgress: @escaping (Int64, Int64) -> Void,
        onEpisodeEnded: @escaping () -> Void
    ) {
        self.playbackSpeed = initialSpeed
        self.onSaveProgress = onSaveProgress
        self.onEpisodeEnded = onEpisodeEnded
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }

    func loadStream(
        repository: MovieRepository,
        configuredDomain: String,
        session: PlayerSession
    ) {
        isCleanedUp = false
        resolveTask?.cancel()
        cleanupPlayerItemObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)

        guard let episode = session.currentEpisode else {
            isResolving = false
            errorMessage = "Không tìm thấy tập phim."
            return
        }

        isResolving = true
        isBuffering = false
        isPlaying = false
        isSpeedBoosting2x = false
        errorMessage = nil
        currentTimeSec = 0
        durationSec = 0
        currentResumeMs = session.resumePositionMs
        didSeekToResume = false
        controlsVisible = true
        candidateQueue = []

        resolveTask = Task { [weak self] in
            let resolved = await repository.resolveEpisodeStream(
                configuredDomain: configuredDomain,
                movie: session.movie,
                episode: episode
            )
            guard let self = self, !Task.isCancelled, !self.isCleanedUp else { return }
            self.resolvedStream = resolved
            self.isResolving = false

            guard !resolved.m3u8Url.isEmpty else {
                self.errorMessage = resolved.diagnosticMessage.isEmpty
                    ? "Không tìm thấy nguồn phát HLS cho \(episode.name)."
                    : resolved.diagnosticMessage
                return
            }

            var queue: [(String, String, String, Bool)] = [
                (resolved.m3u8Url, resolved.referer, resolved.origin, resolved.useRefererHeader)
            ]
            for alt in resolved.alternateM3u8Urls {
                queue.append((alt, resolved.referer, resolved.origin, resolved.useRefererHeader))
            }
            // Retry same primary URL with flipped header mode as last fallback
            queue.append((resolved.m3u8Url, resolved.referer, resolved.origin, !resolved.useRefererHeader))
            self.candidateQueue = queue
            self.playNextCandidate()
        }
    }

    private func playNextCandidate() {
        guard !isCleanedUp else { return }
        cleanupPlayerItemObservers()
        guard !candidateQueue.isEmpty else {
            isBuffering = false
            isPlaying = false
            errorMessage = "Không thể phát video từ nguồn này. Hãy thử đổi Server khác hoặc nhấn Thử lại."
            return
        }

        let next = candidateQueue.removeFirst()
        guard let url = URL(string: next.url) else {
            playNextCandidate()
            return
        }

        var headers: [String: String] = [
            "User-Agent": EndpointVault.userAgent
        ]
        if next.useHeaders {
            if !next.referer.isEmpty {
                headers["Referer"] = next.referer
            }
            if !next.origin.isEmpty {
                headers["Origin"] = next.origin
            }
        }
        if let extras = resolvedStream?.extraHeaders {
            for (k, v) in extras where !v.isEmpty {
                headers[k] = v
            }
        }

        let asset = AVURLAsset(
            url: url,
            options: ["AVURLAssetHTTPHeaderFieldsKey": headers]
        )
        let item = AVPlayerItem(asset: asset)
        // Conservative buffer for iPhone 7 (2GB RAM) while keeping smooth HLS playback
        item.preferredForwardBufferDuration = 12
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = false

        isBuffering = true
        errorMessage = nil
        attachObservers(to: item)
        player.replaceCurrentItem(with: item)
        player.playImmediately(atRate: playbackSpeed)
        scheduleAutoHide()
    }

    private func attachObservers(to item: AVPlayerItem) {
        statusObservation = item.observe(\.status, options: [.new, .initial]) { [weak self] observedItem, _ in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isCleanedUp else { return }
                switch observedItem.status {
                case .readyToPlay:
                    let dur = observedItem.duration.seconds
                    if dur.isFinite && dur > 0 {
                        self.durationSec = dur
                    }
                    if !self.didSeekToResume && self.currentResumeMs >= 2000 {
                        self.didSeekToResume = true
                        let targetSec = Double(self.currentResumeMs) / 1000.0
                        let safeMax = max(0, (self.durationSec > 0 ? self.durationSec - 3.0 : targetSec))
                        let seekTarget = min(targetSec, safeMax)
                        if seekTarget > 1.0 {
                            self.seek(toSeconds: seekTarget)
                            self.showToast("Tiếp tục từ \(Formatters.durationCompact(seconds: seekTarget))")
                        }
                    }
                    if observedItem.isPlaybackLikelyToKeepUp {
                        self.isBuffering = false
                    }
                case .failed:
                    if !self.candidateQueue.isEmpty {
                        self.playNextCandidate()
                    } else {
                        self.isBuffering = false
                        self.isPlaying = false
                        self.errorMessage = observedItem.error?.localizedDescription ?? "Lỗi phát luồng HLS."
                    }
                default:
                    break
                }
            }
        }

        bufferEmptyObservation = item.observe(\.isPlaybackBufferEmpty, options: [.new]) { [weak self] observed, _ in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isCleanedUp else { return }
                if observed.isPlaybackBufferEmpty {
                    self.isBuffering = true
                }
            }
        }

        keepUpObservation = item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { [weak self] observed, _ in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isCleanedUp else { return }
                if observed.isPlaybackLikelyToKeepUp {
                    self.isBuffering = false
                }
            }
        }

        rateObservation = player.observe(\.rate, options: [.new, .initial]) { [weak self] pl, _ in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isCleanedUp else { return }
                self.isPlaying = pl.rate > 0.01
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isCleanedUp else { return }
                self.saveProgress()
                if self.sleepTimerOption == .endOfEpisode {
                    self.setSleepTimer(.off)
                    self.player.pause()
                    self.showToast("Đã tạm dừng theo hẹn giờ tắt")
                } else {
                    self.onEpisodeEnded?()
                }
            }
        }

        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isCleanedUp else { return }
                if !self.isSeeking {
                    let sec = time.seconds
                    if sec.isFinite && sec >= 0 {
                        self.currentTimeSec = sec
                    }
                }
                if let d = self.player.currentItem?.duration.seconds, d.isFinite && d > 0 {
                    self.durationSec = d
                }
                if self.isPlaying && Date().timeIntervalSince(self.lastSavedAt) >= 5.0 {
                    self.saveProgress()
                }
            }
        }
    }

    private func cleanupPlayerItemObservers() {
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
            timeObserverToken = nil
        }
        statusObservation?.invalidate()
        statusObservation = nil
        bufferEmptyObservation?.invalidate()
        bufferEmptyObservation = nil
        keepUpObservation?.invalidate()
        keepUpObservation = nil
        rateObservation?.invalidate()
        rateObservation = nil
        if let endObserver = endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
    }

    // MARK: - Playback Controls

    func togglePlayPause() {
        if isPlaying {
            player.pause()
            saveProgress()
            withAnimation(.easeInOut(duration: 0.18)) {
                controlsVisible = true
            }
            autoHideTask?.cancel()
        } else {
            player.playImmediately(atRate: playbackSpeed)
            scheduleAutoHide()
        }
    }

    func seek(bySeconds delta: Double, showHudToast: Bool = true) {
        let target = max(0, min(durationSec > 0 ? durationSec : .greatestFiniteMagnitude, currentTimeSec + delta))
        seek(toSeconds: target)
        if showHudToast {
            showToast(delta > 0 ? "+\(Int(delta))s" : "\(Int(delta))s")
        }
        scheduleAutoHide()
    }

    func seek(toSeconds seconds: Double) {
        let clamped = max(0, durationSec > 0 ? min(seconds, durationSec) : seconds)
        let cm = CMTime(seconds: clamped, preferredTimescale: 600)
        currentTimeSec = clamped
        player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func skipIntro(seconds: Int) {
        seek(bySeconds: Double(seconds))
    }

    func setSpeed(_ speed: Float) {
        playbackSpeed = speed
        if isPlaying && !isSpeedBoosting2x {
            player.rate = speed
        }
        showToast(String(format: "Tốc độ %.2gx", speed))
        scheduleAutoHide()
    }

    func setSpeedBoost2x(_ active: Bool) {
        guard isPlaying || isSpeedBoosting2x else { return }
        if active && !isSpeedBoosting2x {
            preBoostSpeed = playbackSpeed
            isSpeedBoosting2x = true
            player.rate = 2.0
        } else if !active && isSpeedBoosting2x {
            isSpeedBoosting2x = false
            if isPlaying {
                player.rate = preBoostSpeed
            }
        }
    }

    func setFallbackVolume(_ level: Float) {
        player.volume = min(max(level, 0), 1)
    }

    func cycleAspectMode() {
        aspectMode = aspectMode.next
        showToast(aspectMode.rawValue)
        scheduleAutoHide()
    }

    func setSleepTimer(_ option: SleepTimerOption) {
        sleepTimerTask?.cancel()
        sleepTimerOption = option
        sleepRemainingSec = nil

        guard let mins = option.minutes, mins > 0 else {
            if option == .endOfEpisode {
                showToast("Tự dừng khi hết tập")
            }
            return
        }
        sleepRemainingSec = mins * 60
        showToast("Hẹn giờ tắt: \(option.rawValue)")
        sleepTimerTask = Task { [weak self] in
            while let self = self, let rem = self.sleepRemainingSec, rem > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, !self.isCleanedUp else { return }
                self.sleepRemainingSec = rem - 1
            }
            guard let self = self, !Task.isCancelled, !self.isCleanedUp else { return }
            self.player.pause()
            self.saveProgress()
            self.sleepTimerOption = .off
            self.sleepRemainingSec = nil
            withAnimation(.easeInOut(duration: 0.2)) {
                self.controlsVisible = true
            }
            self.showToast("Đã tắt phát theo hẹn giờ")
        }
    }

    func openSheet(_ sheet: PlayerSheetType) {
        autoHideTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            controlsVisible = true
            activeSheet = sheet
        }
    }

    func closeSheet() {
        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
            activeSheet = nil
        }
        scheduleAutoHide()
    }

    func toggleControls() {
        withAnimation(.easeInOut(duration: 0.2)) {
            controlsVisible.toggle()
        }
        if controlsVisible {
            scheduleAutoHide()
        } else {
            autoHideTask?.cancel()
        }
    }

    func toggleLock() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
            isLocked.toggle()
            controlsVisible = true
        }
        if !isLocked {
            scheduleAutoHide()
        } else {
            autoHideTask?.cancel()
        }
    }

    func scheduleAutoHide() {
        autoHideTask?.cancel()
        guard isPlaying, activeSheet == nil, !isLocked else { return }
        autoHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self = self, !Task.isCancelled, !self.isCleanedUp,
                  self.isPlaying, self.activeSheet == nil, !self.isSeeking else { return }
            withAnimation(.easeInOut(duration: 0.22)) {
                self.controlsVisible = false
            }
        }
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
            statusToast = message
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_700_000_000)
            guard let self = self, !Task.isCancelled, !self.isCleanedUp else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                self.statusToast = nil
            }
        }
    }

    func saveProgress() {
        let posMs = Int64(max(0, currentTimeSec) * 1000.0)
        let durMs = Int64(max(0, durationSec) * 1000.0)
        guard posMs >= 1500 || durMs > 0 else { return }
        lastSavedAt = Date()
        onSaveProgress?(posMs, durMs)
    }

    /// Strictly idempotent cleanup so dismissing the player never double-saves or double-tears down.
    func stopAndCleanup() {
        guard !isCleanedUp else { return }
        isCleanedUp = true
        saveProgress()
        resolveTask?.cancel()
        resolveTask = nil
        autoHideTask?.cancel()
        autoHideTask = nil
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        toastTask?.cancel()
        toastTask = nil
        cleanupPlayerItemObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}
