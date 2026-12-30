import SwiftUI

@main
struct LocallyPocketApp: App {
    @StateObject private var engine = InferenceEngine()
    @StateObject private var store = ChatStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(engine)
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}
