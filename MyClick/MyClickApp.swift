import SwiftUI
import RecognitionKit

@main
struct MyClickApp: App {
    @StateObject private var viewfinder = ViewfinderModel()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                ViewfinderView(model: viewfinder)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            NavigationLink("People") {
                                RosterListView(
                                    store: viewfinder.store,
                                    pipeline: DefaultRecognitionPipeline(threshold: RecognitionConfig.matchThreshold),
                                    onChange: { viewfinder.refreshRoster() }
                                )
                            }
                        }
                    }
            }
        }
    }
}
