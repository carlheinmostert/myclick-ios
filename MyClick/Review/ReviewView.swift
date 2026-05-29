// MyClick/Review/ReviewView.swift  (temporary stub, replaced in Task 8)
import SwiftUI
struct ReviewView: View {
    @ObservedObject var queue: ReviewQueue
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack { Text("\(queue.count) to review"); Button("Close") { dismiss() } }
    }
}
