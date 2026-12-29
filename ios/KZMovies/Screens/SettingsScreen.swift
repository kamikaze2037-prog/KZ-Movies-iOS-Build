import SwiftUI

struct SettingsScreen: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var syncManager: CloudSyncManager
    @Environment(\.cinemaAccent) private var accent

    @State private var domainInput = ""
    @State private var customHexInput = ""
    @State private var hexError: String?
    @State private var expandSupabaseConfig = false
    @State private var supabaseUrlInput = ""
    @State private var supabaseKeyInput = ""
    @State private var showClearHistoryConfirm = false
    @State private var cacheClearedToast = false

    private let skipIntroChoices = [30, 60, 85, 90, 120]

    var body: some View {
        NavigationView {
            ZStack {
                CinemaPalette.black.ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Cài đặt KZ Movies")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundColor(CinemaPalette.pureFrost)
                            Text("Đồng bộ Supabase, màu giao diện, nguồn phim và trình phát")
                                .font(.system(size: 12))
                                .foregroundColor(CinemaPalette.mutedSlate)
                        }
                        .padding(.top, 8)

                        accountSyncCard
                        accentColorCard
                        apiSourceCard
                        playerSettingsCard
                        storageAndInfoCard
                    }
                    .padding(.horizontal, LayoutMetrics.edgePadding)
                    .padding(.bottom, 26)
                }
            }
            .navigationBarHidden(true)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Ẩn bàn phím") {
                        hideKeyboard()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(accent.primary)
                }
            }
            .onAppear {
                domainInput = appState.settings.motchillDomain
                customHexInput = KzAccentCatalog.toHexString(appState.settings.customAccentHex)
                supabaseUrlInput = syncManager.uiState.config.url
            }
            .confirmationDialog(
                "Xóa toàn bộ lịch sử xem?",
                isPresented: $showClearHistoryConfirm,
                titleVisibility: .visible
            ) {
                Button("Xóa tất cả", role: .destructive) {
                    appState.clearHistory()
                }
                Button("Hủy", role: .cancel) {}
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - 1. Supabase Account & Cloud Sync

    private var accountSyncCard: some View {
        let state = syncManager.uiState
        let isSyncing: Bool = {
            if case .syncing = state.syncStatus { return true }
            return false
        }()

        return cardContainer(icon: "icloud.fill", title: "Tài khoản & Đồng bộ đám mây") {
            if let session = state.session {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 28))
                            .foregroundColor(CinemaPalette.emeraldLive)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.email)
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(CinemaPalette.pureFrost)
                                .lineLimit(1)
                            Text("Đồng bộ gần nhất: \(Formatters.lastSyncRelative(timestampMs: state.lastSyncAtMs))")
                                .font(.system(size: 11))
                                .foregroundColor(CinemaPalette.mutedSlate)
                        }
                        Spacer()
                    }

                    syncStatusBanner(state.syncStatus)

                    Toggle(isOn: Binding(
                        get: { state.autoSyncEnabled },
                        set: { syncManager.setAutoSyncEnabled($0) }
                    )) {
                        Text("Tự động đồng bộ hai chiều")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(CinemaPalette.pureFrost)
                    }
                    .toggleStyle(SwitchToggleStyle(tint: accent.primary))

                    HStack(spacing: 8) {
                        Button {
                            Task { await syncManager.syncNow(silent: false) }
                        } label: {
                            HStack(spacing: 6) {
                                if isSyncing {
                                    ProgressView()
                                        .progressViewStyle(CircularProgressViewStyle(tint: accent.onPrimary))
                                        .scaleEffect(0.75)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                }
                                Text(isSyncing ? "Đang đồng bộ…" : "Đồng bộ ngay")
                                    .font(.system(size: 12.5, weight: .bold))
                            }
                            .foregroundColor(accent.onPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(accent.primary)
                            .cornerRadius(10)
                        }
                        .disabled(isSyncing)

                        Button {
                            Task { await syncManager.signOut() }
                        } label: {
                            Text("Đăng xuất")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(CinemaPalette.errorRed)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(CinemaPalette.errorRed.opacity(0.14))
                                .cornerRadius(10)
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    Text(state.config.isConfigured
                         ? "Đăng nhập để đồng bộ lịch sử xem & phim yêu thích với bản Android qua Supabase."
                         : "Chưa có cấu hình SUPABASE_URL / ANON_KEY lúc build. Bạn có thể nhập thủ công bên dưới.")
                        .font(.system(size: 12))
                        .foregroundColor(CinemaPalette.softSilver)

                    Button {
                        syncManager.clearMessages()
                        appState.showAuthSheet = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "person.badge.plus")
                            Text("Đăng nhập / Đăng ký")
                                .font(.system(size: 13, weight: .bold))
                        }
                        .foregroundColor(accent.onPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(accent.primary)
                        .cornerRadius(10)
                    }
                }
            }

            Divider().background(CinemaPalette.cardBorder)

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    expandSupabaseConfig.toggle()
                }
            } label: {
                HStack {
                    Image(systemName: "key.fill")
                        .font(.system(size: 12))
                        .foregroundColor(CinemaPalette.mutedSlate)
                    Text("Cấu hình máy chủ Supabase")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(CinemaPalette.softSilver)
                    Spacer()
                    Text(state.config.isCustomOverride ? "Tùy chỉnh" : (state.hasBuiltInConfig ? "Mặc định CI" : "Trống"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(state.config.isConfigured ? CinemaPalette.emeraldLive : CinemaPalette.champagneGold)
                    Image(systemName: expandSupabaseConfig ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11))
                        .foregroundColor(CinemaPalette.mutedSlate)
                }
            }

            if expandSupabaseConfig {
                VStack(spacing: 8) {
                    TextField("https://xxxxx.supabase.co", text: $supabaseUrlInput)
                        .font(.system(size: 12.5))
                        .foregroundColor(CinemaPalette.pureFrost)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .padding(9)
                        .background(CinemaPalette.elevated)
                        .cornerRadius(9)

                    SecureField("Supabase Anon / Publishable Key (lưu Keychain)", text: $supabaseKeyInput)
                        .font(.system(size: 12.5))
                        .foregroundColor(CinemaPalette.pureFrost)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .padding(9)
                        .background(CinemaPalette.elevated)
                        .cornerRadius(9)

                    if let testMsg = state.supabaseTestMessage {
                        Text(testMsg)
                            .font(.system(size: 11.5))
                            .foregroundColor(state.supabaseTestSuccess == true ? CinemaPalette.emeraldLive : CinemaPalette.errorRed)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    HStack(spacing: 8) {
                        Button("Lưu") {
                            syncManager.saveCustomConfig(rawUrl: supabaseUrlInput, rawAnonKey: supabaseKeyInput)
                        }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(accent.onPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(accent.primary)
                        .cornerRadius(8)

                        Button {
                            Task {
                                await syncManager.testSupabaseConfig(
                                    rawUrlOverride: supabaseUrlInput,
                                    rawKeyOverride: supabaseKeyInput.isEmpty ? nil : supabaseKeyInput
                                )
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if state.isTestingSupabase {
                                    ProgressView().scaleEffect(0.7)
                                }
                                Text("Kiểm tra")
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(CinemaPalette.pureFrost)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(CinemaPalette.elevated)
                            .cornerRadius(8)
                        }

                        if state.config.isCustomOverride {
                            Button("Đặt lại") {
                                syncManager.resetSupabaseConfig()
                                supabaseUrlInput = syncManager.uiState.config.url
                                supabaseKeyInput = ""
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(CinemaPalette.errorRed)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(CinemaPalette.errorRed.opacity(0.14))
                            .cornerRadius(8)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func syncStatusBanner(_ status: SyncStatus) -> some View {
        switch status {
        case .idle:
            EmptyView()
        case .syncing:
            HStack(spacing: 6) {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: accent.primary))
                    .scaleEffect(0.7)
                Text("Đang đồng bộ lịch sử & yêu thích…")
                    .font(.system(size: 11.5))
                    .foregroundColor(CinemaPalette.softSilver)
            }
        case .success(_, let summary):
            Text(summary)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(CinemaPalette.emeraldLive)
        case .error(let message):
            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(CinemaPalette.errorRed)
        }
    }

    // MARK: - 2. Accent Color Studio

    private var accentColorCard: some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)
        return cardContainer(icon: "paintpalette.fill", title: "Màu nhấn giao diện") {
            LazyVGrid(columns: cols, spacing: 8) {
                ForEach(KzAccentCatalog.presets) { preset in
                    let selected = appState.settings.accentPresetId == preset.id
                    Button {
                        appState.updateAccentPreset(preset.id)
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(preset.primary)
                                .frame(width: 22, height: 22)
                                .overlay(
                                    selected ? Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .black))
                                        .foregroundColor(.white) : nil
                                )
                            VStack(alignment: .leading, spacing: 1) {
                                Text(preset.label)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(CinemaPalette.pureFrost)
                                    .lineLimit(1)
                                Text(preset.subtitle)
                                    .font(.system(size: 9.5))
                                    .foregroundColor(CinemaPalette.mutedSlate)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(9)
                        .background(selected ? accent.primaryContainer : CinemaPalette.elevated)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(selected ? preset.primary.opacity(0.7) : CinemaPalette.cardBorder, lineWidth: 1)
                        )
                        .cornerRadius(10)
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("#FF2342", text: $customHexInput)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundColor(CinemaPalette.pureFrost)
                    .autocapitalization(.allCharacters)
                    .disableAutocorrection(true)
                    .padding(9)
                    .background(CinemaPalette.elevated)
                    .cornerRadius(9)

                Button("Áp dụng") {
                    if let parsed = KzAccentCatalog.parseHex(customHexInput) {
                        hexError = nil
                        appState.updateCustomAccent(hex: parsed)
                    } else {
                        hexError = "Mã HEX không hợp lệ (VD: #FF2342)."
                    }
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(accent.onPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(accent.primary)
                .cornerRadius(9)
            }

            if let hexError = hexError {
                Text(hexError)
                    .font(.system(size: 11))
                    .foregroundColor(CinemaPalette.errorRed)
            }
        }
    }

    // MARK: - 3. Movie API Source

    private var apiSourceCard: some View {
        cardContainer(icon: "globe", title: "Nguồn dữ liệu phim") {
            TextField("Địa chỉ API nguồn phim", text: $domainInput)
                .font(.system(size: 12.5))
                .foregroundColor(CinemaPalette.pureFrost)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .padding(9)
                .background(CinemaPalette.elevated)
                .cornerRadius(9)

            HStack(spacing: 8) {
                Button("Lưu nguồn") {
                    appState.updateDomain(domainInput)
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(accent.onPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(accent.primary)
                .cornerRadius(9)

                Button {
                    Task { await appState.testConnection(domain: domainInput) }
                } label: {
                    HStack(spacing: 5) {
                        if appState.isTestingConnection {
                            ProgressView().scaleEffect(0.7)
                        }
                        Text("Kiểm tra kết nối")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(CinemaPalette.pureFrost)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(CinemaPalette.elevated)
                    .cornerRadius(9)
                }
            }

            if let diag = appState.diagnostic {
                Text(diag.statusMessage)
                    .font(.system(size: 11.5))
                    .foregroundColor(diag.directReachable ? CinemaPalette.emeraldLive : CinemaPalette.errorRed)
            }
        }
    }

    // MARK: - 4. Player Settings

    private var playerSettingsCard: some View {
        cardContainer(icon: "play.rectangle.fill", title: "Trình phát video (AVPlayer)") {
            Toggle(isOn: Binding(
                get: { appState.settings.autoPlayNext },
                set: { appState.updateAutoPlayNext($0) }
            )) {
                Text("Tự động chuyển tập tiếp theo")
                    .font(.system(size: 13))
                    .foregroundColor(CinemaPalette.pureFrost)
            }
            .toggleStyle(SwitchToggleStyle(tint: accent.primary))

            VStack(alignment: .leading, spacing: 6) {
                Text("Bỏ qua Intro: +\(appState.settings.skipIntroSeconds) giây")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(CinemaPalette.softSilver)
                HStack(spacing: 6) {
                    ForEach(skipIntroChoices, id: \.self) { sec in
                        let selected = appState.settings.skipIntroSeconds == sec
                        Button("\(sec)s") {
                            appState.updateSkipIntroSeconds(sec)
                        }
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(selected ? accent.onPrimary : CinemaPalette.softSilver)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(selected ? accent.primary : CinemaPalette.elevated)
                        .cornerRadius(8)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(String(format: "Tốc độ phát mặc định: %.2gx", appState.settings.defaultPlaybackSpeed))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(CinemaPalette.softSilver)
                HStack(spacing: 5) {
                    ForEach([Float(0.75), 1.0, 1.25, 1.5, 2.0], id: \.self) { spd in
                        let selected = abs(appState.settings.defaultPlaybackSpeed - spd) < 0.01
                        Button(String(format: "%.2gx", spd)) {
                            appState.updateDefaultPlaybackSpeed(spd)
                        }
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(selected ? accent.onPrimary : CinemaPalette.softSilver)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(selected ? accent.primary : CinemaPalette.elevated)
                        .cornerRadius(8)
                    }
                }
            }
        }
    }

    // MARK: - 5. Cache & Info

    private var storageAndInfoCard: some View {
        cardContainer(icon: "info.circle.fill", title: "Dữ liệu & Thông tin") {
            HStack(spacing: 8) {
                Button {
                    CinemaImageCache.shared.clearAll()
                    cacheClearedToast = true
                } label: {
                    Text(cacheClearedToast ? "Đã dọn bộ nhớ ảnh" : "Xóa cache ảnh")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(CinemaPalette.pureFrost)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(CinemaPalette.elevated)
                        .cornerRadius(9)
                }

                Button {
                    showClearHistoryConfirm = true
                } label: {
                    Text("Xóa lịch sử")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(CinemaPalette.errorRed)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(CinemaPalette.errorRed.opacity(0.14))
                        .cornerRadius(9)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("KZ Movies iOS • Tối ưu cho iPhone 7 (iOS 15.0+)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(CinemaPalette.softSilver)
                Text("Phát triển bởi KamikazeAizen aka KZ aka Soul")
                    .font(.system(size: 11))
                    .foregroundColor(CinemaPalette.mutedSlate)
                if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                   let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
                    Text("Phiên bản \(version) (\(build))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(CinemaPalette.mutedSlate)
                }
            }
        }
    }

    private func cardContainer<Content: View>(
        icon: String,
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(accent.primary)
                Text(title)
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundColor(CinemaPalette.pureFrost)
            }
            content()
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CinemaPalette.surface)
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(CinemaPalette.cardBorder, lineWidth: 0.8)
        )
        .cornerRadius(15)
    }
}
