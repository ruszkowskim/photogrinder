import Photos
import SwiftUI
import UIKit

/// Full-screen zoomable inspector for reviewing Similar Photos and Trash items before deleting.
struct FullScreenPhotoPreviewSheet: View {
    let asset: PHAsset
    let isMarkedForTrash: Bool
    let photoService: PhotoLibraryService
    let onToggleTrash: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var image: UIImage?
    @State private var requestID: PHImageRequestID = PHInvalidImageRequestID
    @State private var isFavorite: Bool
    @State private var fileSizeBytes: Int64?

    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var zoomOffset: CGSize = .zero
    @State private var lastZoomOffset: CGSize = .zero
    @State private var viewportSize = CGSize(width: 390, height: 680)

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    init(
        asset: PHAsset,
        isMarkedForTrash: Bool,
        photoService: PhotoLibraryService,
        onToggleTrash: @escaping () -> Void
    ) {
        self.asset = asset
        self.isMarkedForTrash = isMarkedForTrash
        self.photoService = photoService
        self.onToggleTrash = onToggleTrash
        self._isFavorite = State(initialValue: asset.isFavorite)
    }

    private var isZoomed: Bool {
        zoomScale > 1.05
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if asset.mediaType == .video {
                    LoopingVideoView(asset: asset, isActive: true)
                        .ignoresSafeArea(edges: .horizontal)
                } else {
                    zoomablePhotoCanvas
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        if let date = asset.creationDate {
                            Text(Self.dateFormatter.string(from: date))
                                .font(.caption.weight(.semibold))
                        }
                        Text(subtitleText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            await toggleFavorite()
                        }
                    } label: {
                        Image(systemName: isFavorite ? "heart.fill" : "heart")
                            .foregroundStyle(isFavorite ? .pink : .primary)
                    }
                    .accessibilityLabel(isFavorite ? "Remove from Favorites" : "Add to Favorites")
                }
            }
            .safeAreaInset(edge: .bottom) {
                bottomDecisionBar
            }
            .task {
                fileSizeBytes = await photoService.estimateSize(forIDs: [asset.localIdentifier])
            }
            .onAppear {
                if asset.mediaType != .video {
                    loadFullImage()
                }
            }
            .onDisappear {
                photoService.imageLoader.cancelRequest(requestID)
                requestID = PHInvalidImageRequestID
            }
        }
    }

    private var zoomablePhotoCanvas: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.clear
                    .onAppear { viewportSize = geo.size }
                    .onChange(of: geo.size) { _, newSize in viewportSize = newSize }

                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(zoomScale)
                        .offset(zoomOffset)
                        .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    ProgressView()
                        .controlSize(.large)
                        .frame(width: geo.size.width, height: geo.size.height)
                }

                if isZoomed {
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            resetZoom()
                        }
                    } label: {
                        Label("\(String(format: "%.1f", zoomScale))× Reset", systemImage: "arrow.down.right.and.arrow.up.left")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .padding(16)
                }
            }
            .contentShape(Rectangle())
            .gesture(panGesture)
            .simultaneousGesture(magnifyGesture)
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    if isZoomed {
                        resetZoom()
                    } else {
                        zoomScale = 2.5
                        lastZoomScale = 2.5
                        zoomOffset = .zero
                        lastZoomOffset = .zero
                    }
                }
            }
        }
    }

    private var bottomDecisionBar: some View {
        VStack(spacing: 0) {
            Divider()
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                onToggleTrash()
                dismiss()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isMarkedForTrash ? "checkmark.circle.fill" : "trash.fill")
                    Text(isMarkedForTrash ? "Marked for Trash — Tap to Keep" : "Keeping — Tap to Move to Trash")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(isMarkedForTrash ? .green : .red)
            .padding(16)
        }
        .background(.ultraThinMaterial)
    }

    private var subtitleText: String {
        var parts: [String] = []
        if asset.mediaType == .video {
            parts.append(Self.formatDuration(asset.duration))
        } else {
            parts.append("\(asset.pixelWidth) × \(asset.pixelHeight)")
        }
        if let fileSizeBytes, fileSizeBytes > 0 {
            parts.append(ByteSizeFormatter.format(fileSizeBytes))
        }
        return parts.joined(separator: " · ")
    }

    private var panGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                guard isZoomed else { return }
                let proposed = CGSize(
                    width: lastZoomOffset.width + value.translation.width,
                    height: lastZoomOffset.height + value.translation.height
                )
                zoomOffset = clampedOffset(proposed, scale: zoomScale)
            }
            .onEnded { _ in
                guard isZoomed else { return }
                lastZoomOffset = zoomOffset
            }
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let updated = min(5.0, max(1.0, lastZoomScale * value.magnification))
                zoomScale = updated
                zoomOffset = clampedOffset(zoomOffset, scale: updated)
            }
            .onEnded { _ in
                if zoomScale < 1.08 {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        resetZoom()
                    }
                } else {
                    lastZoomScale = zoomScale
                    lastZoomOffset = zoomOffset
                }
            }
    }

    private func clampedOffset(_ proposed: CGSize, scale: CGFloat) -> CGSize {
        let maxX = max(0, (viewportSize.width * (scale - 1)) / 2)
        let maxY = max(0, (viewportSize.height * (scale - 1)) / 2)
        return CGSize(
            width: min(maxX, max(-maxX, proposed.width)),
            height: min(maxY, max(-maxY, proposed.height))
        )
    }

    private func resetZoom() {
        zoomScale = 1.0
        lastZoomScale = 1.0
        zoomOffset = .zero
        lastZoomOffset = .zero
    }

    private func loadFullImage() {
        photoService.imageLoader.cancelRequest(requestID)
        requestID = photoService.imageLoader.requestCardImage(
            for: asset,
            targetSize: CGSize(width: 1400, height: 1800),
            onProgress: { _ in },
            onImage: { loaded, _ in
                image = loaded
            }
        )
    }

    private func toggleFavorite() async {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let previous = isFavorite
        isFavorite.toggle()
        do {
            let updated = try await photoService.toggleFavorite(for: asset)
            isFavorite = updated
        } catch {
            isFavorite = previous
        }
    }

    private static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}
