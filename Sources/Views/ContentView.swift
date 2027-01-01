import SwiftUI

struct ContentView: View {
    @ObservedObject var accountStore: AccountStore
    @ObservedObject var service: ChangePasswordService

    @State private var username: String = ""
    @State private var oldPassword: String = ""
    @State private var newPassword: String = ""

    @State private var showOldPassword: Bool = false
    @State private var showNewPassword: Bool = false

    @State private var showingLoginSheet: Bool = false
    @State private var showingAccountList: Bool = false
    @State private var showingQuickAddEditor: Bool = false
    @State private var loginSheetURL: URL = ChangePasswordService.loginURL

    @State private var feedbackMessage: String? = nil
    @State private var feedbackIsSuccess: Bool = false
    @State private var lastSuccessfulPassword: String = ""
    @State private var copiedToast: Bool = false

    private var selectedAccount: AccountItem? {
        accountStore.selectedAccount
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    sessionStatusCard
                    if !accountStore.accounts.isEmpty {
                        quickSwitchSection
                    } else {
                        emptyAccountHintCard
                    }
                    manualFormCard
                    if let message = feedbackMessage {
                        feedbackBanner(message: message, isSuccess: feedbackIsSuccess)
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Đổi MK Nhanh")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingAccountList = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingLoginSheet) {
                LoginWebViewSheet(service: service, initialURL: loginSheetURL) {
                    Task {
                        _ = await service.checkSession()
                    }
                }
            }
            .sheet(isPresented: $showingAccountList, onDismiss: {
                syncFieldsFromSelectedAccount()
            }) {
                AccountListView(accountStore: accountStore)
            }
            .sheet(isPresented: $showingQuickAddEditor) {
                AccountEditorView { newItem in
                    accountStore.upsert(newItem)
                    syncFieldsFromSelectedAccount()
                }
            }
            .onAppear {
                syncFieldsFromSelectedAccount()
            }
            .onChange(of: accountStore.selectedAccountId) { _ in
                syncFieldsFromSelectedAccount()
            }
            .task {
                _ = await service.checkSession()
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - Session Card

    private var sessionStatusCard: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(service.isLoggedIn ? Color.green : Color.orange)
                .frame(width: 12, height: 12)

            VStack(alignment: .leading, spacing: 2) {
                Text(service.isLoggedIn ? "Đã đăng nhập Web" : "Chưa đăng nhập Web")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Text(service.statusText)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            Button {
                Task {
                    _ = await service.checkSession()
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.body)
            }
            .disabled(service.isBusy)

            Button {
                loginSheetURL = service.isLoggedIn ? ChangePasswordService.changePasswordURL : ChangePasswordService.loginURL
                showingLoginSheet = true
            } label: {
                Text(service.isLoggedIn ? "Mở Web" : "Đăng nhập")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(service.isLoggedIn ? Color.green.opacity(0.15) : Color.orange)
                    .foregroundColor(service.isLoggedIn ? .green : .white)
                    .cornerRadius(8)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(14)
    }

    // MARK: - Quick Switch Section

    private var emptyAccountHintCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.2.fill")
                .font(.title3)
                .foregroundColor(.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Lưu acc để đổi 1 chạm")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Text("Lưu sẵn MK Chơi & MK Treo khỏi phải gõ lại mỗi lần.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button("Thêm") {
                showingQuickAddEditor = true
            }
            .font(.caption)
            .buttonStyle(.borderedProminent)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(14)
    }

    private var quickSwitchSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Đổi nhanh 1 chạm")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Spacer()
                Button {
                    showingAccountList = true
                } label: {
                    Label("Quản lý", systemImage: "list.bullet")
                        .font(.caption)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(accountStore.accounts) { acc in
                        let isSelected = acc.id == selectedAccount?.id
                        Button {
                            accountStore.select(acc)
                        } label: {
                            HStack(spacing: 5) {
                                Text(acc.displayTitle)
                                    .font(.caption)
                                    .fontWeight(.semibold)
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption2)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(isSelected ? Color.accentColor : Color(.tertiarySystemGroupedBackground))
                            .foregroundColor(isSelected ? .white : .primary)
                            .cornerRadius(16)
                        }
                    }
                }
            }

            if let account = selectedAccount {
                let activeMode = account.activeModeBadge
                HStack(spacing: 10) {
                    quickSwitchButton(
                        title: "MK Chơi",
                        icon: "gamecontroller.fill",
                        color: .green,
                        isConfigured: !account.playPassword.isEmpty,
                        isCurrent: activeMode == .play
                    ) {
                        let sourceOld = oldPassword.isEmpty ? account.currentPassword : oldPassword
                        Task {
                            await performChange(
                                user: account.username,
                                oldPass: sourceOld,
                                newPass: account.playPassword,
                                mode: .play
                            )
                        }
                    }

                    quickSwitchButton(
                        title: "MK Treo",
                        icon: "moon.zzz.fill",
                        color: .orange,
                        isConfigured: !account.afkPassword.isEmpty,
                        isCurrent: activeMode == .afk
                    ) {
                        let sourceOld = oldPassword.isEmpty ? account.currentPassword : oldPassword
                        Task {
                            await performChange(
                                user: account.username,
                                oldPass: sourceOld,
                                newPass: account.afkPassword,
                                mode: .afk
                            )
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(14)
    }

    private func quickSwitchButton(
        title: String,
        icon: String,
        color: Color,
        isConfigured: Bool,
        isCurrent: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: icon)
                    Text(title)
                        .fontWeight(.semibold)
                }
                .font(.subheadline)

                Text(isConfigured ? (isCurrent ? "Đang dùng" : "Bấm để đổi ngay") : "Chưa đặt MK")
                    .font(.caption2)
                    .opacity(0.9)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(isConfigured ? color : Color.gray.opacity(0.25))
            .foregroundColor(isConfigured ? .white : .secondary)
            .cornerRadius(12)
        }
        .disabled(!isConfigured || service.isBusy)
    }

    // MARK: - Manual Form

    private var manualFormCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Đổi mật khẩu tùy chỉnh")
                .font(.subheadline)
                .fontWeight(.semibold)

            VStack(alignment: .leading, spacing: 6) {
                Text("Tên tài khoản")
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextField("Tên tài khoản / Email / SĐT", text: $username)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .padding(10)
                    .background(Color(.tertiarySystemGroupedBackground))
                    .cornerRadius(10)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Mật khẩu cũ")
                    .font(.caption)
                    .foregroundColor(.secondary)
                HStack {
                    if showOldPassword {
                        TextField("Nhập mật khẩu hiện tại", text: $oldPassword)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                    } else {
                        SecureField("Nhập mật khẩu hiện tại", text: $oldPassword)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                    }
                    Button {
                        showOldPassword.toggle()
                    } label: {
                        Image(systemName: showOldPassword ? "eye.slash" : "eye")
                            .foregroundColor(.secondary)
                    }
                }
                .padding(10)
                .background(Color(.tertiarySystemGroupedBackground))
                .cornerRadius(10)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Mật khẩu mới")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button {
                        newPassword = generateRandomPassword()
                        showNewPassword = true
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "wand.and.stars")
                            Text("Tạo nhanh")
                        }
                        .font(.caption)
                    }
                }
                HStack {
                    if showNewPassword {
                        TextField("App tự điền cả ô nhập lại", text: $newPassword)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                    } else {
                        SecureField("App tự điền cả ô nhập lại", text: $newPassword)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                    }
                    Button {
                        showNewPassword.toggle()
                    } label: {
                        Image(systemName: showNewPassword ? "eye.slash" : "eye")
                            .foregroundColor(.secondary)
                    }
                }
                .padding(10)
                .background(Color(.tertiarySystemGroupedBackground))
                .cornerRadius(10)
            }

            Button {
                Task {
                    await performChange(
                        user: username,
                        oldPass: oldPassword,
                        newPass: newPassword,
                        mode: .custom
                    )
                }
            } label: {
                HStack(spacing: 8) {
                    if service.isBusy {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: .white))
                    } else {
                        Image(systemName: "key.fill")
                    }
                    Text(service.isBusy ? "Đang gửi yêu cầu..." : "Đổi Mật Khẩu Ngay")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(isManualFormValid && !service.isBusy ? Color.accentColor : Color.gray.opacity(0.4))
                .foregroundColor(.white)
                .cornerRadius(12)
            }
            .disabled(!isManualFormValid || service.isBusy)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(14)
    }

    private var isManualFormValid: Bool {
        !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !oldPassword.isEmpty &&
        !newPassword.isEmpty
    }

    // MARK: - Feedback Banner

    private func feedbackBanner(message: String, isSuccess: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundColor(isSuccess ? .green : .red)
                    .font(.title3)
                Text(message)
                    .font(.subheadline)
                    .foregroundColor(.primary)
                Spacer()
            }

            if isSuccess && !lastSuccessfulPassword.isEmpty {
                Button {
                    UIPasteboard.general.string = lastSuccessfulPassword
                    copiedToast = true
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        copiedToast = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: copiedToast ? "checkmark" : "doc.on.doc")
                        Text(copiedToast ? "Đã copy MK mới!" : "Copy MK mới để dán vào game")
                            .fontWeight(.medium)
                    }
                    .font(.caption)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.green.opacity(0.18))
                    .foregroundColor(.green)
                    .cornerRadius(8)
                }
            }
        }
        .padding(14)
        .background((isSuccess ? Color.green : Color.red).opacity(0.10))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke((isSuccess ? Color.green : Color.red).opacity(0.35), lineWidth: 1)
        )
        .cornerRadius(12)
    }

    // MARK: - Actions

    private func syncFieldsFromSelectedAccount() {
        guard let account = selectedAccount else { return }
        username = account.username
        oldPassword = account.currentPassword
    }

    private func performChange(user: String, oldPass: String, newPass: String, mode: PasswordMode) async {
        let trimmedUser = user.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUser.isEmpty else {
            showError("Vui lòng nhập tên tài khoản.")
            return
        }
        guard !oldPass.isEmpty else {
            showError("Vui lòng nhập mật khẩu cũ (hiện tại).")
            return
        }
        guard !newPass.isEmpty else {
            showError("Vui lòng nhập mật khẩu mới.")
            return
        }

        feedbackMessage = nil
        copiedToast = false

        let request = ChangePasswordRequest(
            username: trimmedUser,
            oldPassword: oldPass,
            newPassword: newPass
        )
        let result = await service.changePassword(request)

        switch result {
        case .success(let msg):
            feedbackIsSuccess = true
            feedbackMessage = msg
            lastSuccessfulPassword = newPass
            oldPassword = newPass
            if mode == .custom {
                newPassword = ""
            }
            accountStore.markPasswordChanged(username: trimmedUser, newPassword: newPass, mode: mode)
            UINotificationFeedbackGenerator().notificationOccurred(.success)

        case .failure(let msg):
            showError(msg)

        case .sessionExpired:
            showError("Phiên đăng nhập web đã hết hạn. Vui lòng đăng nhập lại.")
            loginSheetURL = ChangePasswordService.loginURL
            showingLoginSheet = true
        }
    }

    private func showError(_ msg: String) {
        feedbackIsSuccess = false
        feedbackMessage = msg
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    private func generateRandomPassword(length: Int = 8) -> String {
        let chars = Array("abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<length).compactMap { _ in chars.randomElement() })
    }
}
