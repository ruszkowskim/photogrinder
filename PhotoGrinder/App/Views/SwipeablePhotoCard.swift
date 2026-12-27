import Photos
import SwiftUI
import UIKit

struct SwipeablePhotoCard: View {
    let asset: PHAsset
    let isTopCard: Bool
    let currentDecision: SwipeDecision?
    let fileSizeBytes: Int64?
    let targetSize: CGSize
    let imageLoader: PhotoImageLoader
    @Binding var programmaticSwipe: SwipeDecision?
    let onToggleFavorite: ((PHAsset) async -> Bool?)?
    let onSwipeLeft: () -> Void
    let onSwipeRight: () -> Void

    init(
        asset: PHAsset,
        isTopCard: Bool,
        currentDecision: SwipeDecision? = nil,
        fileSizeBytes: Int64? = nil,
        targetSize: CGSize,
        imageLoader: PhotoImageLoader,
        programmaticSwipe: Binding<SwipeDecision?>,
        onToggleFavorite: ((PHAsset) async -> Bool?)? = nil,
        onSwipeLeft: @escaping () -> Void,
        onSwipeRight: @escaping () -> Void
    ) {
        self.asset = asset
        self.isTopCard = isTopCard
        self.currentDecision = currentDecision
        self.fileSizeBytes = fileSizeBytes
        self.targetSize = targetSize
        self.imageLoader = imageLoader
        self._programmaticSwipe = programmaticSwipe
        self.onToggleFavorite = onToggleFavorite
        self.onSwipeLeft = onSwipeLeft
        self.onSwipeRight = onSwipeRight
        self._isFavorite = State(initialValue: asset.isFavorite)
    }

    @State private var image: UIImage?
    @State private var isDegraded = true
    @State private var downloadProgress: Double?
    @State private var requestID: PHImageRequestID = PHInvalidImageRequestID
    @State private var isFavorite: Bool

    @State private var dragOffset: CGSize = .zero
    @State private var hasTriggeredThresholdHaptic = false
    @State private var showMetadataOverlay = false

    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var zoomOffset: CGSize = .zero
    @State private var lastZoomOffset: CGSize = .zero
    @State private var isPinching = false
    @State private var cardBounds = CGSize(width: 340, height: 480)

    private let swipeThreshold: CGFloat = 110

    private var isVideo: Bool {
        asset.mediaType == .video
    }

    private var dragProgress: CGFloat {
        min(1.0, abs(dragOffset.width) / swipeThreshold)
    }

    private var isZoomed: Bool {
        zoomScale > 1.05
    }

    private var borderGlowColor: Color {
        if dragOffset.width > 12 {
            return .green.opacity(Double(dragProgress) * 0.85)
        } else if dragOffset.width < -12 {
            return .red.opacity(Double(dragProgress) * 0.85)
        }
        return Color.white.opacity(0.12)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color(.secondarySystemBackground))

            if isVideo {
                LoopingVideoView(asset: asset, isActive: isTopCard)
            } else {
                GeometryReader { geo in
                    Color.clear
                        .onAppear {
                            cardBounds = geo.size
                        }
                        .onChange(of: geo.size) { _, newSize in
                            cardBounds = newSize
                        }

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
                }
            }

            if showMetadataOverlay && !isZoomed {
                PhotoDetailOverlay(metadata: PhotoAssetMetadata(asset: asset))
                    .transition(.opacity)
            }

