import Photos
import SwiftUI
import UIKit

enum DeckDestination: Identifiable, Hashable {
    case month(MonthBucket)
    case smart(SmartBucket)

    var id: String {
        switch self {
        case .month(let bucket):
            return "month-\(bucket.id)"
        case .smart(let bucket):
            return "smart-\(bucket.id)"
        }
    }

    var title: String {
        switch self {
        case .month(let bucket):
            return bucket.yearMonth.displayTitle()
        case .smart(let bucket):
            return bucket.title
        }
    }

    var storageKey: String {
        switch self {
        case .month(let bucket):
            return bucket.yearMonth.storageKey
        case .smart(let bucket):
            return bucket.kind.storageKey
        }
    }

    var supportsLargestFirst: Bool {
        switch self {
        case .month:
            return false
        case .smart(let bucket):
            return bucket.kind == .videos || bucket.kind == .largePhotos
        }
    }

    var supportsSimilarPhotos: Bool {
        switch self {
        case .month:
            return true
        case .smart(let bucket):
            return bucket.kind != .videos
        }
    }
}

private enum DeckSortMode: String, Hashable, CaseIterable {
    case largestFirst
    case newestFirst
    case oldestFirst
}

struct SwipeDeckView: View {
    let destination: DeckDestination
    let photoService: PhotoLibraryService

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale

    @State private var engine: SwipeSessionEngine
    @State private var canonicalNewestFirstIDs: [String] = []
    @State private var largestFirstIDs: [String] = []
    @State private var assetsByID: [String: PHAsset] = [:]
    @State private var fileSizesByID: [String: Int64] = [:]
    @State private var sortMode: DeckSortMode
    @State private var isLoadingSession = true
    @State private var showTrashReview = false
    @State private var showSimilarScanner = false
    @State private var showResetConfirmation = false
    @State private var programmaticDecision: SwipeDecision?
    @State private var deckCardSize = CGSize(width: 900, height: 1200)

    init(destination: DeckDestination, photoService: PhotoLibraryService) {
        self.destination = destination
        self.photoService = photoService
        let initialYearMonth: YearMonth = {
            if case .month(let bucket) = destination {
                return bucket.yearMonth
            }
            return .undated
        }()
        let defaultSort: DeckSortMode = {
            if case .smart(let bucket) = destination, bucket.kind.defaultsToLargestFirst {
                return .largestFirst
            }
            return .newestFirst
        }()
        self._engine = State(initialValue: SwipeSessionEngine(yearMonth: initialYearMonth, assetIDs: []))
        self._sortMode = State(initialValue: defaultSort)
    }

    private var visibleIDs: [String] {
        engine.visibleDeckIDs(limit: 3)
    }

