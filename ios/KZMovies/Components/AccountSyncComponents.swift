import SwiftUI

struct AccountSyncStatusBadge: View {
    let state: AccountSyncUiState
    let onTap: () -> Void

    @Environment(\.cinemaAccent) private var accent

    private var isSyncing: Bool {
        if case .syncing = state.syncStatus { return true }
        return false
    }

    private var hasError: Bool {
        if case .error = state.syncStatus { return true }
        return false
    }

    private var badgeColor: Color {
        if hasError { return CinemaPalette.errorRed }
        if state.isSignedIn { return CinemaPalette.emeraldLive }
        return accent.primary
    }

    private var label: String {
        if !state.isSignedIn { return "Đăng nhập" }
        if isSyncing { return "Đang đồng bộ…" }
        if hasError { return "Lỗi đồng bộ" }
        return "Đồng bộ"
    }

    private var iconName: String {
        if !state.isSignedIn { return "person.crop.circle" }
        if hasError { return "exclamationmark.icloud" }
        return "checkmark.icloud"
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 5) {
                if isSyncing {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: badgeColor))
                        .scaleEffect(0.7)
                        .frame(width: 14, height: 14)
                } else {
                    Image(systemName: iconName)
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundColor(badgeColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(badgeColor.opacity(0.14))
            .overlay(
                Capsule().stroke(badgeColor.opacity(0.38), lineWidth: 0.8)
            )
            .clipShape(Capsule())
        }
    }
}

struct AccountAuthSheet: View {
    @ObservedObject var syncManager: CloudSyncManager
    @Environment(\.presentationMode) private var presentationMode
    @Environment(\.cinemaAccent) private var accent

    var onOpenSettings: (() -> Void)?

    @State private var modeTab = 0 // 0 = Sign in, 1 = Sign up
    @State private var email = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var localError: String?

    var body: some View {
        NavigationView {
            ZStack {
                CinemaPalette.black.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 16) {
                        // Header
                        VStack(spacing: 6) {
                            Image(systemName: "icloud.fill")
                                .font(.system(size: 32))
                                .foregroundColor(accent.primary)
                            Text("Tài khoản KZ Movies")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundColor(CinemaPalette.pureFrost)
                            Text("Đồng bộ lịch sử xem & phim yêu thích giữa Android và iPhone qua Supabase.")
                                .font(.system(size: 12.5))
                                .foregroundColor(CinemaPalette.mutedSlate)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 8)

                        // Server not configured notice
                        if !syncManager.uiState.config.isConfigured {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(CinemaPalette.champagneGold)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Chưa cấu hình máy chủ Supabase")
                                        .font(.system(size: 12.5, weight: .bold))
                                        .foregroundColor(CinemaPalette.pureFrost)
                                    Text("Hãy vào Cài đặt → Tài khoản & Đồng bộ đám mây để nhập Project URL & Anon Key.")
                                        .font(.system(size: 11.5))
                                        .foregroundColor(CinemaPalette.softSilver)
                                    if let onOpenSettings = onOpenSettings {
                                        Button("Mở Cài đặt") {
                                            presentationMode.wrappedValue.dismiss()
                                            onOpenSettings()
                                        }
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(accent.primary)
                                        .padding(.top, 2)
                                    }
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(CinemaPalette.elevated)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(CinemaPalette.champagneGold.opacity(0.45), lineWidth: 1)
                            )
                            .cornerRadius(12)
                        }

                        // Segmented switcher
                        HStack(spacing: 4) {
                            modeButton(title: "Đăng nhập", index: 0)
                            modeButton(title: "Đăng ký", index: 1)
                        }
                        .padding(4)
                        .background(CinemaPalette.surface)
                        .cornerRadius(12)

                        // Form fields
                        VStack(spacing: 12) {
                            authTextField(icon: "envelope.fill", placeholder: "Email tài khoản", text: $email, isSecure: false, isEmail: true)
                            authTextField(icon: "lock.fill", placeholder: "Mật khẩu (tối thiểu 6 ký tự)", text: $password, isSecure: true, isEmail: false)
                            if modeTab == 1 {
                                authTextField(icon: "lock.shield.fill", placeholder: "Nhập lại mật khẩu", text: $confirmPassword, isSecure: true, isEmail: false)
                            }
                        }

                        // Messages
                        if let err = localError ?? syncManager.uiState.authError {
                            Text(err)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(CinemaPalette.errorRed)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(CinemaPalette.errorRed.opacity(0.12))
                                .cornerRadius(10)
                        }

                        if let info = syncManager.uiState.authInfo {
                            Text(info)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(CinemaPalette.emeraldLive)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(CinemaPalette.emeraldLive.opacity(0.12))
                                .cornerRadius(10)
                        }

                        // Submit Button
                        Button(action: submit) {
                            HStack(spacing: 8) {
                                if syncManager.uiState.isAuthBusy {
                                    ProgressView()
                                        .progressViewStyle(CircularProgressViewStyle(tint: accent.onPrimary))
                                }
                                Text(modeTab == 0 ? "Đăng nhập & Đồng bộ" : "Tạo tài khoản")
                                    .font(.system(size: 14, weight: .bold))
                            }
                            .foregroundColor(accent.onPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(syncManager.uiState.isAuthBusy ? accent.primary.opacity(0.6) : accent.primary)
                            .cornerRadius(12)
                        }
                        .disabled(syncManager.uiState.isAuthBusy)
                    }
                    .padding(16)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") {
                        presentationMode.wrappedValue.dismiss()
                    }
                    .foregroundColor(accent.primary)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Ẩn bàn phím") {
                        hideKeyboard()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(accent.primary)
                }
            }
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(.dark)
        .onChange(of: syncManager.uiState.isSignedIn) { signedIn in
            if signedIn {
                presentationMode.wrappedValue.dismiss()
            }
        }
    }

    private func modeButton(title: String, index: Int) -> some View {
        let selected = modeTab == index
        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                modeTab = index
                localError = nil
                syncManager.clearMessages()
            }
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(selected ? accent.onPrimary : CinemaPalette.softSilver)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(selected ? accent.primary : Color.clear)
                .cornerRadius(9)
        }
        .buttonStyle(CinemaPressButtonStyle(scaleAmount: 0.96))
    }

    private func authTextField(icon: String, placeholder: String, text: Binding<String>, isSecure: Bool, isEmail: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundColor(CinemaPalette.mutedSlate)
                .frame(width: 18)
            if isSecure {
                SecureField(placeholder, text: text)
                    .font(.system(size: 14))
                    .foregroundColor(CinemaPalette.pureFrost)
            } else {
                TextField(placeholder, text: text)
                    .font(.system(size: 14))
                    .foregroundColor(CinemaPalette.pureFrost)
                    .keyboardType(isEmail ? .emailAddress : .default)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(CinemaPalette.elevated)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(CinemaPalette.cardBorder, lineWidth: 0.9)
        )
        .cornerRadius(12)
    }

    private func submit() {
        localError = nil
        syncManager.clearMessages()
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanEmail.isEmpty else {
            localError = "Vui lòng nhập email."
            return
        }
        guard password.count >= 6 else {
            localError = "Mật khẩu phải có ít nhất 6 ký tự."
            return
        }
        if modeTab == 1 && password != confirmPassword {
            localError = "Mật khẩu nhập lại không khớp."
            return
        }
        Task {
            if modeTab == 0 {
                await syncManager.signIn(email: cleanEmail, password: password)
            } else {
                await syncManager.signUp(email: cleanEmail, password: password)
            }
        }
    }
}
