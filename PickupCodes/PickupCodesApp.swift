import SwiftUI
import SwiftData

@main
struct PickupCodesApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(for: PickupCode.self)
    }
}
