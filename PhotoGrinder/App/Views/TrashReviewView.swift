import Photos
import SwiftUI
import UIKit

struct TrashReviewView: View {
    let title: String
    @State var stagedIDs: [String]
    let photoService: PhotoLibraryService
    let onRescue: (String) -> Void
    let onKeepAll: () -> Void
    let onDeleted: (Set<String>) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var estimatedBytes: Int64 = 0
    @State private var isEstimating = true
    @State private var isDeleting = false
    @State private var errorMessage: String?

    private let columns = [
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4)
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                summaryBanner

                if stagedIDs.isEmpty {
                    emptyTrashView
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 4) {
                            ForEach(stagedIDs, id: \.self) { assetID in
                                TrashThumbnailCell(
                                    asset: photoService.asset(forID: assetID),
                                    imageLoader: photoService.imageLoader
                                ) {
                                    rescue(assetID: assetID)
                                }
                            }
                        }
                        .padding(4)
                    }
                }

                confirmDeleteFooter
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") {
                        dismiss()
                    }
                }
                if !stagedIDs.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Keep All") {
                            stagedIDs.removeAll()
                            estimatedBytes = 0
                            onKeepAll()
                        }
                    }
                }
            }
            .task(id: stagedIDs) {
                isEstimating = true
                estimatedBytes = await photoService.estimateSize(forIDs: stagedIDs)
                isEstimating = false
            }
            .alert("Could Not Delete Photos", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private var summaryBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(stagedIDs.count) photos selected for deletion")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if isEstimating {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text("~\(ByteSizeFormatter.format(estimatedBytes))")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.red)
                }
            }

            Text("Tap any photo to keep it instead. Confirmed photos move to Apple Photos → Recently Deleted for 30 days.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Color(.secondarySystemBackground))
    }

    private var emptyTrashView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "sparkles")
                .font(.system(size: 42))
                .foregroundStyle(.green)
            Text("No Photos Staged for Trash")
                .font(.headline)
            Text("Swipe left on any photo to stage it here.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    private var confirmDeleteFooter: some View {
        VStack(spacing: 0) {
            Divider()
            Button {
                Task {
                    await executeDelete()
                }
            } label: {
                HStack(spacing: 8) {
                    if isDeleting {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "trash.fill")
                    }
                    Text(stagedIDs.isEmpty
                         ? "Nothing to Delete"
                         : "Move \(stagedIDs.count) Photos to Recently Deleted")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(stagedIDs.isEmpty || isDeleting)
            .padding(16)
        }
        .background(Color(.systemBackground))
    }

    private func rescue(assetID: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeInOut(duration: 0.2)) {
            stagedIDs.removeAll { $0 == assetID }
        }
        onRescue(assetID)
    }

    private func executeDelete() async {
        guard !stagedIDs.isEmpty else { return }
        isDeleting = true
        defer { isDeleting = false }

        let targetIDs = stagedIDs
        do {
            let result = try await photoService.confirmDelete(assetIDs: targetIDs)
            if result.deletedCount > 0 {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onDeleted(Set(targetIDs))
                dismiss()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct TrashThumbnailCell: View {
    let asset: PHAsset?
    let imageLoader: PhotoImageLoader
    let onTapRescue: () -> Void

    @State private var thumbnail: UIImage?
    @State private var requestID: PHImageRequestID = PHInvalidImageRequestID

    var body: some View {
        Button(action: onTapRescue) {
            ZStack(alignment: .topTrailing) {
                Color(.tertiarySystemBackground)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let thumbnail {
                            Image(uiImage: thumbnail)
                                .resizable()
                                .scaledToFill()
                        }
                    }
                    .clipped()

                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.white, .red)
                    .padding(6)
            }
        }
        .buttonStyle(.plain)
        .onAppear(perform: loadThumbnail)
        .onDisappear {
            imageLoader.cancelRequest(requestID)
            requestID = PHInvalidImageRequestID
        }
    }

    private func loadThumbnail() {
        imageLoader.cancelRequest(requestID)
        guard let asset else { return }
        requestID = imageLoader.requestThumbnail(
            for: asset,
            targetSize: CGSize(width: 300, height: 300)
        ) { image in
            if let image {
                thumbnail = image
            }
        }
    }
}
