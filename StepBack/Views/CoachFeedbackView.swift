import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Settings screen for coach feedback: bring in the analyzer's file, see
/// which clips it covers, and pull the missing videos in from Photos.
struct CoachFeedbackView: View {

    @Environment(\.modelContext) private var modelContext
    @ObservedObject private var store = CoachFeedbackStore.shared
    @Query private var clips: [DanceClip]
    @AppStorage(SettingsKeys.keepLocalCopies) private var keepLocalCopies = false

    @State private var pickerPresented = false
    @State private var message: String?
    @State private var progress: String?

    var body: some View {
        let matchedIDs = Set(clips.compactMap { store.report(for: $0)?.id })
        let matched = store.reports.filter { matchedIDs.contains($0.id) }
        let missing = store.reports.filter { !matchedIDs.contains($0.id) }
        Form {
            Section {
                Button(store.file == nil ? "Import Feedback File" : "Replace Feedback File") {
                    pickerPresented = true
                }
                if let file = store.file {
                    LabeledContent("Reports", value: "\(file.reports.count)")
                    LabeledContent("Exported", value: file.generated)
                }
            } footer: {
                Text(
                    """
                    Pick the stepback_feedback.json that wcs-analyzer exports. \
                    Reports attach to clips by when the video was recorded.
                    """
                )
            }
            if !missing.isEmpty {
                Section {
                    Button {
                        Task { await addVideos() }
                    } label: {
                        HStack {
                            Text(progress ?? "Add Missing Videos")
                            if progress != nil {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(progress != nil)
                    DisclosureGroup("Not in StepBack (\(missing.count))") { rows(missing) }
                } footer: {
                    Text("Adds the ones in your Photos library, or copied over from your computer, named after the event.")
                }
            }
            if !matched.isEmpty {
                Section("In StepBack (\(matched.count))") { rows(matched) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.Color.background)
        .navigationTitle("Coach Feedback")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadIfNeeded() }
        .fileImporter(isPresented: $pickerPresented, allowedContentTypes: [.json]) { result in
            Task { await importFile(result) }
        }
        .alert(
            "Coach Feedback",
            isPresented: .init(get: { message != nil }, set: { if !$0 { message = nil } }),
            presenting: message
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { text in
            Text(text)
        }
    }

    private func rows(_ reports: [CoachReport]) -> some View {
        ForEach(reports) { report in
            VStack(alignment: .leading, spacing: 2) {
                Text(report.title)
                if let result = report.result {
                    Text(result)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textSecondary)
                }
            }
        }
    }

    private func importFile(_ result: Result<URL, Error>) async {
        do {
            try await store.importFile(at: result.get())
        } catch {
            message = "Couldn't read that file: \(error.localizedDescription)"
        }
    }

    private func addVideos() async {
        progress = "Looking in Photos…"
        defer { progress = nil }
        let outcome = await CoachVideoSync(modelContext: modelContext, store: store)
            .run(keepLocalCopies: keepLocalCopies) { progress = $0 }
        message = outcome.message
    }
}
