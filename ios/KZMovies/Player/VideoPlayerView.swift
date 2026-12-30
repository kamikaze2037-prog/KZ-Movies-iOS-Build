import AVFoundation
import MediaPlayer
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

/// Hidden `MPVolumeView` bridge to control real iOS hardware volume on vertical right-side swipe.
final class SystemVolumeBridge {
    static let shared = SystemVolumeBridge()

    private let volumeView: MPVolumeView
    private weak var cachedSlider: UISlider?

    private init() {
        let vv = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
        vv.alpha = 0.001
        vv.isUserInteractionEnabled = false
        self.volumeView = vv
    }

    func attachIfNeeded() {
        guard volumeView.superview == nil else { return }
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
           let window = scene.windows.first {
            window.addSubview(volumeView)
        }
        locateSlider()
    }

    func detach() {
        volumeView.removeFromSuperview()
    }

    var currentVolume: Float {
        if let slider = locateSlider() {
            return slider.value
        }
        return AVAudioSession.sharedInstance().outputVolume
    }

    @discardableResult
    func setVolume(_ value: Float, fallbackPlayer: AVPlayer?) -> Float {
        let clamped = min(max(value, 0), 1)
        if let slider = locateSlider() {
            slider.setValue(clamped, animated: false)
            slider.sendActions(for: .valueChanged)
        } else {
            fallbackPlayer?.volume = clamped
        }
        return clamped
    }

    private func locateSlider() -> UISlider? {
        if let cached = cachedSlider { return cached }
        for sub in volumeView.subviews {
            if let slider = sub as? UISlider {
                cachedSlider = slider
                return slider
            }
        }
        return nil
    }
}

private enum PlayerDragMode {
    case none
    case seek
    case brightness
    case volume
}

