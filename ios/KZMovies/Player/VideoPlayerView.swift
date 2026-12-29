import AVFoundation
import SwiftUI
import UIKit

/// UIKit wrapper for `AVPlayerLayer` with crisp aspect-ratio switching and zero SwiftUI video-layer overhead.
struct AVPlayerSurfaceView: UIViewRepresentable {
    let player: AVPlayer
    let aspectMode: AspectRatioMode

    func makeUIView(context: Context) -> PlayerContainerUIView {
        let view = PlayerContainerUIView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity(for: aspectMode)
        return view
    }

    func updateUIView(_ uiView: PlayerContainerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        uiView.playerLayer.videoGravity = videoGravity(for: aspectMode)
    }

    private func videoGravity(for mode: AspectRatioMode) -> AVLayerVideoGravity {
        switch mode {
        case .fit: return .resizeAspect
        case .zoom: return .resizeAspectFill
        case .fill: return .resize
        }
    }
}

final class PlayerContainerUIView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        // swiftlint:disable:next force_cast
        layer as! AVPlayerLayer
    }
}

/// Fullscreen landscape 16:9 HLS video player tuned for iPhone 7 (no heavy blur, crisp 60fps overlay).
struct VideoPlayerView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.cinemaAccent) private var accent

    @State private var session: PlayerSession
    @StateObject private var controller = PlayerController()
    @State private var scrubValue: Double = 0

    init(initialSession: PlayerSession) {
        _session = State(initialValue: initialSession)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Video layer
            AVPlayerSurfaceView(player: controller.player, aspectMode: controller.aspectMode)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    controller.toggleControls()
                }
                .onTapGesture(count: 2) {
                    if !controller.isLocked {
                        controller.togglePlayPause()
                    }
                }

            // Loading / Resolving spinner
            if controller.isResolving || controller.isBuffering {
                VStack(spacing: 10) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: accent.primary))
                        .scaleEffect(1.3)
                    Text(controller.isResolving ? "Đang dò nguồn phát HLS…" : "Đang tải đệm…")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white.opacity(0.88))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(Color.black.opacity(0.72))
                .cornerRadius(12)
            }

            // Error overlay
            if let errorMsg = controller.errorMessage, !controller.isResolving {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 28))
                        .foregroundColor(CinemaPalette.errorRed)
                    Text(errorMsg)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white.opacity(0.92))
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                    HStack(spacing: 10) {
                        Button {
                            reloadCurrentEpisode()
                        } label: {
                            Label("Thử lại", systemImage: "arrow.clockwise")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(accent.onPrimary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(accent.primary)
                                .cornerRadius(10)
                        }
                        if session.movie.servers.count > 1 {
                            Button {
                                controller.activeSheet = .servers
                            } label: {
                                Label("Đổi Server", systemImage: "server.rack")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(Color.white.opacity(0.16))
                                    .cornerRadius(10)
                            }
                        }
                        Button {
                            dismissPlayer()
                        } label: {
                            Text("Đóng")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white.opacity(0.85))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color.white.opacity(0.12))
                                .cornerRadius(10)
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: 420)
                .background(CinemaPalette.surface.opacity(0.96))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(CinemaPalette.glassStroke, lineWidth: 1)
                )
                .cornerRadius(16)
                .padding(.horizontal, 24)
            }

            // Status toast
            if let toast = controller.statusToast {
                VStack {
                    Text(toast)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.78))
                        .cornerRadius(10)
                        .padding(.top, 56)
                    Spacer()
                }
                .allowsHitTesting(false)
            }

            // Controls Overlay
            if controller.controlsVisible && controller.errorMessage == nil {
                if controller.isLocked {
                    lockedOverlay
                } else {
                    fullControlsOverlay
                }
            }
        }
        .statusBar(hidden: true)
        .sheet(item: $controller.activeSheet) { sheet in
            playerSheetContent(for: sheet)
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            OrientationManager.shared.unlockForVideo()
            setupAndStart()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            controller.stopAndCleanup()
            OrientationManager.shared.lockPortrait()
        }
    }

    private var lockedOverlay: some View {
        VStack {
            HStack {
                Spacer()
                Button {
                    controller.toggleLock()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.open.fill")
                        Text("Mở khóa")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.black.opacity(0.78))
                    .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
                    .clipShape(Capsule())
                }
                .padding(18)
            }
            Spacer()
        }
    }

    private var fullControlsOverlay: some View {
        ZStack {
            // Simple gradient scrims instead of expensive blur
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [Color.black.opacity(0.78), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 84)
                Spacer()
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.84)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 112)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                // Top Bar
                HStack(spacing: 10) {
                    Button {
                        dismissPlayer()
                    } label: {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 36, height: 36)
                            .background(Color.black.opacity(0.5))
                            .clipShape(Circle())
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(session.movie.name)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            if let ep = session.currentEpisode {
                                Text(ep.name)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(accent.primary)
                            }
                            if let server = session.currentServer {
                                Text("• \(server.serverName)")
                                    .font(.system(size: 11))
                                    .foregroundColor(.white.opacity(0.72))
                                    .lineLimit(1)
                            }
                        }
                    }

                    Spacer()

                    Button {
                        controller.toggleLock()
                    } label: {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(Color.black.opacity(0.5))
                            .clipShape(Circle())
                    }

                    Button {
                        OrientationManager.shared.toggleLandscape()
                    } label: {
                        Image(systemName: "rotate.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(Color.black.opacity(0.5))
                            .clipShape(Circle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                Spacer()

                // Center Transport Controls
                HStack(spacing: 34) {
                    Button {
                        controller.seek(bySeconds: -10)
                    } label: {
                        Image(systemName: "gobackward.10")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 48, height: 48)
                            .background(Color.black.opacity(0.45))
                            .clipShape(Circle())
                    }

                    Button {
                        controller.togglePlayPause()
                    } label: {
                        Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundColor(accent.onPrimary)
                            .frame(width: 62, height: 62)
                            .background(accent.primary)
                            .clipShape(Circle())
                    }

                    Button {
                        controller.seek(bySeconds: 10)
                    } label: {
                        Image(systemName: "goforward.10")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 48, height: 48)
                            .background(Color.black.opacity(0.45))
                            .clipShape(Circle())
                    }
                }

                Spacer()

                // Bottom Bar: Scrubber + Action Pills
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        Text(Formatters.durationCompact(seconds: controller.isSeeking ? scrubValue : controller.currentTimeSec))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                            .frame(minWidth: 44, alignment: .leading)

                        Slider(
                            value: Binding(
                                get: { controller.isSeeking ? scrubValue : controller.currentTimeSec },
                                set: { scrubValue = $0 }
                            ),
                            in: 0...max(1, controller.durationSec),
                            onEditingChanged: { editing in
                                controller.isSeeking = editing
                                if editing {
                                    scrubValue = controller.currentTimeSec
                                } else {
                                    controller.seek(toSeconds: scrubValue)
                                    controller.scheduleAutoHide()
                                }
                            }
                        )
                        .accentColor(accent.primary)

                        Text(Formatters.durationCompact(seconds: controller.durationSec))
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(.white.opacity(0.76))
                            .frame(minWidth: 44, alignment: .trailing)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            playerPill(icon: "forward.end.fill", label: "Bỏ qua Intro +\(appState.settings.skipIntroSeconds)s") {
                                controller.skipIntro(seconds: appState.settings.skipIntroSeconds)
                            }

                            if session.hasNextEpisode {
                                playerPill(icon: "chevron.right.to.line", label: "Tập tiếp", highlight: true) {
                                    playEpisode(at: session.episodeIndex + 1, resumeMs: 0)
                                }
                            }

                            playerPill(icon: "list.bullet", label: "Tập phim") {
                                controller.activeSheet = .episodes
                            }

                            playerPill(icon: "server.rack", label: "Server") {
                                controller.activeSheet = .servers
                            }

                            playerPill(icon: "speedometer", label: String(format: "%.2gx", controller.playbackSpeed)) {
                                controller.activeSheet = .speed
                            }

                            playerPill(icon: "aspectratio", label: controller.aspectMode.rawValue) {
                                controller.cycleAspectMode()
                            }

                            playerPill(
                                icon: "moon.zzz",
                                label: controller.sleepRemainingSec.map { "\($0 / 60 + 1)p" } ?? controller.sleepTimerOption.rawValue
                            ) {
                                controller.activeSheet = .sleepTimer
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
    }

    private func playerPill(icon: String, label: String, highlight: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundColor(highlight ? accent.onPrimary : .white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(highlight ? accent.primary : Color.white.opacity(0.14))
            .cornerRadius(10)
        }
    }

    @ViewBuilder
    private func playerSheetContent(for sheet: PlayerSheetType) -> some View {
        NavigationView {
            ZStack {
                CinemaPalette.black.ignoresSafeArea()
                switch sheet {
                case .episodes:
                    episodePickerView
                case .servers:
                    serverPickerView
                case .speed:
                    speedPickerView
                case .sleepTimer:
                    sleepTimerPickerView
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle(sheetTitle(sheet))
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Xong") {
                        controller.activeSheet = nil
                        controller.scheduleAutoHide()
                    }
                    .foregroundColor(accent.primary)
                }
            }
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(.dark)
    }

    private func sheetTitle(_ sheet: PlayerSheetType) -> String {
        switch sheet {
        case .episodes: return "Danh sách tập"
        case .servers: return "Chọn Server"
        case .speed: return "Tốc độ phát"
        case .sleepTimer: return "Hẹn giờ tắt"
        }
    }

    private var episodePickerView: some View {
        ScrollView {
            let episodes = session.currentServer?.episodes ?? []
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                ForEach(Array(episodes.enumerated()), id: \.offset) { idx, ep in
                    let isSelected = idx == session.episodeIndex
                    Button {
                        controller.activeSheet = nil
                        playEpisode(at: idx, resumeMs: 0)
                    } label: {
                        Text(ep.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(isSelected ? accent.onPrimary : .white)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(isSelected ? accent.primary : CinemaPalette.elevated)
                            .cornerRadius(8)
                    }
                }
            }
            .padding(14)
        }
    }

    private var serverPickerView: some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(Array(session.movie.servers.enumerated()), id: \.offset) { idx, server in
                    let isSelected = idx == session.serverIndex
                    Button {
                        controller.activeSheet = nil
                        switchServer(to: idx)
                    } label: {
                        HStack {
                            Image(systemName: "server.rack")
                                .foregroundColor(isSelected ? accent.primary : CinemaPalette.softSilver)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.serverName)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.white)
                                Text("\(server.episodes.count) tập")
                                    .font(.system(size: 12))
                                    .foregroundColor(CinemaPalette.mutedSlate)
                            }
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(accent.primary)
                            }
                        }
                        .padding(14)
                        .background(isSelected ? accent.primaryContainer : CinemaPalette.elevated)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(isSelected ? accent.primary.opacity(0.6) : CinemaPalette.cardBorder, lineWidth: 1)
                        )
                        .cornerRadius(12)
                    }
                }
            }
            .padding(14)
        }
    }

    private var speedPickerView: some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(playbackSpeedOptions, id: \.self) { speed in
                    let selected = abs(controller.playbackSpeed - speed) < 0.01
                    Button {
                        controller.setSpeed(speed)
                        controller.activeSheet = nil
                    } label: {
                        HStack {
                            Text(String(format: "%.2gx", speed))
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                            if abs(speed - 1.0) < 0.01 {
                                Text("Chuẩn")
                                    .font(.system(size: 12))
                                    .foregroundColor(CinemaPalette.mutedSlate)
                            }
                            Spacer()
                            if selected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(accent.primary)
                            }
                        }
                        .padding(14)
                        .background(selected ? accent.primaryContainer : CinemaPalette.elevated)
                        .cornerRadius(12)
                    }
                }
            }
            .padding(14)
        }
    }

    private var sleepTimerPickerView: some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(SleepTimerOption.allCases) { option in
                    let selected = controller.sleepTimerOption == option
                    Button {
                        controller.setSleepTimer(option)
                        controller.activeSheet = nil
                    } label: {
                        HStack {
                            Text(option.rawValue)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                            Spacer()
                            if selected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(accent.primary)
                            }
                        }
                        .padding(14)
                        .background(selected ? accent.primaryContainer : CinemaPalette.elevated)
                        .cornerRadius(12)
                    }
                }
            }
            .padding(14)
        }
    }

    // MARK: - Actions

    private func setupAndStart() {
        controller.configureCallbacks(
            initialSpeed: appState.settings.defaultPlaybackSpeed,
            onSaveProgress: { posMs, durMs in
                guard let ep = session.currentEpisode else { return }
                appState.saveWatchProgress(
                    movie: session.movie,
                    episode: ep,
                    serverIndex: session.serverIndex,
                    positionMs: posMs,
                    durationMs: durMs
                )
            },
            onEpisodeEnded: {
                if appState.settings.autoPlayNext && session.hasNextEpisode {
                    controller.showToast("Chuyển sang tập tiếp theo…")
                    playEpisode(at: session.episodeIndex + 1, resumeMs: 0)
                }
            },
            onFlushSync: {
                appState.cloudSyncManager.flushPendingSync()
            }
        )
        reloadCurrentEpisode()
    }

    private func reloadCurrentEpisode() {
        controller.loadStream(
            repository: appState.repository,
            configuredDomain: appState.settings.motchillDomain,
            session: session
        )
    }

    private func playEpisode(at index: Int, resumeMs: Int64) {
        controller.saveProgress(force: false)
        session.episodeIndex = index
        session.resumePositionMs = resumeMs
        reloadCurrentEpisode()
    }

    private func switchServer(to serverIndex: Int) {
        let currentPosMs = Int64(max(0, controller.currentTimeSec) * 1000.0)
        let currentEpName = session.currentEpisode?.name ?? ""
        let currentEpSlug = session.currentEpisode?.slug ?? ""
        guard session.movie.servers.indices.contains(serverIndex) else { return }
        let targetEps = session.movie.servers[serverIndex].episodes
        let matchedIdx = targetEps.firstIndex {
            $0.slug.caseInsensitiveCompare(currentEpSlug) == .orderedSame ||
            $0.name.caseInsensitiveCompare(currentEpName) == .orderedSame
        } ?? min(session.episodeIndex, max(0, targetEps.count - 1))

        session.serverIndex = serverIndex
        session.episodeIndex = matchedIdx
        session.resumePositionMs = currentPosMs
        reloadCurrentEpisode()
    }

    private func dismissPlayer() {
        controller.stopAndCleanup()
        OrientationManager.shared.lockPortrait()
        appState.closePlayer()
    }
}
