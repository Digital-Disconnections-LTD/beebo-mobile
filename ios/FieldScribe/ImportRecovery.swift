import SwiftUI

struct ImportRecovery: View {
    let batch: ImportBatch
    let discard: () -> Void
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "tray.and.arrow.down").foregroundStyle(Stage.honey)
                VStack(alignment: .leading, spacing: 5) {
                    Text(batch.remaining.isEmpty ? "Import finished" : "Import paused")
                        .font(Stage.headline)
                    Text("\(batch.saved) of \(batch.total) saved")
                        .font(.subheadline.monospacedDigit())
                    if let next = batch.remaining.first {
                        Text("Next · \(next.filename)")
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .font(.footnote)
                    }
                    if !batch.failures.isEmpty {
                        Text("Couldn’t open \(batch.failures.prefix(3).joined(separator: ", "))")
                            .font(.footnote)
                            .lineLimit(3)
                    }
                }
                Spacer(minLength: 0)
                Button("Dismiss import", systemImage: "xmark") { confirming = true }
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("dismiss-import")
            }
        }
        .padding(13)
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("import-recovery")
        .confirmationDialog("Close this import?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Close import", role: .destructive, action: discard)
            Button("Keep", role: .cancel) {}
        } message: {
            Text("Your saved notes and the original files will stay where they are.")
        }
    }
}
