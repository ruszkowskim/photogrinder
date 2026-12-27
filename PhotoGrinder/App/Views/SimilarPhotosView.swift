import Photos
import SwiftUI
import UIKit

private struct SimilarPreviewTarget: Identifiable {
    let id: String
    let groupID: String
    let asset: PHAsset
}

struct SimilarPhotosView: View {
    let title: String
    let items: [(asset: PHAsset, yearMonth: YearMonth)]
    let photoService: PhotoLibraryService
    var onDecisionsApplied: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    @State private var scanner = SimilarPhotoScanner()
    @State private var showTrashReview = false
    @State private var previewTarget: SimilarPreviewTarget?
    @State private var stagedBannerCount: Int?

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                sensitivityHeader

                if scanner.isScanning {
                    scanningProgressView
                } else if scanner.hasScanned && scanner.groups.isEmpty {
                    emptyResultsView
                } else {
                    groupsListView
                }
            }

            if !scanner.isScanning && !scanner.groups.isEmpty {
                stageAllFooter
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Close") {
                    scanner.cancel()
                    dismiss()
                }
            }
            if photoService.totalStagedTrashCount > 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showTrashReview = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "trash.fill")
                            Text("\(photoService.totalStagedTrashCount)")
                                .fontWeight(.bold)
                        }
                        .foregroundStyle(.red)
                    }
                }
            }
        }
        .task {
            if !scanner.hasScanned && !scanner.isScanning {
                scanner.scan(items: items)
            }
        }
        .onDisappear {
            scanner.cancel()
        }
        .onChange(of: scanner.sensitivity) { _, _ in
            if scanner.hasScanned {
                scanner.recluster()
            }
        }
        .sheet(isPresented: $showTrashReview) {
            TrashReviewView(
                title: "Staged Duplicates & Trash",
                stagedIDs: photoService.progressStore.allStagedTrashIDs(),
                photoService: photoService,
                onRescue: { assetID in
                    photoService.rescueFromTrash(assetID: assetID)
                    onDecisionsApplied?()
                },
                onKeepAll: {
                    photoService.keepAllStagedTrash(for: nil)
                    onDecisionsApplied?()
                },
                onDeleted: { _ in
                    onDecisionsApplied?()
                }
            )
        }
        .sheet(item: $previewTarget) { target in
            let currentGroup = scanner.groups.first(where: { $0.id == target.groupID })
            let isMarkedTrash = !(currentGroup?.selectedKeepIDs.contains(target.asset.localIdentifier) ?? true)
            FullScreenPhotoPreviewSheet(
                asset: target.asset,
                isMarkedForTrash: isMarkedTrash,
                photoService: photoService
            ) {
                scanner.toggleKeep(assetID: target.asset.localIdentifier, inGroup: target.groupID)
            }
        }
    }

    private var sensitivityHeader: some View {
        VStack(spacing: 8) {
            Picker("Similarity Sensitivity", selection: $scanner.sensitivity) {
                ForEach(SimilaritySensitivity.allCases) { level in
                    Text(level.label).tag(level)
                }
            }
            .pickerStyle(.segmented)

            if let count = stagedBannerCount {
                Text("Staged \(count) \(count == 1 ? "duplicate" : "duplicates") for Trash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground))
    }

    private var scanningProgressView: some View {
        VStack(spacing: 18) {
            Spacer()

            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 48))
                .foregroundStyle(.indigo)

            VStack(spacing: 6) {
                Text("Finding Similar Photos")
                    .font(.headline)
                Text("Analyzing \(scanner.scannedCount) of \(scanner.totalCount) photos on-device...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            ProgressView(value: scanner.progress)
                .tint(.indigo)
                .padding(.horizontal, 44)

            Button("Cancel") {
                scanner.cancel()
                dismiss()
            }
            .buttonStyle(.bordered)

            Spacer()
        }
        .padding()
    }

    private var emptyResultsView: some View {
        VStack(spacing: 14) {
            Spacer()

            if let errorMessage = scanner.errorMessage {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(.yellow)

                Text("Unable to Analyze Photos")
                    .font(.title3.bold())

                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)

                Button("Try Again") {
                    scanner.scan(items: items)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .padding(.top, 6)
            } else {
                Image(systemName: stagedBannerCount != nil ? "checkmark.seal.fill" : "sparkles")
                    .font(.system(size: 50))
                    .foregroundStyle(stagedBannerCount != nil ? .green : .indigo)

                Text(stagedBannerCount != nil ? "All Similar Groups Reviewed" : "No Similar Photos Found")
                    .font(.title3.bold())

                if stagedBannerCount == nil && scanner.sensitivity != .broad {
                    Text("Try switching to \"Same Scene\" above for looser visual matching.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                } else {
                    Text("Only your sharpest picks remain.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if photoService.totalStagedTrashCount > 0 {
                    Button {
                        showTrashReview = true
                    } label: {
                        Label("Review & Delete \(photoService.totalStagedTrashCount) Photos", systemImage: "trash.fill")
                            .fontWeight(.semibold)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .padding(.top, 8)
                }
            }

            Spacer()
        }
        .padding()
    }

    private var groupsListView: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                ForEach(scanner.groups) { group in
                    SimilarGroupCard(
                        group: group,
                        photoService: photoService,
                        onToggleAsset: { assetID in
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            scanner.toggleKeep(assetID: assetID, inGroup: group.id)
                        },
                        onPreviewAsset: { asset in
                            previewTarget = SimilarPreviewTarget(
                                id: "\(group.id)-\(asset.localIdentifier)",
                                groupID: group.id,
                                asset: asset
                            )
                        },
                        onBestOnly: {
                            scanner.keepOnlyBest(inGroup: group.id)
                        },
                        onKeepAll: {
                            scanner.keepAll(inGroup: group.id)
                        },
                        onStageGroup: {
                            stageGroup(group)
                        }
                    )
                }
            }
            .padding(16)
            .padding(.bottom, 88)
        }
    }

    private var stageAllFooter: some View {
        VStack(spacing: 0) {
            Divider()
            Button {
                stageAllGroupsAndReview()
            } label: {
                let trashTotal = scanner.totalStagedDuplicatesCount
                HStack(spacing: 8) {
                    Image(systemName: trashTotal > 0 ? "trash.fill" : "checkmark.circle.fill")
                    Text(trashTotal > 0
                         ? "Stage All \(trashTotal) Duplicates for Trash"
                         : "Mark All Groups as Kept")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
            }
            .buttonStyle(.borderedProminent)
            .tint(scanner.totalStagedDuplicatesCount > 0 ? .red : .indigo)
            .padding(16)
        }
        .background(Color(.systemBackground))
    }

    private func stageGroup(_ group: SimilarPhotoGroup) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        photoService.applyBatchDecisions(group.decisionsByMonth())
        onDecisionsApplied?()
        withAnimation(.easeInOut(duration: 0.22)) {
            stagedBannerCount = group.trashCount
            scanner.removeGroup(groupID: group.id)
        }
    }

    private func stageAllGroupsAndReview() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        var merged: [YearMonth: [String: SwipeDecision]] = [:]
        let totalTrash = scanner.totalStagedDuplicatesCount
        for group in scanner.groups {
            for (ym, map) in group.decisionsByMonth() {
                for (id, decision) in map {
                    merged[ym, default: [:]][id] = decision
                }
            }
        }
        photoService.applyBatchDecisions(merged)
        onDecisionsApplied?()
        withAnimation(.easeInOut(duration: 0.22)) {
            stagedBannerCount = totalTrash
            scanner.clearAllGroups()
        }
        if totalTrash > 0 {
            showTrashReview = true
        }
    }
}

private struct SimilarGroupCard: View {
    let group: SimilarPhotoGroup
    let photoService: PhotoLibraryService
    let onToggleAsset: (String) -> Void
    let onPreviewAsset: (PHAsset) -> Void
    let onBestOnly: () -> Void
    let onKeepAll: () -> Void
    let onStageGroup: () -> Void

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private var columns: [GridItem] {
        let count = group.candidates.count == 2 ? 2 : 3
        return Array(repeating: GridItem(.flexible(), spacing: 6), count: count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(group.candidates.count) similar photos")
                        .font(.headline)
                    if let date = group.candidates.first?.creationDate {
                        Text(Self.dateFormatter.string(from: date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Button("Best Only", action: onBestOnly)
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                    Button("Keep All", action: onKeepAll)
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                }
            }

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(group.candidates, id: \.assetID) { candidate in
                    let isKept = group.selectedKeepIDs.contains(candidate.assetID)
                    let isBest = candidate.assetID == group.bestAssetID

                    let tileAsset = photoService.asset(forID: candidate.assetID)
                    SimilarCandidateTile(
                        asset: tileAsset,
                        imageLoader: photoService.imageLoader,
                        isBest: isBest,
                        isFavorite: candidate.isFavorite,
                        isKept: isKept,
                        onTap: {
                            onToggleAsset(candidate.assetID)
                        },
                        onExpand: {
                            if let tileAsset {
                                onPreviewAsset(tileAsset)
                            }
                        }
                    )
                }
            }

            Button(action: onStageGroup) {
                HStack(spacing: 6) {
                    Image(systemName: group.trashCount > 0 ? "trash" : "checkmark")
                    Text(group.trashCount > 0
                         ? "Stage \(group.trashCount) \(group.trashCount == 1 ? "Duplicate" : "Duplicates")"
                         : "Mark Group Kept")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(group.trashCount > 0 ? .red : .green)
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct SimilarCandidateTile: View {
    let asset: PHAsset?
    let imageLoader: PhotoImageLoader
    let isBest: Bool
    let isFavorite: Bool
    let isKept: Bool
    let onTap: () -> Void
    let onExpand: () -> Void

    @State private var thumbnail: UIImage?
    @State private var requestID: PHImageRequestID = PHInvalidImageRequestID

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Button(action: onTap) {
                ZStack {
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

                    if !isKept {
                        Color.black.opacity(0.42)
                    }

                    VStack {
                        HStack(spacing: 4) {
                            if isBest {
                                Text("BEST")
                                    .font(.caption2.weight(.black))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.green, in: Capsule())
                            }
                            if isFavorite {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.yellow)
                                    .padding(4)
                                    .background(Color.black.opacity(0.55), in: Circle())
                            }
                            Spacer()
                            Image(systemName: isKept ? "checkmark.circle.fill" : "trash.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.white, isKept ? .green : .red)
                        }
                        Spacer()
                    }
                    .padding(6)
                }
            }
            .buttonStyle(.plain)

            Button(action: onExpand) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(6)
                    .background(Color.black.opacity(0.65), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(6)
            .accessibilityLabel("Inspect full size")
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isKept ? Color.green.opacity(0.85) : Color.red.opacity(0.75), lineWidth: 2)
        )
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
            targetSize: CGSize(width: 340, height: 340)
        ) { image in
            if let image {
                thumbnail = image
            }
        }
    }
}
