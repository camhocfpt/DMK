import Foundation

enum PasswordMode: String, Codable, CaseIterable {
    case play = "play"
    case afk = "afk"
    case custom = "custom"

    var displayName: String {
        switch self {
        case .play: return "MK Chơi"
        case .afk: return "MK Treo"
        case .custom: return "Tùy chỉnh"
        }
    }
}

struct AccountItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var label: String
    var username: String
    var currentPassword: String
    var playPassword: String
    var afkPassword: String
    var lastChangedAt: Date?
    var lastMode: PasswordMode = .custom

    var displayTitle: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? username : trimmed
    }

    var activeModeBadge: PasswordMode {
        if !playPassword.isEmpty && currentPassword == playPassword {
            return .play
        }
        if !afkPassword.isEmpty && currentPassword == afkPassword {
            return .afk
        }
        return .custom
    }
}
