import Foundation
import SwiftUI

@MainActor
final class AccountStore: ObservableObject {
    @Published var accounts: [AccountItem] = []
    @Published var selectedAccountId: UUID?

    private let storageKey = "saved_accounts_v1"
    private let selectedKey = "selected_account_id_v1"

    init() {
        load()
    }

    var selectedAccount: AccountItem? {
        guard let id = selectedAccountId else { return accounts.first }
        return accounts.first(where: { $0.id == id }) ?? accounts.first
    }

    func select(_ account: AccountItem) {
        selectedAccountId = account.id
        UserDefaults.standard.set(account.id.uuidString, forKey: selectedKey)
    }

    func upsert(_ account: AccountItem) {
        if let index = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[index] = account
        } else {
            accounts.insert(account, at: 0)
        }
        selectedAccountId = account.id
        save()
    }

    func delete(at offsets: IndexSet) {
        accounts.remove(atOffsets: offsets)
        if let selected = selectedAccountId, !accounts.contains(where: { $0.id == selected }) {
            selectedAccountId = accounts.first?.id
        }
        save()
    }

    func delete(_ account: AccountItem) {
        accounts.removeAll { $0.id == account.id }
        if selectedAccountId == account.id {
            selectedAccountId = accounts.first?.id
        }
        save()
    }

    func markPasswordChanged(username: String, newPassword: String, mode: PasswordMode) {
        guard let index = accounts.firstIndex(where: {
            $0.username.caseInsensitiveCompare(username) == .orderedSame
        }) else {
            return
        }
        accounts[index].currentPassword = newPassword
        accounts[index].lastChangedAt = Date()
        accounts[index].lastMode = mode
        save()
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(accounts)
            KeychainHelper.save(data, key: storageKey)
            if let id = selectedAccountId {
                UserDefaults.standard.set(id.uuidString, forKey: selectedKey)
            } else {
                UserDefaults.standard.removeObject(forKey: selectedKey)
            }
        } catch {
            print("AccountStore save error: \(error)")
        }
    }

    private func load() {
        if let data = KeychainHelper.load(key: storageKey),
           let decoded = try? JSONDecoder().decode([AccountItem].self, from: data) {
            accounts = decoded
        }

        if let rawId = UserDefaults.standard.string(forKey: selectedKey),
           let uuid = UUID(uuidString: rawId),
           accounts.contains(where: { $0.id == uuid }) {
            selectedAccountId = uuid
        } else {
            selectedAccountId = accounts.first?.id
        }
    }
}
