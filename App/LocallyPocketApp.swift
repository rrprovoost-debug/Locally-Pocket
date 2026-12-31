import SwiftUI

@main
struct LocallyPocketApp: App {
    @StateObject private var engine = InferenceEngine()
    @StateObject private var store = ChatStore()
    @StateObject private var memoryStore = MemoryStore()
    @StateObject private var documentStore = DocumentStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(engine)
                .environmentObject(store)
                .environmentObject(memoryStore)
                .environmentObject(documentStore)
                .preferredColorScheme(.dark)
                .onAppear {
                    engine.attachStores(memory: memoryStore, documents: documentStore)
                }
        }
    }
}