            topHUD
            favoriteBottomHUD
            stampOverlay
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(borderGlowColor, lineWidth: abs(dragOffset.width) > 12 ? 3 : 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
        .offset(x: dragOffset.width, y: dragOffset.height * 0.25)
        .rotationEffect(.degrees(Double(dragOffset.width) / 22.0))
        .gesture(dragGesture)
        .simultaneousGesture(magnifyGesture)
        .onTapGesture(count: 2) {
            guard isTopCard, !isVideo else { return }
            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                if isZoomed {
                    resetZoomState()
                } else {
                    zoomScale = 2.5
                    lastZoomScale = 2.5
                    zoomOffset = .zero
                    lastZoomOffset = .zero
                    showMetadataOverlay = false
                }
            }
        }
        .onTapGesture(count: 1) {
            guard isTopCard, !isZoomed else { return }
            withAnimation(.easeInOut(duration: 0.18)) {
                showMetadataOverlay.toggle()
            }
        }
        .onAppear {
            isFavorite = asset.isFavorite
            if !isVideo {
                loadImage()
            }
        }
        .onChange(of: asset.localIdentifier) { _, _ in
            dragOffset = .zero
            resetZoomState()
            isPinching = false
            showMetadataOverlay = false
            hasTriggeredThresholdHaptic = false
            isFavorite = asset.isFavorite
            if !isVideo {
                loadImage()
            } else {
                imageLoader.cancelRequest(requestID)
                requestID = PHInvalidImageRequestID
                image = nil
            }
        }
        .onChange(of: programmaticSwipe) { _, decision in
            guard isTopCard, let decision else { return }
            resetZoomState()
            animateSwipeOff(decision: decision)
        }
        .onDisappear {
            imageLoader.cancelRequest(requestID)
            requestID = PHInvalidImageRequestID
        }
    }

    private var topHUD: some View {
        VStack {
            HStack {
                if isZoomed && !isVideo {
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            resetZoomState()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                                .font(.caption2)
                            Text("\(String(format: "%.1f", zoomScale))× Reset")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else if let badgeText = sizeOrDurationBadge {
                    HStack(spacing: 5) {
                        if isVideo {
                            Image(systemName: "video.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                        Text(badgeText)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                }

                Spacer()

                if let progress = downloadProgress, isDegraded, progress < 1.0, !isVideo {
                    HStack(spacing: 6) {
                        ProgressView(value: progress)
                            .frame(width: 44)
                        Image(systemName: "icloud.and.arrow.down")
                            .font(.caption2)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                } else if let currentDecision, dragOffset == .zero {
                    Label(
                        currentDecision == .keep ? "Kept" : "In Trash",
                        systemImage: currentDecision == .keep ? "checkmark.circle.fill" : "trash.circle.fill"
                    )
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        (currentDecision == .keep ? Color.green : Color.red).opacity(0.85),
                        in: Capsule()
                    )
                }
            }
            Spacer()
        }
        .padding(14)
    }

    @ViewBuilder
    private var favoriteBottomHUD: some View {
        if isTopCard, onToggleFavorite != nil {
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Button {
                        Task {
                            await handleFavoriteTap()
                        }
                    } label: {
                        Image(systemName: isFavorite ? "heart.fill" : "heart")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(isFavorite ? .pink : .white)
                            .padding(11)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isFavorite ? "Unfavorite" : "Favorite")
                }
            }
            .padding(14)
        }
    }

    private var sizeOrDurationBadge: String? {
        var parts: [String] = []
        if isVideo {
            let total = max(0, Int(asset.duration.rounded()))
            parts.append(String(format: "%d:%02d", total / 60, total % 60))
        }
        if let fileSizeBytes, fileSizeBytes > 0 {
            parts.append(ByteSizeFormatter.format(fileSizeBytes))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var stampOverlay: some View {
        if dragOffset.width > 18 {
            VStack {
                HStack {
                    stampBadge(text: "KEEP", color: .green)
                        .opacity(Double(dragProgress))
                        .rotationEffect(.degrees(-12))
                    Spacer()
                }
                Spacer()
            }
            .padding(24)
        } else if dragOffset.width < -18 {
            VStack {
                HStack {
                    Spacer()
                    stampBadge(text: "TRASH", color: .red)
                        .opacity(Double(dragProgress))
                        .rotationEffect(.degrees(12))
                }
                Spacer()
            }
            .padding(24)
        }
    }

    private func stampBadge(text: String, color: Color) -> some View {
        Text(text)
            .font(.title.weight(.black))
            .tracking(2)
            .foregroundStyle(color)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(color, lineWidth: 3)
            )
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard isTopCard, !isPinching else { return }

                if zoomScale > 1.02 && !isVideo {
                    let proposed = CGSize(
                        width: lastZoomOffset.width + value.translation.width,
                        height: lastZoomOffset.height + value.translation.height
                    )
                    zoomOffset = clampedPanOffset(proposed, scale: zoomScale)
                    return
                }

                dragOffset = value.translation
                let crossed = abs(value.translation.width) >= swipeThreshold
                if crossed && !hasTriggeredThresholdHaptic {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    hasTriggeredThresholdHaptic = true
                } else if !crossed {
                    hasTriggeredThresholdHaptic = false
                }
            }
            .onEnded { value in
                guard isTopCard, !isPinching else { return }

                if zoomScale > 1.02 && !isVideo {
                    lastZoomOffset = zoomOffset
                    return
                }

                let width = value.translation.width
                let predicted = value.predictedEndTranslation.width

                if width > swipeThreshold || predicted > 180 {
                    animateSwipeOff(decision: .keep)
                } else if width < -swipeThreshold || predicted < -180 {
                    animateSwipeOff(decision: .trash)
                } else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                        dragOffset = .zero
                    }
                }
                hasTriggeredThresholdHaptic = false
            }
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard isTopCard, !isVideo else { return }
                isPinching = true
                if dragOffset != .zero {
                    dragOffset = .zero
                }
                let updatedScale = min(5.0, max(1.0, lastZoomScale * value.magnification))
                zoomScale = updatedScale
                zoomOffset = clampedPanOffset(zoomOffset, scale: updatedScale)
            }
            .onEnded { _ in
                guard !isVideo else { return }
                isPinching = false
                if zoomScale < 1.08 {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        resetZoomState()
                    }
                } else {
                    lastZoomScale = zoomScale
                    lastZoomOffset = zoomOffset
                }
            }
    }

    private func clampedPanOffset(_ proposed: CGSize, scale: CGFloat) -> CGSize {
        let maxX = max(0, (cardBounds.width * (scale - 1)) / 2)
        let maxY = max(0, (cardBounds.height * (scale - 1)) / 2)
        return CGSize(
            width: min(maxX, max(-maxX, proposed.width)),
            height: min(maxY, max(-maxY, proposed.height))
        )
    }

    private func resetZoomState() {
        zoomScale = 1.0
        lastZoomScale = 1.0
        zoomOffset = .zero
        lastZoomOffset = .zero
    }

    private func handleFavoriteTap() async {
        guard let onToggleFavorite else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let previous = isFavorite
        isFavorite.toggle()
        if let result = await onToggleFavorite(asset) {
            isFavorite = result
        } else {
            isFavorite = previous
        }
    }

    private func animateSwipeOff(decision: SwipeDecision) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let targetX: CGFloat = decision == .keep ? 620 : -620
        withAnimation(.easeOut(duration: 0.22)) {
            dragOffset = CGSize(width: targetX, height: 32)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
            dragOffset = .zero
            switch decision {
            case .keep:
                onSwipeRight()
            case .trash:
                onSwipeLeft()
            }
        }
    }

    private func loadImage() {
        imageLoader.cancelRequest(requestID)
        image = nil
        isDegraded = true
        downloadProgress = nil

        requestID = imageLoader.requestCardImage(
            for: asset,
            targetSize: targetSize,
            onProgress: { progress in
                downloadProgress = progress
            },
            onImage: { loadedImage, degraded in
                image = loadedImage
                isDegraded = degraded
                if !degraded {
                    downloadProgress = nil
                }
            }
        )
    }
}
