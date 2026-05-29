import SwiftUI
import RecognitionKit

@main
struct MyClickApp: App {
    @StateObject private var viewfinder = ViewfinderModel()
    @StateObject private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                ViewfinderView(model: viewfinder, queue: viewfinder.reviewQueue, settings: settings)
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
                        ToolbarItem(placement: .topBarTrailing) {
                            NavigationLink {
                                SettingsView(settings: settings)
                            } label: {
                                Image(systemName: "gearshape")
                            }
                        }
                    }
            }
        }
    }
}
