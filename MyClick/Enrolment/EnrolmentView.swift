import SwiftUI
import RecognitionKit

struct EnrolmentView: View {
    @StateObject private var model: EnrolmentModel
    private let onSave: (EnrolledPerson) -> Void
    @Environment(\.dismiss) private var dismiss

    init(pipeline: RecognitionPipeline, onSave: @escaping (EnrolledPerson) -> Void) {
        _model = StateObject(wrappedValue: EnrolmentModel(pipeline: pipeline))
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Color.black
                if let img = model.previewImage {
                    Image(decorative: img, scale: 1, orientation: .up).resizable().scaledToFit()
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(height: 360)
            .clipped()

            Text("Captured \(model.capturedCount)/\(EnrolmentModel.targetTemplates) angles")
                .font(.headline)
            Text("Point the camera at one face and move slowly through a few angles.")
                .font(.footnote).foregroundStyle(.secondary)
            TextField("Name", text: $model.name).textFieldStyle(.roundedBorder).padding(.horizontal)

            Button("Save") {
                if let person = model.finishedPerson() { onSave(person); dismiss() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!EnrolmentModel.isComplete(templateCount: model.capturedCount) || model.name.isEmpty)

            Spacer()
        }
        .navigationTitle("Enrol a person")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }
}
