import SwiftUI

@main
struct DoiMKNhanhApp: App {
    @StateObject private var accountStore = AccountStore()
    @StateObject private var changePasswordService = ChangePasswordService()

    var body: some Scene {
        WindowGroup {
            ContentView(
                accountStore: accountStore,
                service: changePasswordService
            )
        }
    }
}
