import Photos
import SwiftUI
import UIKit

struct SwipeDeckView: View {
    let bucket: MonthBucket
    let photoService: PhotoLibraryService

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale

    @State private var engine: SwipeSessionEngine
    @State private var canonicalNewestFirstIDs: [String] = []
    @State private var assetsByID: [String: PHAsset] = [:]
    @State private var sortOrder: MonthSortOrder = .newestFirst
    @State private var showTrashReview = false
    @State private var showSimilarScanner = false
    @State private var showResetConfirmation = false
    @State private var programmaticDecision: SwipeDecision?
    @State private var deckCardSize = CGSize(width: 900, height: 1200)

    init(bucket: MonthBucket, photoService: PhotoLibraryService) {
        self.bucket = bucket
        self.photoService = photoService
        self._engine = State(initialValue: SwipeSessionEngine(yearMonth: bucket.yearMonth, assetIDs: []))
    }

    private var visibleIDs: [String] {
        engine.visibleDeckIDs(limit: 3)
    }

    var body: some View {
        VStack(spacing: 14) {
            headerProgressBar

            if engine.stats.totalCount >= 2 && engine.currentAssetID != nil {
                similarPhotosQuickBar
            }

            if engine.currentAssetID == nil {
                monthCompletedView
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
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .navigationTitle(bucket.yearMonth.displayTitle())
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
                    Button {
                        showSimilarScanner = true
                    } label: {
                        Label("Find Similar Photos", systemImage: "sparkles.rectangle.stack")
                    }

                    Divider()

                    Picker("Sort Order", selection: $sortOrder) {
                        Text("Newest First").tag(MonthSortOrder.newestFirst)
                        Text("Oldest First").tag(MonthSortOrder.oldestFirst)
                    }

                    Divider()

                    Button(role: .destructive) {
                        showResetConfirmation = true
                    } label: {
                        Label("Reset Month Progress", systemImage: "arrow.counterclockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .onAppear {
            loadSession()
        }
        .onDisappear {
            photoService.imageLoader.stopAllCaching()
        }
        .onChange(of: sortOrder) { _, newOrder in
            engine.reorder(sortOrder: newOrder, canonicalNewestFirstIDs: canonicalNewestFirstIDs)
            updatePreheatWindow()
        }
        .sheet(isPresented: $showTrashReview) {
            TrashReviewView(
                title: "\(bucket.yearMonth.displayTitle()) Trash",
                stagedIDs: engine.stagedTrashIDs,
                photoService: photoService,
                onRescue: { assetID in
                    engine.rescueFromTrash(assetID: assetID)
                    photoService.saveSession(engine)
                    updatePreheatWindow()
                },
                onKeepAll: {
                    for id in engine.stagedTrashIDs {
                        engine.rescueFromTrash(assetID: id)
                    }
                    photoService.saveSession(engine)
                    updatePreheatWindow()
                },
                onDeleted: { deletedIDs in
                    engine.applyConfirmedDeletions(deletedIDs)
                    photoService.saveSession(engine)
                    updatePreheatWindow()
                }
            )
        }
        .sheet(isPresented: $showSimilarScanner) {
            NavigationStack {
                SimilarPhotosView(
                    title: "\(bucket.yearMonth.displayTitle()) Similar",
                    items: photoService.assets(for: bucket).map { ($0, bucket.yearMonth) },
                    photoService: photoService,
                    onDecisionsApplied: {
                        loadSession()
                    }
                )
            }
        }
        .confirmationDialog(
            "Reset \(bucket.yearMonth.displayTitle())?",
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset All Decisions", role: .destructive) {
                engine.resetAllDecisions()
                photoService.saveSession(engine)
                updatePreheatWindow()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears your Keep and Trash choices for this month without deleting any photos.")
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
                            targetSize: pixelTargetSize(for: geo.size),
                            imageLoader: photoService.imageLoader,
                            programmaticSwipe: isTop ? $programmaticDecision : .constant(nil),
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
            .accessibilityLabel("Trash photo")

            Button {
                guard engine.canUndo else { return }
                let generator = UIImpactFeedbackGenerator(style: .soft)
                generator.impactOccurred()
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    _ = engine.undo()
                }
                photoService.saveSession(engine)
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
            .accessibilityLabel("Keep photo")
        }
        .padding(.vertical, 6)
    }

    private var monthCompletedView: some View {
        VStack(spacing: 22) {
            Spacer()

            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 64))
                .foregroundStyle(.green)

            VStack(spacing: 8) {
                Text("\(bucket.yearMonth.displayTitle()) Complete")
                    .font(.title2.bold())
                Text("Kept \(engine.stats.keptCount) photos · Staged \(engine.stats.trashedCount) for deletion")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if !engine.stagedTrashIDs.isEmpty {
                Button {
                    showTrashReview = true
                } label: {
                    Label("Review & Delete \(engine.stagedTrashIDs.count) Photos", systemImage: "trash.fill")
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
                        photoService.saveSession(engine)
                        updatePreheatWindow()
                    } label: {
                        Label("Undo Last", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.bordered)
                }

                Button("Back to Months") {
                    dismiss()
                }
                .buttonStyle(.bordered)
            }

            Spacer()
        }
    }

    private func loadSession() {
        let loaded = photoService.loadSession(for: bucket, sortOrder: sortOrder)
        engine = loaded.engine
        canonicalNewestFirstIDs = loaded.canonicalNewestFirstIDs
        assetsByID = loaded.assetsByID
        updatePreheatWindow()
    }

    private func commitSwipe(_ decision: SwipeDecision) {
        programmaticDecision = nil
        switch decision {
        case .trash:
            _ = engine.swipeLeftTrash()
        case .keep:
            _ = engine.swipeRightKeep()
        }
        photoService.saveSession(engine)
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
