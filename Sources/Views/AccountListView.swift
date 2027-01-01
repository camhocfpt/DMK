import SwiftUI

struct AccountListView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var accountStore: AccountStore

    @State private var showingAddEditor: Bool = false
    @State private var editingAccount: AccountItem? = nil

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm dd/MM"
        return df
    }()

    var body: some View {
        NavigationView {
            Group {
                if accountStore.accounts.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "person.2.fill")
                            .font(.system(size: 46))
                            .foregroundColor(.secondary)
                        Text("Chưa có tài khoản đã lưu")
                            .font(.headline)
                        Text("Thêm tài khoản kèm sẵn MK Chơi và MK Treo để đổi nhanh chỉ bằng 1 chạm.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                        Button {
                            showingAddEditor = true
                        } label: {
                            Label("Thêm tài khoản đầu tiên", systemImage: "plus")
                                .font(.body)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemGroupedBackground))
                } else {
                    List {
                        ForEach(accountStore.accounts) { account in
                            accountRow(account)
                        }
                        .onDelete(perform: accountStore.delete)
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("Tài khoản đã lưu")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingAddEditor = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingAddEditor) {
                AccountEditorView { newItem in
                    accountStore.upsert(newItem)
                }
            }
            .sheet(item: $editingAccount) { item in
                AccountEditorView(existingAccount: item) { updated in
                    accountStore.upsert(updated)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func accountRow(_ account: AccountItem) -> some View {
        let isSelected = accountStore.selectedAccount?.id == account.id
        let badge = account.activeModeBadge

        return HStack(spacing: 12) {
            Button {
                accountStore.select(account)
                dismiss()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "person.circle.fill")
                        .font(.title2)
                        .foregroundColor(isSelected ? .accentColor : .secondary)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(account.displayTitle)
                                .font(.headline)
                                .foregroundColor(.primary)
                            modeBadgeView(badge)
                        }

                        Text(account.username)
                            .font(.subheadline)
                            .foregroundColor(.secondary)

                        HStack(spacing: 10) {
                            if !account.playPassword.isEmpty {
                                Text("Chơi: •••")
                                    .font(.caption2)
                                    .foregroundColor(.green)
                            }
                            if !account.afkPassword.isEmpty {
                                Text("Treo: •••")
                                    .font(.caption2)
                                    .foregroundColor(.orange)
                            }
                            if let changed = account.lastChangedAt {
                                Text("Đổi lúc \(Self.dateFormatter.string(from: changed))")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }

                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                editingAccount = account
            } label: {
                Image(systemName: "pencil")
                    .font(.body)
                    .foregroundColor(.accentColor)
                    .padding(6)
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    private func modeBadgeView(_ mode: PasswordMode) -> some View {
        let color: Color
        switch mode {
        case .play: color = .green
        case .afk: color = .orange
        case .custom: color = .gray
        }

        return Text(mode.displayName)
            .font(.caption2)
            .fontWeight(.semibold)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15))
            .foregroundColor(color)
            .cornerRadius(6)
    }
}
