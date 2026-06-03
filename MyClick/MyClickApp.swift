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
                            NavigationLink {
                                RosterListView(
                                    store: viewfinder.store,
                                    pipeline: DefaultRecognitionPipeline(threshold: RecognitionConfig.matchThreshold),
                                    onChange: { viewfinder.refreshRoster() }
                                )
                            } label: {
                                // Counter-rotate the toolbar glyph so it stays upright in landscape
                                // (the UI is portrait-locked, so the system won't rotate it for us).
                                Text("People")
                                    .rotationEffect(viewfinder.glyphRotation)
                                    .animation(.easeInOut(duration: 0.25), value: viewfinder.glyphRotation)
                            }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            NavigationLink {
                                SettingsView(settings: settings)
                            } label: {
                                Image(systemName: "gearshape")
                                    .rotationEffect(viewfinder.glyphRotation)
                                    .animation(.easeInOut(duration: 0.25), value: viewfinder.glyphRotation)
                            }
                        }
                    }
            }
        }
    }
}