    private var similarCandidateItems: [(asset: PHAsset, yearMonth: YearMonth)] {
        let ym = engine.yearMonth
        return canonicalNewestFirstIDs.compactMap { id in
            guard let asset = assetsByID[id], asset.mediaType == .image else { return nil }
            return (asset, ym)
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            headerProgressBar

            if isLoadingSession {
                Spacer()
                ProgressView("Loading \(destination.title)...")
                Spacer()
            } else {
                if destination.supportsSimilarPhotos && similarCandidateItems.count >= 2 && engine.currentAssetID != nil {
                    similarPhotosQuickBar
                }

                if engine.currentAssetID == nil {
                    bucketCompletedView
                } else {
                    deckArea
                    DeckFilmstripView(
                        assetIDs: engine.allAssetIDs,
                        currentAssetID: engine.currentAssetID,
                        decisions: engine.decisions,
                        assetsByID: assetsByID,
                        imageLoader: photoService.imageLoader
                    ) { selectedID in
                        withAnimation(.easeInOut(duration: 0.18)) {
                            engine.focus(assetID: selectedID)
                        }
                        updatePreheatWindow()
                    }
                    actionControlsBar
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .navigationTitle(destination.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showTrashReview = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "trash.fill")
                        if !engine.stagedTrashIDs.isEmpty {
                            Text("\(engine.stagedTrashIDs.count)")
                                .fontWeight(.bold)
                        }
                    }
                    .foregroundStyle(engine.stagedTrashIDs.isEmpty ? Color.secondary : Color.red)
                }

                Menu {
                    if destination.supportsSimilarPhotos && similarCandidateItems.count >= 2 {
                        Button {
                            showSimilarScanner = true
                        } label: {
                            Label("Find Similar Photos", systemImage: "sparkles.rectangle.stack")
                        }

                        Divider()
                    }

                    Picker("Sort Order", selection: $sortMode) {
                        if destination.supportsLargestFirst {
                            Text("Largest First").tag(DeckSortMode.largestFirst)
                        }
                        Text("Newest First").tag(DeckSortMode.newestFirst)
                        Text("Oldest First").tag(DeckSortMode.oldestFirst)
                    }

                    Divider()

                    Button(role: .destructive) {
                        showResetConfirmation = true
                    } label: {
                        Label("Reset Progress", systemImage: "arrow.counterclockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task {
            await loadSession()
        }
        .onDisappear {
            photoService.imageLoader.stopAllCaching()
        }
        .onChange(of: sortMode) { _, newOrder in
            applySortMode(newOrder)
            updatePreheatWindow()
        }
        .sheet(isPresented: $showTrashReview) {
            TrashReviewView(
                title: "\(destination.title) Trash",
                stagedIDs: engine.stagedTrashIDs,
                photoService: photoService,
                onRescue: { assetID in
                    engine.rescueFromTrash(assetID: assetID)
                    photoService.saveSession(engine, bucketKey: destination.storageKey)
                    updatePreheatWindow()
                },
                onKeepAll: {
                    for id in engine.stagedTrashIDs {
                        engine.rescueFromTrash(assetID: id)
                    }
                    photoService.saveSession(engine, bucketKey: destination.storageKey)
                    updatePreheatWindow()
                },
                onDeleted: { deletedIDs in
                    engine.applyConfirmedDeletions(deletedIDs)
                    photoService.saveSession(engine, bucketKey: destination.storageKey)
                    updatePreheatWindow()
                }
            )
        }
        .sheet(isPresented: $showSimilarScanner) {
            NavigationStack {
                SimilarPhotosView(
                    title: "\(destination.title) Similar",
                    items: similarCandidateItems,
                    photoService: photoService,
                    onDecisionsApplied: {
                        Task {
                            await loadSession()
                        }
                    }
                )
            }
        }
        .confirmationDialog(
            "Reset \(destination.title)?",
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset All Decisions", role: .destructive) {
                engine.resetAllDecisions()
                photoService.saveSession(engine, bucketKey: destination.storageKey)
                updatePreheatWindow()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears your Keep and Trash choices here without deleting any items.")
        }
    }

    private var headerProgressBar: some View {
        VStack(spacing: 6) {
            HStack {
                Text("\(engine.stats.reviewedCount) of \(engine.stats.totalCount) reviewed")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 12) {
                    Label("\(engine.stats.keptCount)", systemImage: "checkmark")
                        .foregroundStyle(.green)
                    Label("\(engine.stats.trashedCount)", systemImage: "trash")
                        .foregroundStyle(.red)
                }
                .font(.caption.weight(.semibold))
            }

            ProgressView(value: engine.stats.progress)
                .tint(.indigo)
        }
        .padding(.top, 4)
    }

    private var similarPhotosQuickBar: some View {
        Button {
            showSimilarScanner = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "sparkles.rectangle.stack.fill")
                    .font(.subheadline)
                    .foregroundStyle(.indigo)

                Text("Find Similar Photos")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)

                Spacer()

                Text("Group duplicates")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.indigo.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.indigo.opacity(0.32), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var deckArea: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(Array(visibleIDs.enumerated().reversed()), id: \.element) { index, assetID in
                    let isTop = index == 0
                    let scale = max(0.88, 1.0 - CGFloat(index) * 0.045)
                    let yOffset = CGFloat(index) * 12

                    if let asset = assetsByID[assetID] {
                        SwipeablePhotoCard(
                            asset: asset,
                            isTopCard: isTop,
                            currentDecision: engine.decisions[assetID],
                            fileSizeBytes: fileSizesByID[assetID],
                            targetSize: pixelTargetSize(for: geo.size),
                            imageLoader: photoService.imageLoader,
                            programmaticSwipe: isTop ? $programmaticDecision : .constant(nil),
                            onToggleFavorite: { targetAsset in
                                try? await photoService.toggleFavorite(for: targetAsset)
                            },
                            onSwipeLeft: {
                                commitSwipe(.trash)
                            },
                            onSwipeRight: {
                                commitSwipe(.keep)
                            }
                        )
                        .scaleEffect(scale)
                        .offset(y: yOffset)
                        .allowsHitTesting(isTop)
                        .zIndex(Double(visibleIDs.count - index))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
                deckCardSize = pixelTargetSize(for: geo.size)
                updatePreheatWindow()
            }
        }
    }

    private var actionControlsBar: some View {
        HStack(spacing: 28) {
            Button {
                guard engine.currentAssetID != nil, programmaticDecision == nil else { return }
                programmaticDecision = .trash
            } label: {
                Image(systemName: "trash.fill")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.red)
                    .frame(width: 68, height: 68)
                    .background(Color(.secondarySystemBackground), in: Circle())
                    .overlay(Circle().strokeBorder(Color.red.opacity(0.35), lineWidth: 1.5))
            }
            .accessibilityLabel("Trash item")

            Button {
                guard engine.canUndo else { return }
                let generator = UIImpactFeedbackGenerator(style: .soft)
                generator.impactOccurred()
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    _ = engine.undo()
                }
                photoService.saveSession(engine, bucketKey: destination.storageKey)
                updatePreheatWindow()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(engine.canUndo ? .primary : .tertiary)
                    .frame(width: 52, height: 52)
                    .background(Color(.secondarySystemBackground), in: Circle())
            }
            .disabled(!engine.canUndo)
            .accessibilityLabel("Undo last swipe")

            Button {
                guard engine.currentAssetID != nil, programmaticDecision == nil else { return }
                programmaticDecision = .keep
            } label: {
                Image(systemName: "checkmark")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.green)
                    .frame(width: 68, height: 68)
                    .background(Color(.secondarySystemBackground), in: Circle())
                    .overlay(Circle().strokeBorder(Color.green.opacity(0.35), lineWidth: 1.5))
            }
            .accessibilityLabel("Keep item")
        }
        .padding(.vertical, 6)
    }

    private var bucketCompletedView: some View {
        VStack(spacing: 22) {
            Spacer()

            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 64))
                .foregroundStyle(.green)

            VStack(spacing: 8) {
                Text("\(destination.title) Complete")
                    .font(.title2.bold())
                Text("Kept \(engine.stats.keptCount) · Staged \(engine.stats.trashedCount) for deletion")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if !engine.stagedTrashIDs.isEmpty {
                Button {
                    showTrashReview = true
                } label: {
                    Label("Review & Delete \(engine.stagedTrashIDs.count) Items", systemImage: "trash.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .padding(.horizontal, 24)
            }

            HStack(spacing: 12) {
                if engine.canUndo {
                    Button {
                        _ = engine.undo()
                        photoService.saveSession(engine, bucketKey: destination.storageKey)
                        updatePreheatWindow()
                    } label: {
                        Label("Undo Last", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.bordered)
                }

                Button("Back") {
                    dismiss()
                }
                .buttonStyle(.bordered)
            }

            Spacer()
        }
    }

    private func loadSession() async {
        isLoadingSession = true
        switch destination {
        case .month(let bucket):
            let order: MonthSortOrder = sortMode == .oldestFirst ? .oldestFirst : .newestFirst
            let loaded = photoService.loadSession(for: bucket, sortOrder: order)
            engine = loaded.engine
            canonicalNewestFirstIDs = loaded.canonicalNewestFirstIDs
            largestFirstIDs = loaded.canonicalNewestFirstIDs
            assetsByID = loaded.assetsByID
            fileSizesByID = [:]
        case .smart(let smartBucket):
            let loaded = await photoService.loadSmartSession(
                for: smartBucket,
                sortLargestFirst: sortMode == .largestFirst
            )
            engine = loaded.engine
            canonicalNewestFirstIDs = loaded.canonicalNewestFirstIDs
            largestFirstIDs = loaded.largestFirstIDs
            assetsByID = loaded.assetsByID
            fileSizesByID = loaded.fileSizesByID
            if sortMode != .largestFirst {
                applySortMode(sortMode)
            }
        }
        isLoadingSession = false
        updatePreheatWindow()
    }

    private func applySortMode(_ mode: DeckSortMode) {
        switch mode {
        case .largestFirst:
            engine.reorder(assetIDs: largestFirstIDs.isEmpty ? canonicalNewestFirstIDs : largestFirstIDs)
        case .newestFirst:
            engine.reorder(assetIDs: canonicalNewestFirstIDs)
        case .oldestFirst:
            engine.reorder(assetIDs: canonicalNewestFirstIDs.reversed())
        }
    }

    private func commitSwipe(_ decision: SwipeDecision) {
        programmaticDecision = nil
        switch decision {
        case .trash:
            _ = engine.swipeLeftTrash()
        case .keep:
            _ = engine.swipeRightKeep()
        }
        photoService.saveSession(engine, bucketKey: destination.storageKey)
        updatePreheatWindow()
    }

    private func updatePreheatWindow() {
        let upcomingAssets = engine.visibleDeckIDs(limit: 8).compactMap { assetsByID[$0] }
        let recentAssets = engine.undoStack.suffix(2).compactMap { assetsByID[$0.assetID] }
        photoService.imageLoader.updatePreheat(
            remainingAssets: upcomingAssets,
            recentlyDecidedAssets: recentAssets,
            targetSize: deckCardSize
        )
    }

    private func pixelTargetSize(for viewSize: CGSize) -> CGSize {
        let scale = max(1.0, displayScale)
        let width = max(300, viewSize.width * scale)
        let height = max(400, viewSize.height * scale)
        return CGSize(width: width, height: height)
    }
}
