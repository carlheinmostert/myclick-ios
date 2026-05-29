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
        VStack(spacing: 14) {
            ZStack {
                Color.black
                if let img = model.previewImage {
                    Image(decorative: img, scale: 1, orientation: .up).resizable().scaledToFill()
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 420)
            .clipped()
            .overlay(alignment: .topTrailing) {
                Button { model.flipCamera() } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                        .font(.title3).foregroundStyle(.white).padding(10)
                        .background(.black.opacity(0.35), in: Circle())
                }
                .padding(8)
            }

            Text(model.currentPose.instruction).font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)

            HStack(spacing: 14) {
                ForEach(EnrolmentModel.allPoses) { pose in
                    let done = model.captured.contains(pose)
                    Image(systemName: done ? "checkmark.circle.fill" : pose.iconName)
                        .font(.title2)
                        .foregroundStyle(done ? .green : (pose == model.currentPose ? .primary : .secondary))
                        .scaleEffect(pose == model.currentPose && !done ? 1.25 : 1.0)
                        .animation(.easeInOut(duration: 0.2), value: model.currentPose)
                        .onTapGesture { if done { model.redo(pose) } }   // tap a done pose to redo it
                }
            }
            .padding(.vertical, 4)

            Text("\(model.captured.count)/\(EnrolmentModel.allPoses.count) captured  -  tap a tick to redo it")
                .font(.footnote).foregroundStyle(.secondary)

            TextField("Name", text: $model.name).textFieldStyle(.roundedBorder).padding(.horizontal)

            Button("Save") {
                if let person = model.finishedPerson() { onSave(person); dismiss() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!EnrolmentModel.isComplete(capturedCount: model.captured.count) || model.name.isEmpty)

            Spacer()
        }
        .navigationTitle("Enrol a person")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }
}