/// Fullscreen landscape 16:9 HLS video player tuned for iPhone 7:
/// - Full swipe gestures: horizontal seek, left-vertical brightness, right-vertical system volume
/// - Double-tap left/right to seek ±10s with animated side ripple
/// - Long-press for temporary 2x speed boost
/// - Zero buffering/play-pause overlap
/// - In-overlay animated drawer (no native .sheet in landscape to prevent iOS 15 dismiss loops)
struct VideoPlayerView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.cinemaAccent) private var accent

    @State private var session: PlayerSession
    @StateObject private var controller = PlayerController()
    @State private var scrubValue: Double = 0

    // Lifecycle guards to prevent iOS 15 double-start / dismiss oscillation
    @State private var didStartPlayback = false
    @State private var isClosing = false

    // Gesture state
    @State private var dragMode: PlayerDragMode = .none
    @State private var dragStartValue: Double = 0
    @State private var gestureSeekTarget: Double = 0
    @State private var gestureSeekDelta: Double = 0
    @State private var gestureBrightness: Double = Double(UIScreen.main.brightness)
    @State private var gestureVolume: Float = 0.5
    @State private var showBrightnessHud = false
    @State private var showVolumeHud = false
    @State private var showSeekHud = false
    @State private var doubleTapSide: Int = 0 // -1 left, +1 right, 0 none
    @State private var hudHideTask: Task<Void, Never>?
    @State private var doubleTapTask: Task<Void, Never>?

    init(initialSession: PlayerSession) {
        _session = State(initialValue: initialSession)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                // Video surface
                AVPlayerSurfaceView(player: controller.player, aspectMode: controller.aspectMode)
                    .ignoresSafeArea()
                    .zIndex(0)

                // Gesture capture layer (strictly behind controls, and leaves top/bottom bars untouched when visible)
                gestureLayer(size: geo.size)
                    .padding(.top, (controller.controlsVisible && !controller.isLocked && !controller.isResolving && controller.errorMessage == nil) ? 60 : 0)
                    .padding(.bottom, (controller.controlsVisible && !controller.isLocked && !controller.isResolving && controller.errorMessage == nil) ? 104 : 0)
                    .zIndex(1)

                // Resolving state (only when finding HLS URL — hides center buttons completely)
                if controller.isResolving {
                    VStack(spacing: 10) {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: accent.primary))
                            .scaleEffect(1.3)
                        Text("Đang dò nguồn phát HLS…")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white.opacity(0.9))
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .background(Color.black.opacity(0.76))
                    .cornerRadius(14)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .zIndex(2)
                }

                // Buffering pill when controls are HIDDEN (zero overlap!)
                if controller.isBuffering && !controller.isResolving && !controller.controlsVisible && controller.errorMessage == nil {
                    VStack(spacing: 8) {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: accent.primary))
                            .scaleEffect(1.25)
                        Text("Đang tải đệm…")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.88))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color.black.opacity(0.72))
                    .cornerRadius(12)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .zIndex(2)
                }

                // Double-tap ±10s side indicator
                if doubleTapSide != 0 {
                    doubleTapIndicator(isForward: doubleTapSide > 0)
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        .allowsHitTesting(false)
                        .zIndex(3)
                }

                // Error overlay
                if let errorMsg = controller.errorMessage, !controller.isResolving {
                    errorOverlay(message: errorMsg)
                        .transition(.opacity.combined(with: .scale(scale: 0.95)))
                        .zIndex(5)
                }

                // Controls Overlay (strictly above gestureLayer so every button/slider/pill is crisp & tappable)
                if controller.controlsVisible && !controller.isResolving && controller.errorMessage == nil {
                    if controller.isLocked {
                        lockedOverlay
                            .transition(.opacity)
                            .zIndex(5)
                    } else {
                        fullControlsOverlay
                            .transition(.opacity)
                            .zIndex(5)
                    }
                }

                // Gesture HUD overlays (Seek / Brightness / Volume / 2x Boost / Toast)
                gestureHudOverlay
                    .allowsHitTesting(false)
                    .zIndex(8)

                // Lightweight in-overlay drawer for Episodes / Servers / Speed / Sleep Timer
                if let activeSheet = controller.activeSheet {
                    inPlayerDrawer(for: activeSheet, size: geo.size)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                        .zIndex(20)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: controller.controlsVisible)
            .animation(.easeInOut(duration: 0.18), value: controller.isResolving)
            .animation(.spring(response: 0.28, dampingFraction: 0.84), value: controller.activeSheet)
        }
        .statusBar(hidden: true)
        .onAppear {
            guard !didStartPlayback && !isClosing else { return }
            didStartPlayback = true
            UIApplication.shared.isIdleTimerDisabled = true
            SystemVolumeBridge.shared.attachIfNeeded()
            gestureBrightness = Double(UIScreen.main.brightness)
            gestureVolume = SystemVolumeBridge.shared.currentVolume
            OrientationManager.shared.unlockForVideo()
            appState.markPlayerPresented()
            setupAndStart()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            hudHideTask?.cancel()
            doubleTapTask?.cancel()
            SystemVolumeBridge.shared.detach()
            if !isClosing {
                controller.stopAndCleanup()
            }
        }
    }

    // MARK: - Gesture Layer

    private func gestureLayer(size: CGSize) -> some View {
        return HStack(spacing: 0) {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard !controller.isLocked, !controller.isResolving else { return }
                    controller.seek(bySeconds: -10, showHudToast: false)
                    triggerDoubleTapVisual(side: -1)
                }
                .onTapGesture(count: 1) {
                    controller.toggleControls()
                }

            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard !controller.isLocked, !controller.isResolving else { return }
                    controller.seek(bySeconds: 10, showHudToast: false)
                    triggerDoubleTapVisual(side: 1)
                }
                .onTapGesture(count: 1) {
                    controller.toggleControls()
                }
        }
        .contentShape(Rectangle())
        .onLongPressGesture(
            minimumDuration: 0.42,
            maximumDistance: 18,
            pressing: { isPressing in
                if !isPressing && controller.isSpeedBoosting2x {
                    controller.setSpeedBoost2x(false)
                }
            },
            perform: {
                guard !controller.isLocked, !controller.isResolving,
                      controller.activeSheet == nil, controller.errorMessage == nil,
                      dragMode == .none else { return }
                controller.setSpeedBoost2x(true)
            }
        )
        .gesture(
            DragGesture(minimumDistance: 14, coordinateSpace: .local)
                .onChanged { value in
                    guard !controller.isLocked, !controller.isResolving,
                          controller.activeSheet == nil, controller.errorMessage == nil else {
                        return
                    }
                    handleDragChanged(value, size: size)
                }
                .onEnded { value in
                    handleDragEnded(value)
                }
        )
    }

    private func handleDragChanged(_ value: DragGesture.Value, size: CGSize) {
        let dx = value.translation.width
        let dy = value.translation.height

        if dragMode == .none {
            hudHideTask?.cancel()
            if abs(dx) > abs(dy) && abs(dx) > 10 {
                dragMode = .seek
                dragStartValue = controller.currentTimeSec
                gestureSeekTarget = controller.currentTimeSec
                gestureSeekDelta = 0
                showSeekHud = true
                controller.isSeeking = true
            } else if abs(dy) > 10 {
                if value.startLocation.x < size.width * 0.5 {
                    dragMode = .brightness
                    dragStartValue = Double(UIScreen.main.brightness)
                    gestureBrightness = dragStartValue
                    showBrightnessHud = true
                } else {
                    dragMode = .volume
                    dragStartValue = Double(SystemVolumeBridge.shared.currentVolume)
                    gestureVolume = Float(dragStartValue)
                    showVolumeHud = true
                }
            }
        }

        switch dragMode {
        case .seek:
            let totalDuration = max(1, controller.durationSec)
            let rangeSeconds = min(180.0, max(60.0, totalDuration * 0.25))
            let deltaSec = Double(dx / max(1, size.width)) * rangeSeconds
            let clamped = max(0, min(totalDuration, dragStartValue + deltaSec))
            gestureSeekTarget = clamped
            gestureSeekDelta = clamped - dragStartValue

        case .brightness:
            let delta = Double(-dy / max(120, size.height * 0.65))
            let newVal = min(max(dragStartValue + delta, 0.05), 1.0)
            gestureBrightness = newVal
            UIScreen.main.brightness = CGFloat(newVal)

        case .volume:
            let delta = Double(-dy / max(120, size.height * 0.65))
            let newVal = Float(min(max(dragStartValue + delta, 0.0), 1.0))
            gestureVolume = SystemVolumeBridge.shared.setVolume(newVal, fallbackPlayer: controller.player)

        case .none:
            break
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value) {
        if controller.isSpeedBoosting2x {
            controller.setSpeedBoost2x(false)
        }
        if dragMode == .seek {
            controller.seek(toSeconds: gestureSeekTarget)
            controller.isSeeking = false
            controller.scheduleAutoHide()
        }
        dragMode = .none
        hudHideTask?.cancel()
        hudHideTask = Task {
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                showSeekHud = false
                showBrightnessHud = false
                showVolumeHud = false
            }
        }
    }

    private func triggerDoubleTapVisual(side: Int) {
        doubleTapTask?.cancel()
        withAnimation(.spring(response: 0.22, dampingFraction: 0.72)) {
            doubleTapSide = side
        }
        doubleTapTask = Task {
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                doubleTapSide = 0
            }
        }
    }

    private func doubleTapIndicator(isForward: Bool) -> some View {
        HStack {
            if isForward { Spacer() }
            VStack(spacing: 4) {
                Image(systemName: isForward ? "goforward.10" : "gobackward.10")
                    .font(.system(size: 24, weight: .bold))
                Text(isForward ? "+10 giây" : "-10 giây")
                    .font(.system(size: 11, weight: .bold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(Color.black.opacity(0.62))
            .clipShape(Circle())
            .padding(.horizontal, 48)
            if !isForward { Spacer() }
        }
    }

    // MARK: - Gesture HUDs

    private var gestureHudOverlay: some View {
        ZStack {
            // Seek preview HUD
            if showSeekHud {
                VStack(spacing: 6) {
                    Text(Formatters.durationCompact(seconds: gestureSeekTarget))
                        .font(.system(size: 20, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                    let sign = gestureSeekDelta >= 0 ? "+" : "-"
                    Text("\(sign)\(Formatters.durationCompact(seconds: abs(gestureSeekDelta)))  /  \(Formatters.durationCompact(seconds: controller.durationSec))")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(accent.primary)
                    GeometryReader { g in
                        let frac = controller.durationSec > 0 ? min(max(gestureSeekTarget / controller.durationSec, 0), 1) : 0
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.24))
                            Capsule().fill(accent.primary)
                                .frame(width: g.size.width * CGFloat(frac))
                        }
                    }
                    .frame(width: 150, height: 4)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(Color.black.opacity(0.82))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 0.8))
                .cornerRadius(14)
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }

            // Brightness HUD
            if showBrightnessHud {
                meterHud(
                    icon: gestureBrightness > 0.5 ? "sun.max.fill" : "sun.min.fill",
                    label: "\(Int((gestureBrightness * 100).rounded()))%",
                    fraction: gestureBrightness
                )
            }

            // Volume HUD
            if showVolumeHud {
                meterHud(
                    icon: gestureVolume <= 0.01 ? "speaker.slash.fill" : (gestureVolume > 0.55 ? "speaker.wave.3.fill" : "speaker.wave.1.fill"),
                    label: "\(Int((gestureVolume * 100).rounded()))%",
                    fraction: Double(gestureVolume)
                )
            }

            // 2x speed boost pill
            if controller.isSpeedBoosting2x {
                VStack {
                    HStack(spacing: 5) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text("Tua nhanh 2x")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundColor(accent.onPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(accent.primary)
                    .clipShape(Capsule())
                    .padding(.top, 18)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Status toast
            if let toast = controller.statusToast, !controller.isSpeedBoosting2x {
                VStack {
                    Text(toast)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.80))
                        .cornerRadius(10)
                        .padding(.top, 56)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .animation(.easeOut(duration: 0.16), value: showSeekHud)
        .animation(.easeOut(duration: 0.16), value: showBrightnessHud)
        .animation(.easeOut(duration: 0.16), value: showVolumeHud)
        .animation(.spring(response: 0.24, dampingFraction: 0.78), value: controller.isSpeedBoosting2x)
    }

    private func meterHud(icon: String, label: String, fraction: Double) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(accent.primary)
                .frame(width: 22)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.24))
                    Capsule().fill(accent.primary)
                        .frame(width: g.size.width * CGFloat(min(max(fraction, 0), 1)))
                }
            }
            .frame(width: 110, height: 5)
            Text(label)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
                .frame(width: 40, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.82))
        .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.8))
        .clipShape(Capsule())
        .allowsHitTesting(false)
        .transition(.opacity.combined(with: .scale(scale: 0.94)))
    }

    // MARK: - Error / Locked / Controls

    private func errorOverlay(message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 28))
                .foregroundColor(CinemaPalette.errorRed)
            Text(message)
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
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [Color.black.opacity(0.78), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 82)
                Spacer()
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.86)],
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
                            .frame(width: 40, height: 40)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(CinemaPressButtonStyle())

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
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 38, height: 38)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(CinemaPressButtonStyle())

                    Button {
                        OrientationManager.shared.toggleLandscape()
                    } label: {
                        Image(systemName: "rotate.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 38, height: 38)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(CinemaPressButtonStyle())
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                Spacer()

                // Center Transport Controls — fixed layout height so Play/Pause NEVER shifts when buffering!
                HStack(spacing: 34) {
                    Button {
                        controller.seek(bySeconds: -10)
                    } label: {
                        Image(systemName: "gobackward.10")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 50, height: 50)
                            .background(Color.black.opacity(0.48))
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(CinemaPressButtonStyle())

                    Button {
                        controller.togglePlayPause()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(accent.primary)
                                .frame(width: 64, height: 64)
                            if controller.isBuffering {
                                ProgressView()
                                    .progressViewStyle(CircularProgressViewStyle(tint: accent.onPrimary))
                                    .scaleEffect(1.15)
                            } else {
                                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 28, weight: .bold))
                                    .foregroundColor(accent.onPrimary)
                                    .offset(x: controller.isPlaying ? 0 : 2)
                            }
                        }
                        .contentShape(Circle())
                    }
                    .buttonStyle(CinemaPressButtonStyle())

                    Button {
                        controller.seek(bySeconds: 10)
                    } label: {
                        Image(systemName: "goforward.10")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 50, height: 50)
                            .background(Color.black.opacity(0.48))
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(CinemaPressButtonStyle())
                }
                .overlay(
                    // Floating label BELOW center row — takes 0 layout height so Play/Pause stays dead-center!
                    Group {
                        if controller.isBuffering {
                            Text("Đang tải đệm…")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.white.opacity(0.92))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color.black.opacity(0.72))
                                .clipShape(Capsule())
                                .transition(.opacity)
                        }
                    }
                    .offset(y: 54)
                    .allowsHitTesting(false),
                    alignment: .center
                )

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

                    HStack(spacing: 6) {
                        playerPill(icon: "forward.end.fill", label: "Intro +\(appState.settings.skipIntroSeconds)s") {
                            controller.skipIntro(seconds: appState.settings.skipIntroSeconds)
                        }

                        if session.hasNextEpisode {
                            playerPill(icon: "chevron.right.to.line", label: "Tập tiếp", highlight: true) {
                                playEpisode(at: session.episodeIndex + 1, resumeMs: 0)
                            }
                        }

                        playerPill(icon: "list.bullet", label: "Tập phim") {
                            controller.openSheet(.episodes)
                        }

                        playerPill(icon: "server.rack", label: "Server") {
                            controller.openSheet(.servers)
                        }

                        playerPill(icon: "speedometer", label: String(format: "%.2gx", controller.playbackSpeed)) {
                            controller.openSheet(.speed)
                        }

                        playerPill(icon: "aspectratio", label: shortAspectLabel(controller.aspectMode)) {
                            controller.cycleAspectMode()
                        }

                        playerPill(
                            icon: "moon.zzz",
                            label: controller.sleepRemainingSec.map { "\($0 / 60 + 1)p" } ?? shortSleepLabel(controller.sleepTimerOption)
                        ) {
                            controller.openSheet(.sleepTimer)
                        }

                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 16)
                .background(
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            controller.scheduleAutoHide()
                        }
                )
            }
        }
    }

    private func shortAspectLabel(_ mode: AspectRatioMode) -> String {
        switch mode {
        case .fit: return "Vừa"
        case .zoom: return "Đầy"
        case .fill: return "Giãn"
        }
    }

    private func shortSleepLabel(_ option: SleepTimerOption) -> String {
        switch option {
        case .off: return "Hẹn giờ"
        case .min15: return "15p"
        case .min30: return "30p"
        case .min45: return "45p"
        case .min60: return "60p"
        case .endOfEpisode: return "Hết tập"
        }
    }

    private func playerPill(icon: String, label: String, highlight: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundColor(highlight ? accent.onPrimary : .white)
            .padding(.horizontal, 9)
            .frame(minHeight: 36)
            .background(highlight ? accent.primary : Color.white.opacity(0.16))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(highlight ? Color.clear : Color.white.opacity(0.14), lineWidth: 0.7)
            )
            .cornerRadius(10)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
    }

    // MARK: - In-Overlay Drawer (replaces native .sheet for rock-solid landscape UX)

    private func inPlayerDrawer(for sheet: PlayerSheetType, size: CGSize) -> some View {
        let drawerWidth = min(320, max(240, size.width * 0.44))
        return ZStack(alignment: .trailing) {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture {
                    controller.activeSheet = nil
                    controller.scheduleAutoHide()
                }

            VStack(spacing: 0) {
                HStack {
                    Text(sheetTitle(sheet))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                    Button {
                        controller.activeSheet = nil
                        controller.scheduleAutoHide()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 20))
                            .foregroundColor(CinemaPalette.softSilver)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(CinemaPalette.surface)

                Divider().background(CinemaPalette.cardBorder)

                Group {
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
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(CinemaPalette.black.opacity(0.96))
            }
            .frame(width: drawerWidth)
            .frame(maxHeight: .infinity)
            .overlay(
                Rectangle()
                    .fill(CinemaPalette.cardBorder)
                    .frame(width: 1),
                alignment: .leading
            )
            .ignoresSafeArea(edges: .vertical)
        }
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
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 4), spacing: 7) {
                ForEach(Array(episodes.enumerated()), id: \.offset) { idx, ep in
                    let isSelected = idx == session.episodeIndex
                    Button {
                        controller.activeSheet = nil
                        playEpisode(at: idx, resumeMs: 0)
                    } label: {
                        Text(ep.name)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(isSelected ? accent.onPrimary : .white)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(isSelected ? accent.primary : CinemaPalette.elevated)
                            .cornerRadius(8)
                    }
                }
            }
            .padding(12)
        }
    }

    private var serverPickerView: some View {
        ScrollView {
            VStack(spacing: 8) {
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
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundColor(.white)
                                Text("\(server.episodes.count) tập")
                                    .font(.system(size: 11))
                                    .foregroundColor(CinemaPalette.mutedSlate)
                            }
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(accent.primary)
                            }
                        }
                        .padding(12)
                        .background(isSelected ? accent.primaryContainer : CinemaPalette.elevated)
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(isSelected ? accent.primary.opacity(0.6) : CinemaPalette.cardBorder, lineWidth: 1)
                        )
                        .cornerRadius(11)
                    }
                }
            }
            .padding(12)
        }
    }

    private var speedPickerView: some View {
        ScrollView {
            VStack(spacing: 7) {
                ForEach(playbackSpeedOptions, id: \.self) { speed in
                    let selected = abs(controller.playbackSpeed - speed) < 0.01
                    Button {
                        controller.setSpeed(speed)
                        controller.activeSheet = nil
                    } label: {
                        HStack {
                            Text(String(format: "%.2gx", speed))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                            if abs(speed - 1.0) < 0.01 {
                                Text("Chuẩn")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(CinemaPalette.mutedSlate)
                            }
                            Spacer()
                            if selected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(accent.primary)
                            }
                        }
                        .padding(12)
                        .background(selected ? accent.primaryContainer : CinemaPalette.elevated)
                        .cornerRadius(11)
                    }
                }
            }
            .padding(12)
        }
    }

    private var sleepTimerPickerView: some View {
        ScrollView {
            VStack(spacing: 7) {
                ForEach(SleepTimerOption.allCases) { option in
                    let selected = controller.sleepTimerOption == option
                    Button {
                        controller.setSleepTimer(option)
                        controller.activeSheet = nil
                    } label: {
                        HStack {
                            Text(option.rawValue)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                            Spacer()
                            if selected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(accent.primary)
                            }
                        }
                        .padding(12)
                        .background(selected ? accent.primaryContainer : CinemaPalette.elevated)
                        .cornerRadius(11)
                    }
                }
            }
            .padding(12)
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
        controller.saveProgress()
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
        guard !isClosing else { return }
        isClosing = true
        UIApplication.shared.isIdleTimerDisabled = false
        controller.stopAndCleanup()
        // Orientation resets cleanly inside fullScreenCover's onDismiss callback in KZMoviesApp
        appState.closePlayer()
    }
}
