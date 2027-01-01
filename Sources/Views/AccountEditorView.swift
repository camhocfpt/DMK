import SwiftUI

struct AccountEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let existingAccount: AccountItem?
    let onSave: (AccountItem) -> Void

    @State private var label: String
    @State private var username: String
    @State private var currentPassword: String
    @State private var playPassword: String
    @State private var afkPassword: String

    @State private var showCurrentPassword: Bool = false
    @State private var showPlayPassword: Bool = false
    @State private var showAfkPassword: Bool = false

    init(existingAccount: AccountItem? = nil, onSave: @escaping (AccountItem) -> Void) {
        self.existingAccount = existingAccount
        self.onSave = onSave
        _label = State(initialValue: existingAccount?.label ?? "")
        _username = State(initialValue: existingAccount?.username ?? "")
        _currentPassword = State(initialValue: existingAccount?.currentPassword ?? "")
        _playPassword = State(initialValue: existingAccount?.playPassword ?? "")
        _afkPassword = State(initialValue: existingAccount?.afkPassword ?? "")
    }

    private var canSave: Bool {
        !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Thông tin tài khoản")) {
                    TextField("Tên gợi nhớ (vd: Acc Chính)", text: $label)
                        .autocapitalization(.words)

                    TextField("Tên tài khoản / Email / SĐT", text: $username)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .keyboardType(.emailAddress)
                }

                Section(
                    header: Text("Mật khẩu đổi nhanh"),
                    footer: Text("Mẹo: Lưu sẵn \"MK Chơi\" (khi bạn tự vào chơi) và \"MK Treo\" (khi giao người treo thuê) để ngoài màn hình chính đổi qua lại chỉ với 1 chạm.")
                ) {
                    passwordRow(
                        title: "Mật khẩu hiện tại (MK cũ)",
                        text: $currentPassword,
                        isVisible: $showCurrentPassword
                    )

                    passwordRow(
                        title: "Mật khẩu Chơi",
                        text: $playPassword,
                        isVisible: $showPlayPassword
                    )

                    passwordRow(
                        title: "Mật khẩu Treo",
                        text: $afkPassword,
                        isVisible: $showAfkPassword
                    )
                }
            }
            .navigationTitle(existingAccount == nil ? "Thêm tài khoản" : "Sửa tài khoản")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Lưu") {
                        save()
                    }
                    .disabled(!canSave)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func passwordRow(title: String, text: Binding<String>, isVisible: Binding<Bool>) -> some View {
        HStack {
            if isVisible.wrappedValue {
                TextField(title, text: text)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
            } else {
                SecureField(title, text: text)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
            }

            Button {
                isVisible.wrappedValue.toggle()
            } label: {
                Image(systemName: isVisible.wrappedValue ? "eye.slash" : "eye")
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.borderless)
        }
    }

    private func save() {
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUser.isEmpty else { return }

        var item = existingAccount ?? AccountItem(
            label: "",
            username: trimmedUser,
            currentPassword: "",
            playPassword: "",
            afkPassword: ""
        )
        item.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        item.username = trimmedUser
        item.currentPassword = currentPassword
        item.playPassword = playPassword
        item.afkPassword = afkPassword

        onSave(item)
        dismiss()
    }
}
