import SwiftUI

@main
struct PokemonGOOrganizerApp: App {
    @StateObject private var model = OrganizerModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .preferredColorScheme(model.colorScheme)
                .task { model.startPolling() }
        }
    }
}
