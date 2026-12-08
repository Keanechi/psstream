import SwiftUI

@main
struct PSSTreamMacApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
        .defaultSize(width: 1000, height: 680)

        Settings {
            NavigationStack {
                SettingsView()
            }
            .environment(model)
        }
    }
}
